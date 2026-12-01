#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

@class TLCapture;

@protocol TLCaptureDelegate <NSObject>
/// 每采集到一帧调用一次。pixelBuffer 仅在回调期间有效，若需保留请自行 CFRetain。
- (void)capture:(TLCapture *)capture didOutputPixelBuffer:(CVPixelBufferRef)pixelBuffer;
@end

/// 采集后端抽象。由 TLConfig.captureBackend 决定具体实现。
@interface TLCapture : NSObject

@property (nonatomic, weak) id<TLCaptureDelegate> delegate;
@property (nonatomic, assign) NSUInteger width;
@property (nonatomic, assign) NSUInteger height;
@property (nonatomic, assign) BOOL running;

/// 按配置选择后端并启动。成功返回 YES。
- (BOOL)startWithError:(NSError **)error;
- (void)stop;

/// 请求在下一帧编码时强制关键帧（由 encoder 侧执行，这里仅透传语义）。
- (void)requestKeyframe;

@end
