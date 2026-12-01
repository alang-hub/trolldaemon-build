#import "TLCapture.h"
#import "TLConfig.h"
#import "TLLog.h"
#import <ReplayKit/ReplayKit.h>

/// 备选采集后端：ReplayKit RPScreenRecorder。
///
/// 重要限制（README §7 已标注）：
/// - RPScreenRecorder 是面向 App 的公开 API，依赖前台 App 上下文与用户 consent；
/// - 在无 UI 的 launchd daemon 里通常 startCapture 会失败或立刻被系统暂停；
/// - 锁屏后 ReplayKit 会停止采集；会出现系统录制指示条。
/// 本文件保留为可切换实现，默认不启用（--capture replaykit）。需在真机验证其可用性。

@implementation TLCapture (ReplayKitBackend)

- (BOOL)startReplayKitWithError:(NSError **)error {
    TLLog(@"尝试 ReplayKit 采集后端（daemon 中受限，需真机验证）");

    RPScreenRecorder *recorder = [RPScreenRecorder sharedRecorder];
    if (!recorder.available) {
        if (error) *error = [NSError errorWithDomain:@"TLCapture.ReplayKit" code:2
            userInfo:@{NSLocalizedDescriptionKey: @"RPScreenRecorder 不可用（无 UI 上下文或系统限制）"}];
        TLError(@"RPScreenRecorder unavailable");
        return NO;
    }

    TLConfig *cfg = [TLConfig sharedConfig];
    self.width  = cfg.width  > 0 ? cfg.width  : 1920;
    self.height = cfg.height > 0 ? cfg.height : 1080;

    __weak TLCapture *weakSelf = self;
    [recorder startCaptureWithHandler:^(CMSampleBufferRef sampleBuffer, RPSampleBufferType type, NSError *err) {
        if (err) { TLError(@"ReplayKit 采集错误: %@", err); return; }
        if (type != RPSampleBufferTypeVideo) return;
        CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(sampleBuffer);
        if (!pb) return;
        TLCapture *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.running) return;
        id<TLCaptureDelegate> d = strongSelf.delegate;
        if (d) [d capture:strongSelf didOutputPixelBuffer:pb];
    } completionHandler:^(NSError *err) {
        if (err) {
            TLError(@"ReplayKit startCapture 失败: %@（daemon 中常见，请改用 framebuffer 后端）", err);
        } else {
            TLLog(@"ReplayKit 采集已启动（注意：锁屏会暂停）");
        }
    }];

    if (error) *error = nil;
    self.running = YES;
    return YES; // 异步启动，成功与否以 completionHandler 日志为准
}

@end
