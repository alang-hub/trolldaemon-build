#import <Foundation/Foundation.h>
#include <signal.h>
#include <stdlib.h>
#import "TLConfig.h"
#import "TLLog.h"
#import "TLCapture.h"
#import "TLVideoEncoder.h"
#import "TLTCPServer.h"
#import "TLProtocol.h"
#import "TLStatus.h"

/// trolldaemon 主入口：采集 -> VideoToolbox 编码 -> TCP Annex-B 推流。
/// 触控由 TrollVNC 负责，不在本进程内。

@interface AppDelegate : NSObject <TLCaptureDelegate>
@property (nonatomic, strong) TLCapture *capture;
@property (nonatomic, strong) TLVideoEncoder *encoder;
@property (nonatomic, strong) TLTCPServer *server;
@property (nonatomic, assign) NSUInteger actualWidth;
@property (nonatomic, assign) NSUInteger actualHeight;
@property (nonatomic, assign) NSUInteger frameCount;   // 本 delegate 自己计数，避免访问 capture 私有属性
@end

@implementation AppDelegate

#pragma mark - TLCaptureDelegate
- (void)capture:(TLCapture *)capture didOutputPixelBuffer:(CVPixelBufferRef)pixelBuffer {
    if (self.encoder) {
        [self.encoder encodePixelBuffer:pixelBuffer];
        // 每 60 帧更新一次状态文件的帧数，面板可算实时 fps（低开销）。
        NSUInteger f = ++self.frameCount;
        if (f % 60 == 0) {
            TLConfig *cfg = [TLConfig sharedConfig];
            [[TLStatus shared] setStage:@"streaming"
                detail:[NSString stringWithFormat:@"采集中 %lu 帧", (unsigned long)f]
                width:self.actualWidth height:self.actualHeight fps:cfg.fps frames:f
                clients:0 port:cfg.port];
        }
    }
}

#pragma mark - 启动流程
- (BOOL)run {
    TLConfig *cfg = [TLConfig sharedConfig];

    // 0) 状态文件：starting
    [[TLStatus shared] setStage:@"starting" detail:@"初始化中" width:0 height:0 fps:cfg.fps frames:0 clients:0 port:cfg.port];

    // 1) 采集
    self.capture = [[TLCapture alloc] init];
    NSError *capErr = nil;
    if (![self.capture startWithError:&capErr]) {
        TLError(@"采集启动失败: %@", capErr);
        [[TLStatus shared] error:[NSString stringWithFormat:@"采集启动失败: %@", capErr.localizedDescription ?: @"未知"]];
        return NO;
    }
    self.actualWidth  = self.capture.width;
    self.actualHeight = self.capture.height;
    TLLog(@"实际采集分辨率: %lux%lu", (unsigned long)self.actualWidth, (unsigned long)self.actualHeight);
    [[TLStatus shared] setStage:@"capturing"
        detail:[NSString stringWithFormat:@"已采集 %lux%lu", (unsigned long)self.actualWidth, (unsigned long)self.actualHeight]
        width:self.actualWidth height:self.actualHeight fps:cfg.fps frames:0 clients:0 port:cfg.port];

    // 2) 编码器（用实际采集尺寸；配置里指定分辨率时未来可在采集层缩放）
    self.encoder = [[TLVideoEncoder alloc] initWithWidth:self.actualWidth height:self.actualHeight];
    NSError *encErr = nil;
    if (![self.encoder startWithError:&encErr]) {
        TLError(@"编码器启动失败: %@", encErr);
        [[TLStatus shared] error:[NSString stringWithFormat:@"VideoToolbox 编码启动失败: %@", encErr.localizedDescription ?: @"未知"]];
        return NO;
    }
    self.capture.delegate = self;

    // 3) TCP server
    self.server = [[TLTCPServer alloc] initWithPort:cfg.port];
    [self.server setStreamWidth:self.actualWidth height:self.actualHeight];
    NSError *srvErr = nil;
    if (![self.server startWithError:&srvErr]) {
        TLError(@"TCP server 启动失败: %@", srvErr);
        [[TLStatus shared] error:[NSString stringWithFormat:@"TCP %u 监听失败: %@", cfg.port, srvErr.localizedDescription ?: @"未知"]];
        return NO;
    }
    self.encoder.delegate = self.server;
    // 让 server 在新客户端连接时请求强制 IDR（首帧立即解码，避免花屏）。
    [self.server setEncoder:self.encoder];

    TLLog(@"trolldaemon 就绪；等待客户端连接 TCP %u", cfg.port);
    [[TLStatus shared] setStage:@"listening"
        detail:[NSString stringWithFormat:@"等待客户端 TCP %u", cfg.port]
        width:self.actualWidth height:self.actualHeight fps:cfg.fps frames:0 clients:0 port:cfg.port];
    return YES;
}

- (void)shutdown {
    // 先排空采集队列，确保在途帧不会再进入编码器；再停编码器与服务器。
    [self.capture stopAndWait];
    [self.encoder stop];
    [self.server stop];
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // 组装参数（跳过 argv[0]）
        NSMutableArray *args = [NSMutableArray array];
        for (int i = 1; i < argc; i++) {
            [args addObject:[NSString stringWithUTF8String:argv[i]]];
        }
        TLConfig *cfg = [TLConfig sharedConfig];
        if (![cfg parseArguments:args]) {
            return 0; // --help 或参数错误
        }

        AppDelegate *app = [[AppDelegate alloc] init];
        if (![app run]) {
            return 1;
        }

        // 主线程跑 runloop，SIGTERM/SIGINT 均优雅退出。
        // 注意：必须先 signal(..., SIG_IGN) 让内核不要把默认动作套用到信号上，
        // 再由 GCD dispatch source 接管（dispatch source 内部会自行 sigaction）。
        signal(SIGTERM, SIG_IGN);
        signal(SIGINT,  SIG_IGN);
        // 用静态变量持有 source，避免作用域结束被释放；两个信号共用 handler。
        static dispatch_source_t sigTermSrc = nil;
        static dispatch_source_t sigIntSrc  = nil;
        dispatch_queue_t signalQueue = dispatch_get_main_queue();
        dispatch_block_t onSignal = ^{
            [app shutdown];
            exit(0);
        };
        sigTermSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, signalQueue);
        dispatch_source_set_event_handler(sigTermSrc, ^{
            TLLog(@"收到 SIGTERM，退出");
            onSignal();
        });
        sigIntSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, signalQueue);
        dispatch_source_set_event_handler(sigIntSrc, ^{
            TLLog(@"收到 SIGINT，退出");
            onSignal();
        });
        dispatch_resume(sigTermSrc);
        dispatch_resume(sigIntSrc);

        [[NSRunLoop mainRunLoop] run];
    }
    return 0;
}
