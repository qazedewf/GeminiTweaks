#import "GeminiViewController.h"

static NSString *const kGeminiURLString = @"https://gemini.google.com/app";
static NSString *const kVPNPrefsURLString = @"App-Prefs:root=General&path=VPN";
// Clean mobile Safari User-Agent matching iOS 15 so Google Sign-In does not block the embedded WebView.
static NSString *const kSafariUserAgent =
    @"Mozilla/5.0 (iPhone; CPU iPhone OS 15_8_6 like Mac OS X) "
    @"AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.6.6 Mobile/15E148 Safari/604.1";

@interface GeminiViewController () <WKNavigationDelegate, WKUIDelegate>
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIRefreshControl *refreshControl;
@property (nonatomic, strong) UIActivityIndicatorView *loadingSpinner;
@property (nonatomic, strong) UILabel *loadingLabel;
@property (nonatomic, strong) UIView *errorOverlay;
@property (nonatomic, strong) UILabel *errorLabel;
@end

@implementation GeminiViewController

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    return YES;
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Match Gemini dark theme (#131314) so launch has zero white flash.
    UIColor *bgColor = [UIColor colorWithRed:0.075 green:0.075 blue:0.078 alpha:1.0];
    self.view.backgroundColor = bgColor;

    [self setupWebViewWithBackgroundColor:bgColor];
    [self setupLoadingIndicator];
    [self setupErrorOverlayWithBackgroundColor:bgColor];
    [self setupGestures];

    [self loadGemini];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    // Free transient disk/memory caches while preserving login cookies & localStorage.
    NSSet<NSString *> *cacheTypes = [NSSet setWithArray:@[
        WKWebsiteDataTypeDiskCache,
        WKWebsiteDataTypeMemoryCache
    ]];
    NSDate *epoch = [NSDate dateWithTimeIntervalSince1970:0];
    [[WKWebsiteDataStore defaultDataStore] removeDataOfTypes:cacheTypes
                                               modifiedSince:epoch
                                           completionHandler:^{
        NSLog(@"[GeminiApp] Cleared transient cache on memory warning");
    }];
}

#pragma mark - Setup

- (void)setupWebViewWithBackgroundColor:(UIColor *)bgColor {
    WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
    config.websiteDataStore = [WKWebsiteDataStore defaultDataStore];
    config.allowsInlineMediaPlayback = YES;
    config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    config.suppressesIncrementalRendering = NO;
    config.selectionGranularity = WKSelectionGranularityDynamic;

    WKPreferences *prefs = config.preferences;
    prefs.javaScriptCanOpenWindowsAutomatically = YES;

    config.userContentController = [self buildPerformanceUserContentController];

    self.webView = [[WKWebView alloc] initWithFrame:CGRectZero configuration:config];
    self.webView.translatesAutoresizingMaskIntoConstraints = NO;
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.webView.customUserAgent = kSafariUserAgent;
    self.webView.allowsBackForwardNavigationGestures = YES;
    self.webView.allowsLinkPreview = NO;
    // opaque = YES avoids full-screen CoreAnimation alpha-blending overhead on A10 GPU.
    self.webView.opaque = YES;
    self.webView.backgroundColor = bgColor;
    self.webView.scrollView.backgroundColor = bgColor;
    self.webView.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.webView.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAutomatic;
    self.webView.scrollView.decelerationRate = UIScrollViewDecelerationRateNormal;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(persistCookies)
                                                 name:UIApplicationDidEnterBackgroundNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(persistCookies)
                                                 name:UIApplicationWillTerminateNotification
                                               object:nil];

    // Pull-to-refresh for convenience when switching VPN on/off.
    self.refreshControl = [[UIRefreshControl alloc] init];
    self.refreshControl.tintColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    [self.refreshControl addTarget:self
                            action:@selector(handleRefresh:)
                  forControlEvents:UIControlEventValueChanged];
    self.webView.scrollView.refreshControl = self.refreshControl;

    [self.view addSubview:self.webView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.webView.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [self.webView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.webView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.webView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];
}

- (WKUserContentController *)buildPerformanceUserContentController {
    WKUserContentController *controller = [[WKUserContentController alloc] init];

    // Performance tuning CSS for iPhone 7+ (A10 GPU on iOS 15.8.6):
    // - Removes expensive backdrop-filter blurs that cause scroll/typing lag.
    // - Keeps touch scrolling smooth and prevents horizontal overflow jitter.
    // - Removes heavy tap highlight flashes.
    NSString *perfJS =
        @"(function() {"
         "  try {"
         "    var style = document.createElement('style');"
         "    style.id = 'gemini-ios15-perf';"
         "    style.textContent = `"
         "      * { -webkit-tap-highlight-color: transparent !important; }"
         "      *, *::before, *::after {"
         "        -webkit-backdrop-filter: none !important;"
         "        backdrop-filter: none !important;"
         "        box-shadow: none !important;"
         "        text-shadow: none !important;"
         "      }"
         "      html, body {"
         "        overflow-x: hidden !important;"
         "        -webkit-overflow-scrolling: touch;"
         "        background-color: #131314;"
         "      }"
         "      button, a, textarea, input {"
         "        touch-action: manipulation;"
         "      }"
         "    `;"
         "    (document.head || document.documentElement).appendChild(style);"
         "  } catch (e) {}"
         "})();";

    WKUserScript *perfScript = [[WKUserScript alloc] initWithSource:perfJS
                                                      injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                   forMainFrameOnly:YES];
    [controller addUserScript:perfScript];

    return controller;
}

- (void)setupLoadingIndicator {
    self.loadingSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    self.loadingSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingSpinner.color = [UIColor colorWithWhite:0.85 alpha:1.0];
    self.loadingSpinner.hidesWhenStopped = YES;
    [self.view addSubview:self.loadingSpinner];

    self.loadingLabel = [[UILabel alloc] init];
    self.loadingLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingLabel.text = @"Загрузка Gemini…";
    self.loadingLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    self.loadingLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    self.loadingLabel.textAlignment = NSTextAlignmentCenter;
    self.loadingLabel.hidden = YES;
    [self.view addSubview:self.loadingLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.loadingSpinner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.loadingSpinner.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-14.0],
        [self.loadingLabel.topAnchor constraintEqualToAnchor:self.loadingSpinner.bottomAnchor constant:12.0],
        [self.loadingLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor]
    ]];
}

- (void)setupErrorOverlayWithBackgroundColor:(UIColor *)bgColor {
    self.errorOverlay = [[UIView alloc] init];
    self.errorOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    self.errorOverlay.backgroundColor = bgColor;
    self.errorOverlay.hidden = YES;
    [self.view addSubview:self.errorOverlay];

    self.errorLabel = [[UILabel alloc] init];
    self.errorLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.errorLabel.textColor = [UIColor colorWithWhite:0.9 alpha:1.0];
    self.errorLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightMedium];
    self.errorLabel.textAlignment = NSTextAlignmentCenter;
    self.errorLabel.numberOfLines = 0;
    self.errorLabel.text = @"Не удалось загрузить Gemini.\nПроверь, включён ли VPN.";

    UIButton *retryBtn = [self makeActionButtonWithTitle:@"Повторить"
                                               background:[UIColor systemBlueColor]
                                                   action:@selector(handleRetryTapped)];
    UIButton *safariBtn = [self makeActionButtonWithTitle:@"Открыть в Safari"
                                                background:[UIColor colorWithWhite:0.28 alpha:1.0]
                                                    action:@selector(openCurrentInSafari)];
    UIButton *vpnBtn = [self makeActionButtonWithTitle:@"Настройки VPN"
                                             background:[UIColor colorWithWhite:0.22 alpha:1.0]
                                                 action:@selector(openVPNSettings)];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.errorLabel, retryBtn, safariBtn, vpnBtn]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12.0;
    stack.alignment = UIStackViewAlignmentFill;
    [self.errorOverlay addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [self.errorOverlay.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.errorOverlay.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.errorOverlay.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.errorOverlay.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],

        [stack.centerYAnchor constraintEqualToAnchor:self.errorOverlay.centerYAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:self.errorOverlay.leadingAnchor constant:36.0],
        [stack.trailingAnchor constraintEqualToAnchor:self.errorOverlay.trailingAnchor constant:-36.0],
        [retryBtn.heightAnchor constraintEqualToConstant:46.0],
        [safariBtn.heightAnchor constraintEqualToConstant:46.0],
        [vpnBtn.heightAnchor constraintEqualToConstant:46.0]
    ]];
}

- (UIButton *)makeActionButtonWithTitle:(NSString *)title
                             background:(UIColor *)bg
                                 action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    btn.backgroundColor = bg;
    btn.layer.cornerRadius = 12.0;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)setupGestures {
    // Two-finger long press opens the compact utility menu (works even if shake isn't convenient).
    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleMenuGesture:)];
    longPress.numberOfTouchesRequired = 2;
    longPress.minimumPressDuration = 0.6;
    [self.view addGestureRecognizer:longPress];
}

#pragma mark - Navigation & Actions

static NSString *const kSavedCookiesKey = @"GeminiAppSavedCookiesV1";

- (void)persistCookies {
    WKHTTPCookieStore *store = self.webView.configuration.websiteDataStore.httpCookieStore;
    [store getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
        NSMutableArray<NSDictionary *> *serialized = [NSMutableArray array];
        for (NSHTTPCookie *cookie in cookies) {
            NSDictionary *props = cookie.properties;
            if (!props) continue;
            NSMutableDictionary *clean = [NSMutableDictionary dictionary];
            for (NSString *key in props) {
                id val = props[key];
                if ([val isKindOfClass:[NSString class]] ||
                    [val isKindOfClass:[NSNumber class]] ||
                    [val isKindOfClass:[NSDate class]]) {
                    clean[key] = val;
                }
            }
            if (clean.count > 0) {
                [serialized addObject:clean];
            }
        }
        if (serialized.count > 0) {
            [[NSUserDefaults standardUserDefaults] setObject:serialized forKey:kSavedCookiesKey];
            [[NSUserDefaults standardUserDefaults] synchronize];
        }
    }];
}

- (void)restoreCookiesWithCompletion:(void (^)(void))completion {
    NSArray<NSDictionary *> *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kSavedCookiesKey];
    if (![saved isKindOfClass:[NSArray class]] || saved.count == 0) {
        if (completion) completion();
        return;
    }
    WKHTTPCookieStore *store = self.webView.configuration.websiteDataStore.httpCookieStore;
    dispatch_group_t group = dispatch_group_create();
    for (NSDictionary *props in saved) {
        if (![props isKindOfClass:[NSDictionary class]]) continue;
        NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:props];
        if (!cookie) continue;
        dispatch_group_enter(group);
        [store setCookie:cookie completionHandler:^{
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (completion) completion();
    });
}

- (void)loadGemini {
    self.errorOverlay.hidden = YES;
    self.loadingLabel.hidden = NO;
    [self.loadingSpinner startAnimating];
    NSURL *url = [NSURL URLWithString:kGeminiURLString];
    if (!url) {
        [self.loadingSpinner stopAnimating];
        self.loadingLabel.hidden = YES;
        return;
    }
    [self restoreCookiesWithCompletion:^{
        NSURLRequest *request = [NSURLRequest requestWithURL:url
                                                 cachePolicy:NSURLRequestUseProtocolCachePolicy
                                             timeoutInterval:15.0];
        [self.webView loadRequest:request];
    }];
}

- (void)openCurrentInSafari {
    NSURL *current = self.webView.URL ?: [NSURL URLWithString:kGeminiURLString];
    if (current) {
        [[UIApplication sharedApplication] openURL:current options:@{} completionHandler:nil];
    }
}

- (void)handleRefresh:(UIRefreshControl *)sender {
    if (self.webView.URL) {
        [self.webView reload];
    } else {
        [self loadGemini];
    }
}

- (void)handleRetryTapped {
    [self loadGemini];
}

- (void)openVPNSettings {
    NSURL *url = [NSURL URLWithString:kVPNPrefsURLString];
    if (url) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

- (void)handleMenuGesture:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self presentQuickMenu];
    }
}

- (void)motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event {
    if (motion == UIEventSubtypeMotionShake) {
        [self presentQuickMenu];
    }
}

- (void)presentQuickMenu {
    if (self.presentedViewController) {
        return;
    }

    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:@"Gemini"
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Перезагрузить страницу"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [self.webView reload];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Настройки VPN"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        [self openVPNSettings];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Открыть в Safari"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        NSURL *current = self.webView.URL ?: [NSURL URLWithString:kGeminiURLString];
        if (current) {
            [[UIApplication sharedApplication] openURL:current options:@{} completionHandler:nil];
        }
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Очистить кэш (без выхода)"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        NSSet<NSString *> *types = [NSSet setWithArray:@[
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache
        ]];
        [[WKWebsiteDataStore defaultDataStore] removeDataOfTypes:types
                                                   modifiedSince:[NSDate dateWithTimeIntervalSince1970:0]
                                               completionHandler:^{
            [self.webView reload];
        }];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];

    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - WKNavigationDelegate

- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation {
    (void)webView;
    (void)navigation;
    [self.loadingSpinner stopAnimating];
    self.loadingLabel.hidden = YES;
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    (void)webView;
    (void)navigation;
    [self.refreshControl endRefreshing];
    [self.loadingSpinner stopAnimating];
    self.loadingLabel.hidden = YES;
    self.errorOverlay.hidden = YES;
    [self persistCookies];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    NSLog(@"[GeminiApp] WebContent process terminated; reloading");
    [webView reload];
}

- (void)webView:(WKWebView *)webView
    didFailProvisionalNavigation:(WKNavigation *)navigation
                       withError:(NSError *)error {
    (void)webView;
    (void)navigation;
    [self.refreshControl endRefreshing];
    [self.loadingSpinner stopAnimating];
    self.loadingLabel.hidden = YES;
    if (error.code == NSURLErrorCancelled) {
        return;
    }
    NSLog(@"[GeminiApp] Load failed: %@", error.localizedDescription);
    self.errorLabel.text = [NSString stringWithFormat:
                            @"Не удалось загрузить Gemini.\nПроверь, работает ли VPN.\n\n(%@)",
                            error.localizedDescription];
    self.errorOverlay.hidden = NO;
}

- (void)webView:(WKWebView *)webView
    didFailNavigation:(WKNavigation *)navigation
            withError:(NSError *)error {
    (void)webView;
    (void)navigation;
    [self.refreshControl endRefreshing];
    [self.loadingSpinner stopAnimating];
    self.loadingLabel.hidden = YES;
    if (error.code == NSURLErrorCancelled) {
        return;
    }
    NSLog(@"[GeminiApp] Navigation error: %@", error.localizedDescription);
}

- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSURL *url = navigationAction.request.URL;
    if (!url) {
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }

    NSString *scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
        if ([scheme isEqualToString:@"about"] || [scheme isEqualToString:@"blob"]) {
            decisionHandler(WKNavigationActionPolicyAllow);
            return;
        }
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }

    // Keep Google / Gemini / OAuth navigation inside the app; open unrelated external links in Safari.
    NSString *host = url.host.lowercaseString ?: @"";
    BOOL isInternal = [host hasSuffix:@"google.com"] ||
                      [host hasSuffix:@"googleapis.com"] ||
                      [host hasSuffix:@"gstatic.com"] ||
                      [host hasSuffix:@"googleusercontent.com"] ||
                      [host hasSuffix:@"youtube.com"] ||
                      [host isEqualToString:@"accounts.google.ru"] ||
                      [host hasSuffix:@".google.ru"];

    if (!isInternal && navigationAction.targetFrame.isMainFrame &&
        navigationAction.navigationType == WKNavigationTypeLinkActivated) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
    }

    decisionHandler(WKNavigationActionPolicyAllow);
}

#pragma mark - WKUIDelegate

- (WKWebView *)webView:(WKWebView *)webView
createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
   forNavigationAction:(WKNavigationAction *)navigationAction
        windowFeatures:(WKWindowFeatures *)windowFeatures {
    // Handle target="_blank" (e.g. Google Sign-In popups) in the same WebView.
    if (!navigationAction.targetFrame.isMainFrame && navigationAction.request.URL) {
        [webView loadRequest:navigationAction.request];
    }
    return nil;
}

@end
