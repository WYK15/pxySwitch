#import "pxyAppDelegate.h"
#import "Controllers/PXYRootViewController.h"

@implementation pxyAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    PXYRootViewController *rootVC = [[PXYRootViewController alloc] init];
    self.rootViewController = [[UINavigationController alloc] initWithRootViewController:rootVC];
    self.window.rootViewController = self.rootViewController;
    [self.window makeKeyAndVisible];
    return YES;
}

@end
