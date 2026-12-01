#import "AppDelegate.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    // iOS 13+ 场景生命周期由 SceneDelegate 承载；这里不做 window 初始化。
    return YES;
}

// 兼容 iOS 12 及更低（若真机系统是 12，走这条创建 window）
- (void)applicationDidFinishLaunching:(UIApplication *)application API_AVAILABLE(ios(2.0)) {
    if (@available(iOS 13.0, *)) {
        return; // 交给 SceneDelegate
    }
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [NSClassFromString(@"PanelViewController") new];
    [self.window makeKeyAndVisible];
}

@end
