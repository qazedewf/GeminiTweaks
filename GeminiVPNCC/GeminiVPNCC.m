#import "GeminiVPNCC.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kVPNBundlePath = @"/System/Library/PreferenceBundles/VPNPreferences.bundle/VPNPreferences";
static NSString *const kVPNPrefsURLString = @"App-Prefs:root=General&path=VPN";

@interface GeminiVPNCC ()
@property (nonatomic, assign) BOOL vpnActive;
@property (nonatomic, weak) id vpnStore;
@property (nonatomic, assign) BOOL didAttemptLoadStore;
@end

@implementation GeminiVPNCC

- (instancetype)init {
    self = [super init];
    if (self) {
        _vpnActive = NO;
        _didAttemptLoadStore = NO;
    }
    return self;
}

#pragma mark - CCUIToggleModule UI

- (UIImage *)iconGlyph {
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightMedium];
        return [UIImage systemImageNamed:@"lock.shield" withConfiguration:config];
    }
    return nil;
}

- (UIImage *)selectedIconGlyph {
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightSemibold];
        return [UIImage systemImageNamed:@"lock.shield.fill" withConfiguration:config];
    }
    return nil;
}

- (UIColor *)selectedColor {
    return [UIColor systemBlueColor];
}

- (BOOL)isSelected {
    return self.vpnActive;
}

- (void)setSelected:(BOOL)selected {
    (void)selected;
    [self handleTap];
    if ([self respondsToSelector:@selector(refreshState)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [super refreshState];
        });
    }
}

#pragma mark - Safe Lazy VPN Toggle

- (id)loadVPNStoreSafely {
    if (self.vpnStore) {
        return self.vpnStore;
    }
    if (self.didAttemptLoadStore) {
        return nil;
    }
    self.didAttemptLoadStore = YES;

    @try {
        void *handle = dlopen(kVPNBundlePath.UTF8String, RTLD_LAZY);
        if (!handle) {
            NSLog(@"[GeminiVPNCC] dlopen failed: %s", dlerror());
            return nil;
        }
        Class storeClass = NSClassFromString(@"VPNConnectionStore");
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        if (storeClass && [storeClass respondsToSelector:sharedSel]) {
            id store = ((id (*)(id, SEL))objc_msgSend)(storeClass, sharedSel);
            self.vpnStore = store;
            return store;
        }
    } @catch (NSException *exception) {
        NSLog(@"[GeminiVPNCC] Exception loading VPNConnectionStore: %@", exception.reason);
    }
    return nil;
}

- (void)handleTap {
    id store = [self loadVPNStoreSafely];
    SEL statusSel = NSSelectorFromString(@"statusForConnectionWithGrade:");
    SEL connectSel = NSSelectorFromString(@"connect:withGrade:");

    if (!store || ![store respondsToSelector:statusSel] || ![store respondsToSelector:connectSel]) {
        [self openVPNSettings];
        return;
    }

    @try {
        // Grade 1 = App VPN (WireGuard, ProtonVPN, WARP, Happ, V2Box)
        NSUInteger grade = 1;
        NSInteger status = ((NSInteger (*)(id, SEL, NSUInteger))objc_msgSend)(store, statusSel, grade);
        BOOL currentlyActive = (status == 2 || status == 3 || status == 4);
        BOOL nextState = !currentlyActive;

        ((void (*)(id, SEL, BOOL, NSUInteger))objc_msgSend)(store, connectSel, nextState, grade);
        self.vpnActive = nextState;
    } @catch (NSException *exception) {
        NSLog(@"[GeminiVPNCC] Toggle failed: %@", exception.reason);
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

@end
