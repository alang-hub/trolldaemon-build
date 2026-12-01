#import "TLVideoEncoder.h"
#import "TLConfig.h"
#import "TLLog.h"
#import <VideoToolbox/VideoToolbox.h>
#import <CoreMedia/CoreMedia.h>

@interface TLVideoEncoder ()
@property (nonatomic, assign) NSUInteger width;
@property (nonatomic, assign) NSUInteger height;
@property (nonatomic, assign) BOOL running;
@property (nonatomic, assign) VTCompressionSessionRef session;
@property (nonatomic, strong) NSData *parameterSetsAnnexB; // 缓存的 SPS+PPS（含起始码）
@property (nonatomic, assign) NSUInteger encodedFrames;
@property (nonatomic, assign) NSUInteger keyframes;
@property (nonatomic, assign) BOOL forceKeyframeNext;
/// PTS 计数器：只在 encodePixelBuffer（采集队列，单线程）里递增，避免与
/// 编码回调线程读写的 encodedFrames 竞争导致时间戳重复/跳跃。
@property (nonatomic, assign) NSUInteger ptsCounter;
/// 串行化 encodePixelBuffer（captureQueue）与 stop（SIGTERM 主线程）：
/// 防止 stop 的 CFRelease(_session) 与在途 EncodeFrame 构成 UAF 崩溃。
@property (nonatomic, strong) NSLock *sessionLock;
@end

static const uint8_t kStartCode[4] = {0x00, 0x00, 0x00, 0x01};

/// 把一个 buffer 追加 4 字节起始码 + NAL 内容到目标 NSMutableData。
static void TLAppendAnnexBNAL(NSMutableData *out, const uint8_t *nal, size_t len) {
    [out appendBytes:kStartCode length:4];
    [out appendBytes:nal length:len];
}

/// 从 CMVideoFormatDescription 提取 SPS/PPS 并转成 Annex-B（带起始码）。
/// 返回 nil 表示尚未有 parameter set。
static NSData *TLExtractParameterSets(CMVideoFormatDescriptionRef desc) {
    if (!desc) return nil;
    NSMutableData *out = [NSMutableData data];
    size_t psCount = 0;
    OSStatus st = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(desc, 0, NULL, NULL, &psCount, NULL);
    if (st != noErr) return nil;

    for (size_t i = 0; i < psCount; i++) {
        const uint8_t *ps = NULL;
        size_t psSize = 0;
        int nalHeaderLen = 4; // AVCC 常见 4 字节长度前缀
        st = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(desc, i, &ps, &psSize, NULL, &nalHeaderLen);
        if (st == noErr && ps && psSize > 0) {
            TLAppendAnnexBNAL(out, ps, psSize);
        }
    }
    return out.length > 0 ? out : nil;
}

/// 将 length-prefixed (AVCC) sampleBuffer 的 NALs 转成 Annex-B，追加到 out。
/// 返回 YES 成功。
static BOOL TLConvertSampleToAnnexB(CMSampleBufferRef sample, NSMutableData *out) {
    CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sample);
    if (!bb) return NO;

    size_t total = 0;
    char *data = NULL;
    OSStatus st = CMBlockBufferGetDataPointer(bb, 0, NULL, &total, &data);
    if (st != noErr || !data || total == 0) return NO;

    // 从 format description 获取 NAL 长度前缀字节数（通常 4）
    CMVideoFormatDescriptionRef desc = CMSampleBufferGetFormatDescription(sample);
    int nalLenSize = 4;
    if (desc) {
        size_t dummyCount = 0;
        const uint8_t *dummyPS = NULL;
        size_t dummySize = 0;
        if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(desc, 0, &dummyPS, &dummySize, &dummyCount, &nalLenSize) != noErr) {
            nalLenSize = 4;
        }
    }
    if (nalLenSize < 1 || nalLenSize > 4) nalLenSize = 4;

    size_t off = 0;
    while (off + (size_t)nalLenSize <= total) {
        uint32_t nalLen = 0;
        for (int b = 0; b < nalLenSize; b++) {
            nalLen = (nalLen << 8) | (uint8_t)data[off + b];
        }
        off += nalLenSize;
        if (nalLen == 0 || off + nalLen > total) break;
        TLAppendAnnexBNAL(out, (const uint8_t *)(data + off), nalLen);
        off += nalLen;
    }
    return out.length > 0;
}

@implementation TLVideoEncoder

- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height {
    self = [super init];
    if (self) {
        _width = width;
        _height = height;
        _sessionLock = [[NSLock alloc] init];
    }
    return self;
}

#pragma mark - 编码回调

static void TLCompressionOutputCallback(
    void *cmSession,
    void *sourceFrameRefCon,
    OSStatus status,
    VTEncodeInfoFlags infoFlags,
    CMSampleBufferRef sampleBuffer)
{
    TLVideoEncoder *self = (__bridge TLVideoEncoder *)sourceFrameRefCon;
    if (status != noErr || !sampleBuffer) {
        if (status != noErr) TLError(@"VTCompression 编码失败: %d", (int)status);
        return;
    }
    if (!self || !self.running) return;

    // 判断关键帧：attachment 中 kCMSampleAttachmentKey_NotSync 缺失 = 同步帧(IDR)
    BOOL keyframe = NO;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
    if (attachments && CFArrayGetCount(attachments) > 0) {
        CFDictionaryRef att = CFArrayGetValueAtIndex(attachments, 0);
        keyframe = !CFDictionaryContainsKey(att, kCMSampleAttachmentKey_NotSync);
    }

    CMVideoFormatDescriptionRef desc = CMSampleBufferGetFormatDescription(sampleBuffer);
    NSData *ps = TLExtractParameterSets(desc);
    if (ps) {
        self.parameterSetsAnnexB = ps; // 更新缓存（SPS/PPS 可能变化）
    }

    NSMutableData *annexb = [NSMutableData data];
    // 每个 IDR 前注入当前 SPS/PPS：保证随机接入与参数集更新
    if (keyframe && self.parameterSetsAnnexB.length > 0) {
        [annexb appendData:self.parameterSetsAnnexB];
    }
    if (!TLConvertSampleToAnnexB(sampleBuffer, annexb)) return;

    self.encodedFrames++;
    if (keyframe) self.keyframes++;
    if (self.encodedFrames % 120 == 0) {
        TLDebug(@"编码 %lu 帧 / %lu 关键帧", (unsigned long)self.encodedFrames, (unsigned long)self.keyframes);
    }

    id<TLVideoEncoderDelegate> d = self.delegate;
    if (d) {
        [d encoder:self didOutputAnnexB:(const uint8_t *)annexb.bytes length:annexb.length keyframe:keyframe];
    }
}

#pragma mark - 生命周期

- (BOOL)startWithError:(NSError **)error {
    TLConfig *cfg = [TLConfig sharedConfig];
    OSStatus st = VTCompressionSessionCreate(
        kCFAllocatorDefault,
        (int32_t)self.width,
        (int32_t)self.height,
        kCMVideoCodecType_H264,
        NULL,                                   // 不指定 encoderSpecification，让系统选硬件
        NULL,                                   // imageBufferAttributes
        NULL,
        TLCompressionOutputCallback,
        (__bridge void *)self,                  // sourceFrameRefCon
        &_session
    );
    if (st != noErr || !_session) {
        if (error) *error = [NSError errorWithDomain:@"TLVideoEncoder" code:st
            userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"VTCompressionSessionCreate 失败: %d", (int)st]}];
        TLError(@"VTCompressionSessionCreate 失败: %d", (int)st);
        return NO;
    }

    // ---- 低延迟 + 画质配置 ----
    VTSessionSetProperty(_session, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
    VTSessionSetProperty(_session, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
    // Baseline/Main profile 无 B 帧，降低解码延迟
    VTSessionSetProperty(_session, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel);
    VTSessionSetProperty(_session, kVTCompressionPropertyKey_ExpectedFrameRate,
        (__bridge CFNumberRef)@(cfg.fps));
    VTSessionSetProperty(_session, kVTCompressionPropertyKey_AverageBitRate,
        (__bridge CFNumberRef)@(cfg.bitrate));
    // 限制关键帧间隔（秒）
    VTSessionSetProperty(_session, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration,
        (__bridge CFNumberRef)@(cfg.keyframeInterval));
    // 数据率限制：kVTCompressionPropertyKey_DataRateLimits 的单位是 **字节/秒**，
    // 而 cfg.bitrate 是 **比特/秒**。必须 /8 换算，否则传入值被放大 8 倍，等于
    // 没有限速（真机突发码率可能冲高、TCP 端堆积）。峰值 = 平均 * 1.5，窗口 1 秒。
    uint64_t bytesPerSec = (uint64_t)(cfg.bitrate / 8 * 1.5);
    NSArray *rateLimit = @[ @(bytesPerSec), @(1) ];
    VTSessionSetProperty(_session, kVTCompressionPropertyKey_DataRateLimits,
        (__bridge CFArrayRef)rateLimit);

    st = VTCompressionSessionPrepareToEncodeFrames(_session);
    if (st != noErr) {
        TLError(@"PrepareToEncodeFrames 失败: %d", (int)st);
    }

    self.running = YES;
    TLLog(@"编码器启动: %lux%lu @%lu fps, bitrate=%llu, keyframe=%.1fs",
          (unsigned long)self.width, (unsigned long)self.height,
          (unsigned long)cfg.fps, cfg.bitrate, cfg.keyframeInterval);
    return YES;
}

- (void)encodePixelBuffer:(CVPixelBufferRef)pixelBuffer {
    if (!pixelBuffer) return;
    // 全程持锁：确保 stop 不会在校验 running 之后、EncodeFrame 之前释放 session。
    [_sessionLock lock];
    if (!self.running || !_session) {
        [_sessionLock unlock];
        return;
    }

    // 用本队列独占的 ptsCounter 生成时间戳；不要用编码回调线程也在写的
    // encodedFrames，否则两条线程竞争会让 PTS 重复或倒退。
    NSUInteger cfgFps = [TLConfig sharedConfig].fps;
    if (cfgFps == 0 || cfgFps > 1000) cfgFps = 60;
    NSUInteger ptsValue = self.ptsCounter++;
    CMTime pts = CMTimeMake((int64_t)ptsValue, (int32_t)cfgFps);
    CMTime dur = CMTimeMake(1, (int32_t)cfgFps);
    VTEncodeInfoFlags flags = 0;
    CFDictionaryRef frameProps = NULL;
    NSDictionary *att = nil;
    if (self.forceKeyframeNext) {
        att = @{ (id)kVTEncodeFrameOptionKey_ForceKeyFrame: @YES };
        frameProps = (__bridge CFDictionaryRef)att;
        self.forceKeyframeNext = NO;
    }
    OSStatus st = VTCompressionSessionEncodeFrame(
        _session,
        pixelBuffer,
        pts, dur,
        frameProps,                // 需要时强制本帧为 IDR
        (__bridge void *)self,
        &flags
    );
    [_sessionLock unlock];
    if (st != noErr) {
        TLDebug(@"EncodeFrame 失败: %d", (int)st);
    }
}

- (void)forceKeyframe {
    [_sessionLock lock];
    self.forceKeyframeNext = YES;
    [_sessionLock unlock];
    TLDebug(@"已标记下一帧强制 IDR");
}

- (NSData *)currentParameterSetsAnnexB {
    return self.parameterSetsAnnexB;
}

- (void)stop {
    // 锁内置 running=NO 并完成 session 释放：在途 encodePixelBuffer 要么先
    // 拿到锁完成 EncodeFrame（之后才轮到 stop），要么在锁内看到 running=NO
    // 直接返回，绝不会出现 CFRelease 与 EncodeFrame 并发的 UAF。
    [_sessionLock lock];
    self.running = NO;
    if (_session) {
        VTCompressionSessionCompleteFrames(_session, kCMTimeInvalid);
        VTCompressionSessionInvalidate(_session);
        CFRelease(_session);
        _session = NULL;
    }
    [_sessionLock unlock];
    TLLog(@"编码器停止");
}

- (void)dealloc {
    [self stop];
}

@end
