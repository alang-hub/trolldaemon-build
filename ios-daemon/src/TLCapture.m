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
@property (nonatomic, assign) IOSurfaceRef surface;   // retained (owned: CFRelease in stop)
@property (nonatomic, assign) NSUInteger frameCount;
/// 保护 running / surface 的跨线程访问（captureQueue 读，main/SIGTERM 写）。
@property (nonatomic, strong) NSLock *stateLock;
@end

@implementation TLCapture

- (instancetype)init {
    self = [super init];
    if (self) {
        _captureQueue = dispatch_queue_create("com.trolllink.capture", DISPATCH_QUEUE_SERIAL);
        _stateLock = [[NSLock alloc] init];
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
    // assign 属性不 retain；srf 本身是 GetLayerDefaultSurface 返回的 +1 引用，
    // 由本对象在 stop/dealloc 中 CFRelease 配平（见头文件 Copy 语义说明）。
    self.surface = srf;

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
    // 防御性钳制：cfg.fps 正常由 parseArguments 保证非 0，但命令行传负数会
    // 经 (NSUInteger)[@"-1" integerValue] 变成一个巨大值，导致 interval == 0
    // （定时器会以 0 间隔疯狂触发，打满 CPU）。这里把它钳制到 [1, 240]。
    uint64_t fps = cfg.fps;
    if (fps == 0 || fps > 240) fps = 60;
    uint64_t interval = NSEC_PER_SEC / fps;
    if (interval == 0) interval = 1;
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
    // 在锁内读取 surface 并创建 CVPixelBuffer：CVPixelBuffer 创建成功后会
    // 自己持有底层 IOSurface，所以把 delegate 回调放到锁外是安全的，且避免
    // 在持锁期间做编码/网络等慢操作。stop 会先置空并解锁后才 CFRelease，
    // 因此这里绝不会拿到一个正在被释放的 surface（UAF）。
    IOSurfaceRef srf = NULL;
    [_stateLock lock];
    if (self.running && self.surface) {
        srf = self.surface;
        CVPixelBufferRef pb = TLIOFB_CreatePixelBufferFromSurface(srf);
        [_stateLock unlock];
        if (pb) {
            id<TLCaptureDelegate> d = self.delegate;
            if (d) [d capture:self didOutputPixelBuffer:pb];
            CVPixelBufferRelease(pb);
            self.frameCount++;
        }
        return;
    }
    [_stateLock unlock];
}

- (void)requestKeyframe {
    // 关键帧由 encoder 侧根据时间间隔与 flush 决定，采集层无需操作。
}

- (void)stop {
    // 先在锁内把 surface 摘下并置空，解锁后再释放；配合 tickFramebuffer 的
    // 锁内读取，保证不会有并发 tick 在 CFRelease 之后仍持有该 IOSurface。
    IOSurfaceRef toRelease = NULL;
    [_stateLock lock];
    self.running = NO;
    if (self.surface) {
        toRelease = self.surface;
        self.surface = NULL;
    }
    [_stateLock unlock];

    if (self.timer) {
        dispatch_source_cancel(self.timer);
        self.timer = nil;
    }
    if (toRelease) CFRelease(toRelease);
    TLLog(@"采集停止");
}

- (void)stopAndWait {
    [self stop];
    // stop 已取消 timer 并置空 surface；此处等 captureQueue 上所有在途 tick
    // 跑完（含其 delegate 回调与编码器 send），保证 shutdown 后续步骤不会
    // 与新帧并发。dispatch_sync 到串行队列构成屏障；仅可从队列外调用。
    if (_captureQueue) {
        dispatch_sync(_captureQueue, ^{});
    }
    TLLog(@"采集已完全停止（在途帧已排空）");
}

- (void)dealloc {
    [self stop];
}

@end
