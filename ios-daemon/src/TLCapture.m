#import "TLCapture.h"
#import "TLConfig.h"
#import "TLLog.h"
#import "TLIOMobileFramebuffer.h"
#import <objc/runtime.h>

// ReplayKit 后端在分类文件 TLCapture+ReplayKit.m 中实现，这里只声明入口。
@interface TLCapture (ReplayKitBackend)
- (BOOL)startReplayKitWithError:(NSError **)error;
@end

@interface TLCapture ()
@property (nonatomic, strong) dispatch_source_t timer;
@property (nonatomic, strong) dispatch_queue_t captureQueue;
@property (nonatomic, assign) IOSurfaceRef surface;   // retained
@property (nonatomic, assign) NSUInteger frameCount;
@end

@implementation TLCapture

- (instancetype)init {
    self = [super init];
    if (self) {
        _captureQueue = dispatch_queue_create("com.trolllink.capture", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (BOOL)startWithError:(NSError **)error {
    TLConfig *cfg = [TLConfig sharedConfig];
    if (cfg.captureBackend == TLCaptureBackendReplayKit) {
        return [self startReplayKitWithError:error];
    }
    return [self startFramebufferWithError:error];
}

- (BOOL)startFramebufferWithError:(NSError **)error {
    TLConfig *cfg = [TLConfig sharedConfig];
    IOSurfaceRef srf = TLIOFB_CopyDefaultSurface();
    if (!srf) {
        if (error) *error = [NSError errorWithDomain:@"TLCapture" code:1
            userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithUTF8String:TLIOFB_LastError()]}];
        return NO;
    }
    self.surface = srf; // retain

    size_t w = IOSurfaceGetWidth(srf);
    size_t h = IOSurfaceGetHeight(srf);
    // 若配置指定了分辨率，仍以 surface 原生尺寸为准（零拷贝无法缩放）；
    // 需要缩放时可在 encoder 侧做（当前版本直出原生）。
    self.width  = (cfg.width  > 0) ? (NSUInteger)w : (NSUInteger)w;
    self.height = (cfg.height > 0) ? (NSUInteger)h : (NSUInteger)h;
    TLLog(@"采集: framebuffer surface %zux%zu, pixelFormat=0x%x",
          w, h, IOSurfaceGetPixelFormat(srf));

    self.running = YES;
    [self startTimer];
    return YES;
}

- (void)startTimer {
    TLConfig *cfg = [TLConfig sharedConfig];
    uint64_t interval = NSEC_PER_SEC / cfg.fps;
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _captureQueue);
    dispatch_source_set_timer(t,
        dispatch_time(DISPATCH_TIME_NOW, 0),
        interval,
        interval / 4); // 允许一定抖动，降低定时器唤醒开销
    __weak TLCapture *weakSelf = self;
    dispatch_source_set_event_handler(t, ^{
        [weakSelf tickFramebuffer];
    });
    dispatch_resume(t);
    self.timer = t;
}

- (void)tickFramebuffer {
    if (!self.running || !self.surface) return;

    CVPixelBufferRef pb = TLIOFB_CreatePixelBufferFromSurface(self.surface);
    if (pb) {
        id<TLCaptureDelegate> d = self.delegate;
        if (d) [d capture:self didOutputPixelBuffer:pb];
        CVPixelBufferRelease(pb);
        self.frameCount++;
    }
}

- (void)requestKeyframe {
    // 关键帧由 encoder 侧根据时间间隔与 flush 决定，采集层无需操作。
}

- (void)stop {
    self.running = NO;
    if (self.timer) {
        dispatch_source_cancel(self.timer);
        self.timer = nil;
    }
    if (self.surface) {
        CFRelease(self.surface);
        self.surface = NULL;
    }
    TLLog(@"采集停止");
}

- (void)dealloc {
    [self stop];
}

@end
