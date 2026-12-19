#import "GeminiVPNCC.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Minimal declarations for iOS Settings' private VPNConnectionStore.
// Loaded dynamically at runtime so no private linkage or custom VPN entitlements are required.
@protocol GVPNConnectionStore <NSObject>
@optional
+ (id)sharedInstance;
- (BOOL)isActiveVPNID:(NSString *)vpnID withServiceType:(NSUInteger)type;
- (NSArray<NSString *> *)vpnServiceTotalCount;
- (NSString *)currentConnectionWithGrade:(NSUInteger)grade;
- (NSUInteger)currentOnlyConnectionGrade;
- (NSArray<NSDictionary *> *)configurationsForGrade:(NSUInteger)grade;
- (NSInteger)statusForConnectionWithGrade:(NSUInteger)grade;
- (BOOL)isEnabledWithServiceID:(NSString *)serviceID withGrade:(NSUInteger)grade;
- (void)setActiveVPNID:(NSString *)vpnID withGrade:(NSUInteger)grade;
- (void)connect:(BOOL)shouldConnect withGrade:(NSUInteger)grade;
- (BOOL)alwaysOnToggleEnabledForServiceID:(NSString *)serviceID;
- (void)triggerLocalAuthenticationForConfigurationIdentifier:(NSString *)identifier
                                             requestedByApp:(NSString *)app
                                                 completion:(void (^)(BOOL))completion;
@end

static NSString *const kVPNBundlePath = @"/System/Library/PreferenceBundles/VPNPreferences.bundle/VPNPreferences";
static NSString *const kVPNPrefsURLString = @"App-Prefs:root=General&path=VPN";
static NSString *const kVPNStatusNotification = @"kVPNStatusChangedNotification";

@interface GeminiVPNCC ()
@property (nonatomic, assign) BOOL vpnConnected;
@property (nonatomic, assign) BOOL vpnConnecting;
@property (nonatomic, strong) id<GVPNConnectionStore> vpnStore;
@property (nonatomic, strong) NSTimer *pollTimer;
@end

@implementation GeminiVPNCC

- (instancetype)init {
    self = [super init];
    if (self) {
        [self loadVPNStoreIfNeeded];
        [self updateVPNState];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self
               selector:@selector(handleVPNStatusNotification:)
                   name:kVPNStatusNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(handleVPNStatusNotification:)
                   name:@"NEVPNStatusDidChangeNotification"
                 object:nil];
        [nc addObserver:self
               selector:@selector(handleVPNStatusNotification:)
                   name:UIApplicationDidBecomeActiveNotification
                 object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.pollTimer invalidate];
    self.pollTimer = nil;
}

#pragma mark - CCUIToggleModule UI

- (UIImage *)iconGlyph {
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightMedium];
    return [UIImage systemImageNamed:@"lock.shield" withConfiguration:config];
}

- (UIImage *)selectedIconGlyph {
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightSemibold];
    return [UIImage systemImageNamed:@"lock.shield.fill" withConfiguration:config];
}

- (UIColor *)selectedColor {
    if (self.vpnConnecting && !self.vpnConnected) {
        return [UIColor systemOrangeColor];
    }
    return [UIColor systemBlueColor];
}

- (BOOL)isSelected {
    return self.vpnConnected || self.vpnConnecting;
}

- (void)setSelected:(BOOL)selected {
    [self toggleVPN];
    [self scheduleShortPoll];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshState];
    });
}

- (void)refreshState {
    [self updateVPNState];
    [super refreshState];
}

#pragma mark - VPNConnectionStore Helper

- (void)loadVPNStoreIfNeeded {
    if (self.vpnStore) {
        return;
    }

    static dispatch_once_t onceToken;
    static void *handle = NULL;
    dispatch_once(&onceToken, ^{
        handle = dlopen(kVPNBundlePath.UTF8String, RTLD_LAZY);
        if (!handle) {
            NSLog(@"[GeminiVPNCC] Failed to dlopen VPNPreferences: %s", dlerror());
        }
    });

    Class storeClass = NSClassFromString(@"VPNConnectionStore");
    if (storeClass && [storeClass respondsToSelector:@selector(sharedInstance)]) {
        self.vpnStore = [storeClass sharedInstance];
    } else {
        NSLog(@"[GeminiVPNCC] VPNConnectionStore class unavailable");
    }
}

- (NSUInteger)resolvedVPNGrade {
    if (!self.vpnStore) {
        return 0;
    }
    if ([self.vpnStore respondsToSelector:@selector(currentOnlyConnectionGrade)]) {
        NSUInteger grade = [self.vpnStore currentOnlyConnectionGrade];
        if (grade > 0) {
            return grade;
        }
    }
    // Common VPNConnectionStore grades on iOS 15:
    // 1 = App / Custom (WireGuard, V2Box, Happ, ProtonVPN, WARP)
    // 2 = Personal (IKEv2 / IPSec / L2TP)
    // 3 = Enterprise / Always-On
    NSArray<NSNumber *> *gradesToCheck = @[@1, @2, @3, @0];
    if ([self.vpnStore respondsToSelector:@selector(configurationsForGrade:)]) {
        for (NSNumber *g in gradesToCheck) {
            NSArray *configs = [self.vpnStore configurationsForGrade:g.unsignedIntegerValue];
            if ([configs isKindOfClass:[NSArray class]] && configs.count > 0) {
                return g.unsignedIntegerValue;
            }
        }
    }
    return 1;
}

- (BOOL)hasAnyConfiguredVPN:(NSUInteger)grade {
    if (!self.vpnStore) {
        return NO;
    }
    if ([self.vpnStore respondsToSelector:@selector(configurationsForGrade:)]) {
        NSArray *configs = [self.vpnStore configurationsForGrade:grade];
        if ([configs isKindOfClass:[NSArray class]] && configs.count > 0) {
            return YES;
        }
        // Check all standard grades just in case.
        for (NSUInteger g = 0; g <= 4; g++) {
            NSArray *c = [self.vpnStore configurationsForGrade:g];
            if ([c isKindOfClass:[NSArray class]] && c.count > 0) {
                return YES;
            }
        }
    }
    return NO;
}

- (void)updateVPNState {
    [self loadVPNStoreIfNeeded];
    if (!self.vpnStore || ![self.vpnStore respondsToSelector:@selector(statusForConnectionWithGrade:)]) {
        self.vpnConnected = NO;
        self.vpnConnecting = NO;
        return;
    }

    NSUInteger grade = [self resolvedVPNGrade];
    // NEVPNStatus values:
    // 0 Invalid, 1 Disconnected, 2 Connecting, 3 Connected, 4 Reasserting, 5 Disconnecting
    NSInteger status = [self.vpnStore statusForConnectionWithGrade:grade];
    if (status == 3) {
        self.vpnConnected = YES;
        self.vpnConnecting = NO;
    } else if (status == 2 || status == 4) {
        self.vpnConnected = NO;
        self.vpnConnecting = YES;
    } else {
        // Double check secondary grade in case user has both personal + app VPN.
        NSInteger otherGrade = (grade == 1) ? 2 : 1;
        NSInteger otherStatus = [self.vpnStore statusForConnectionWithGrade:(NSUInteger)otherGrade];
        self.vpnConnected = (otherStatus == 3);
        self.vpnConnecting = (otherStatus == 2 || otherStatus == 4);
    }
}

- (void)toggleVPN {
    [self loadVPNStoreIfNeeded];
    NSUInteger grade = [self resolvedVPNGrade];

    if (!self.vpnStore || ![self hasAnyConfiguredVPN:grade] || ![self.vpnStore respondsToSelector:@selector(connect:withGrade:)]) {
        NSLog(@"[GeminiVPNCC] No VPN config found or connect selector unavailable; opening VPN Settings");
        [self openVPNSettings];
        return;
    }

    [self updateVPNState];
    BOOL shouldConnect = !(self.vpnConnected || self.vpnConnecting);

    // Optimistic UI update while daemon transitions.
    self.vpnConnecting = shouldConnect;
    if (!shouldConnect) {
        self.vpnConnected = NO;
    }

    @try {
        [self.vpnStore connect:shouldConnect withGrade:grade];
        NSLog(@"[GeminiVPNCC] Requested VPN %@ (grade=%lu)",
              shouldConnect ? @"CONNECT" : @"DISCONNECT",
              (unsigned long)grade);
    } @catch (NSException *exception) {
        NSLog(@"[GeminiVPNCC] Exception toggling VPN: %@", exception.reason);
        [self openVPNSettings];
    }
}

- (void)openVPNSettings {
    NSURL *url = [NSURL URLWithString:kVPNPrefsURLString];
    if (!url) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        id app = [UIApplication sharedApplication];
        SEL openURLSel = @selector(openURL:options:completionHandler:);
        if ([app respondsToSelector:openURLSel]) {
            ((void (*)(id, SEL, NSURL *, NSDictionary *, void (^)(BOOL)))objc_msgSend)(
                app, openURLSel, url, @{}, nil);
        }
    });
}

#pragma mark - State Observation

- (void)handleVPNStatusNotification:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateVPNState];
        [super refreshState];
    });
}

- (void)scheduleShortPoll {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.pollTimer invalidate];
        __block NSInteger ticks = 0;
        self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.8 repeats:YES block:^(NSTimer * _Nonnull timer) {
            ticks++;
            [self updateVPNState];
            [super refreshState];
            if (ticks >= 10 || self.vpnConnected) {
                [timer invalidate];
                self.pollTimer = nil;
            }
        }];
    });
}

@end
