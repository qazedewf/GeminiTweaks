#import "AppDelegate.h"
#import "GeminiViewController.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [UIColor colorWithRed:0.075 green:0.075 blue:0.078 alpha:1.0];
    self.window.rootViewController = [[GeminiViewController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}

@end
