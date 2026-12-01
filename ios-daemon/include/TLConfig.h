#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, TLCaptureBackend) {
    TLCaptureBackendFramebuffer = 0,  // IOMobileFramebuffer + IOSurface（默认）
    TLCaptureBackendReplayKit   = 1,  // RPScreenRecorder（daemon 中受限）
};

@interface TLConfig : NSObject

@property (nonatomic, assign) NSUInteger width;              // 0 = 设备原生
@property (nonatomic, assign) NSUInteger height;             // 0 = 设备原生
@property (nonatomic, assign) NSUInteger fps;                // 默认 60
@property (nonatomic, assign) UInt16 port;                   // 默认 5902
@property (nonatomic, assign) UInt64 bitrate;                // bps，默认 12 Mbps
@property (nonatomic, assign) NSTimeInterval keyframeInterval; // 秒，默认 1.0
@property (nonatomic, assign) TLCaptureBackend captureBackend;
@property (nonatomic, assign) BOOL verbose;

+ (instancetype)sharedConfig;
/// 解析 argv。成功返回 YES；--help 或错误返回 NO（并打印用法）。
- (BOOL)parseArguments:(NSArray<NSString *> *)argv;
- (void)printUsage;
@end
