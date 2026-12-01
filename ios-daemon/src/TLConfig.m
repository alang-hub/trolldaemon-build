#import "TLConfig.h"
#import "TLLog.h"

@implementation TLConfig

+ (instancetype)sharedConfig {
    static TLConfig *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        c = [[TLConfig alloc] init];
        c.width = 0;
        c.height = 0;
        c.fps = 60;
        c.port = 5902;
        c.bitrate = 12000000;
        c.keyframeInterval = 1.0;
        c.captureBackend = TLCaptureBackendFramebuffer;
        c.verbose = NO;
    });
    return c;
}

- (void)printUsage {
    fprintf(stderr,
        "trolldaemon - iOS screen -> TCP H.264 Annex-B stream\n"
        "Usage: trolldaemon [options]\n"
        "  --width N            编码宽度 (0 = 设备原生, default 0)\n"
        "  --height N           编码高度 (0 = 设备原生, default 0)\n"
        "  --fps N              目标帧率 (default 60)\n"
        "  --port N             TCP 监听端口 (default 5902)\n"
        "  --bitrate N          目标码率 bps (default 12000000)\n"
        "  --keyframe-interval S IDR 间隔秒 (default 1.0)\n"
        "  --capture NAME       framebuffer | replaykit (default framebuffer)\n"
        "  --verbose            调试日志\n"
        "  --help               显示本帮助\n");
}

- (BOOL)parseArguments:(NSArray<NSString *> *)argv {
    NSUInteger i = 0;
    while (i < argv.count) {
        NSString *a = argv[i];
        if ([a isEqualToString:@"--help"] || [a isEqualToString:@"-h"]) {
            [self printUsage];
            return NO;
        }
        if ([a isEqualToString:@"--verbose"]) {
            self.verbose = YES;
            i++;
            continue;
        }
        if ([a hasPrefix:@"--"]) {
            if (i + 1 >= argv.count) { TLError(@"缺少参数值: %@", a); [self printUsage]; return NO; }
            NSString *v = argv[++i];
            if ([a isEqualToString:@"--width"]) self.width = (NSUInteger)[v integerValue];
            else if ([a isEqualToString:@"--height"]) self.height = (NSUInteger)[v integerValue];
            else if ([a isEqualToString:@"--fps"]) self.fps = (NSUInteger)[v integerValue];
            else if ([a isEqualToString:@"--port"]) self.port = (UInt16)[v integerValue];
            else if ([a isEqualToString:@"--bitrate"]) self.bitrate = (UInt64)[v longLongValue];
            else if ([a isEqualToString:@"--keyframe-interval"]) self.keyframeInterval = [v doubleValue];
            else if ([a isEqualToString:@"--capture"]) {
                if ([v isEqualToString:@"replaykit"]) self.captureBackend = TLCaptureBackendReplayKit;
                else if ([v isEqualToString:@"framebuffer"]) self.captureBackend = TLCaptureBackendFramebuffer;
                else { TLError(@"未知采集后端: %@", v); return NO; }
            }
            else { TLError(@"未知参数: %@", a); [self printUsage]; return NO; }
            i++;
            continue;
        }
        // 忽略未知位置参数
        i++;
    }
    if (self.fps == 0) self.fps = 60;
    if (self.port == 0) self.port = 5902;
    if (self.bitrate == 0) self.bitrate = 12000000;
    if (self.keyframeInterval <= 0) self.keyframeInterval = 1.0;
    TLSetVerbose(self.verbose);
    return YES;
}

@end
