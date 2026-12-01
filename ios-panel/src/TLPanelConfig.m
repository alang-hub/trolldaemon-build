#import "TLPanelConfig.h"
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

static NSString * const kLaunchdPlist = @"/var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist";
static NSString * const kPrefsPlist   = @"/var/jb/var/preferences/com.trolllink.panel.plist";

@implementation TLPanelConfig

+ (NSString *)launchdPlistPath { return kLaunchdPlist; }
+ (NSString *)preferencesPath  { return kPrefsPlist; }

+ (instancetype)load {
    TLPanelConfig *cfg = [[TLPanelConfig alloc] init];
    [cfg resetDefaults];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kPrefsPlist];
    if (d) {
        if (d[@"fps"])            cfg.fps            = [d[@"fps"] integerValue];
        if (d[@"bitrateMbps"])    cfg.bitrateMbps    = [d[@"bitrateMbps"] integerValue];
        if (d[@"port"])           cfg.port           = [d[@"port"] integerValue];
        if (d[@"keyframe"])       cfg.keyframeInterval = [d[@"keyframe"] doubleValue];
        if ([d[@"capture"] isKindOfClass:NSString.class]) cfg.capture = d[@"capture"];
    }
    return cfg;
}

- (void)resetDefaults {
    self.fps = 60;
    self.bitrateMbps = 12;
    self.port = 5902;
    self.keyframeInterval = 1.0;
    self.capture = @"framebuffer";
}

- (NSDictionary *)prefsDictionary {
    return @{ @"fps": @(self.fps),
              @"bitrateMbps": @(self.bitrateMbps),
              @"port": @(self.port),
              @"keyframe": @(self.keyframeInterval),
              @"capture": self.capture };
}

/// 写文件并强制 root:wheel 644（面板 setuid root，且 plist 在 rootless 分区）。
- (BOOL)writeDict:(NSDictionary *)dict toPath:(NSString *)path error:(NSError **)error {
    // 确保父目录存在
    NSString *dir = [path stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil error:nil];
    if (![dict writeToFile:path atomically:YES]) {
        if (error) *error = [NSError errorWithDomain:@"TLPanelConfig" code:1 userInfo:@{
            NSLocalizedDescriptionKey: [NSString stringWithFormat:@"无法写入 %@", path] }];
        return NO;
    }
    // 属主/权限：setuid root 进程有权 chown
    chown(path.UTF8String, 0, 0);
    chmod(path.UTF8String, 0644);
    return YES;
}

- (BOOL)save {
    return [self writeDict:[self prefsDictionary] toPath:kPrefsPlist error:NULL];
}

- (BOOL)applyToDaemonWithError:(NSError **)error {
    // 先存面板配置
    if (![self save]) {
        if (error) *error = [NSError errorWithDomain:@"TLPanelConfig" code:2 userInfo:@{
            NSLocalizedDescriptionKey: @"保存面板配置失败" }];
        return NO;
    }

    // 读现有 launchd plist，保留除 ProgramArguments 外的所有键
    NSMutableDictionary *launchd = [[NSDictionary dictionaryWithContentsOfFile:kLaunchdPlist] mutableCopy];
    if (!launchd) {
        if (error) *error = [NSError errorWithDomain:@"TLPanelConfig" code:3 userInfo:@{
            NSLocalizedDescriptionKey: [NSString stringWithFormat:@"读取 daemon plist 失败: %@", kLaunchdPlist] }];
        return NO;
    }

    NSString *exe = @"/var/jb/usr/bin/trolldaemon";
    uint64_t bitrateBps = (uint64_t)self.bitrateMbps * 1000000ULL;
    NSArray *args = @[
        exe,
        @"--port",            @(self.port).stringValue,
        @"--fps",             @(self.fps).stringValue,
        @"--bitrate",         @(bitrateBps).stringValue,
        @"--keyframe-interval", [NSString stringWithFormat:@"%.2f", self.keyframeInterval],
        @"--capture",         self.capture,
    ];
    launchd[@"ProgramArguments"] = args;

    if (![self writeDict:launchd toPath:kLaunchdPlist error:error]) return NO;
    return YES;
}

@end
