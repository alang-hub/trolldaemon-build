#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

@class TLVideoEncoder;

@protocol TLVideoEncoderDelegate <NSObject>
/// 编码输出到 Annex-B 裸流（一个 access unit 的字节，含起始码）。
/// 调用方需尽快发送或复制；bytes 缓冲区在回调返回后可能失效。
- (void)encoder:(TLVideoEncoder *)encoder didOutputAnnexB:(const uint8_t *)bytes length:(size_t)length keyframe:(BOOL)keyframe;
@end

@interface TLVideoEncoder : NSObject

@property (nonatomic, weak) id<TLVideoEncoderDelegate> delegate;
@property (nonatomic, readonly) NSUInteger width;
@property (nonatomic, readonly) NSUInteger height;
@property (nonatomic, readonly) BOOL running;

- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height;

- (BOOL)startWithError:(NSError **)error;
- (void)stop;

/// 送入一帧待编码（像素 buffer 来自采集层）。
- (void)encodePixelBuffer:(CVPixelBufferRef)pixelBuffer;

/// 请求下一个编码帧为关键帧。
- (void)forceKeyframe;

/// 当前 SPS/PPS 的 Annex-B 形式（含起始码），供连接建立时注入。
/// 在 session 建立并收到首个 parameter set 后有效。
- (NSData *)currentParameterSetsAnnexB;

@end
