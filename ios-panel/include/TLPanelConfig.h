#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 面板用户配置（写 /var/jb/var/preferences/com.trolllink.panel.plist）。
@interface TLPanelConfig : NSObject
@property (nonatomic, assign) NSInteger fps;
@property (nonatomic, assign) NSInteger bitrateMbps;   /// 界面用 Mbps，写 daemon 时换算成 bps
@property (nonatomic, assign) NSInteger port;
@property (nonatomic, assign) double    keyframeInterval;
@property (nonatomic, copy)   NSString *capture;       /// framebuffer / replaykit

+ (instancetype)load;
- (BOOL)save;                  /// 写到面板 prefs plist
- (void)resetDefaults;

/// 把当前配置应用到 daemon：重写 launchd plist 的 ProgramArguments 并修正属主。
/// 成功返回 YES；失败时 error 被填充。调用方随后应 kickstart 使配置生效。
- (BOOL)applyToDaemonWithError:(NSError **)error;

/// launchd plist 路径（也供其他层复用）
+ (NSString *)launchdPlistPath;
+ (NSString *)preferencesPath;

@end

NS_ASSUME_NONNULL_END
