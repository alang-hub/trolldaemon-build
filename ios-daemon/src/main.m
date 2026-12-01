#import <Foundation/Foundation.h>
#include <signal.h>
#include <stdlib.h>
#import "TLConfig.h"
#import "TLLog.h"
#import "TLCapture.h"
#import "TLVideoEncoder.h"
#import "TLTCPServer.h"
#import "TLProtocol.h"

/// trolldaemon 主入口：采集 -> VideoToolbox 编码 -> TCP Annex-B 推流。
/// 触控由 TrollVNC 负责，不在本进程内。

@interface AppDelegate : NSObject <TLCaptureDelegate>
@property (nonatomic, strong) TLCapture *capture;
@property (nonatomic, strong) TLVideoEncoder *encoder;
@property (nonatomic, strong) TLTCPServer *server;
@property (nonatomic, assign) NSUInteger actualWidth;
@property (nonatomic, assign) NSUInteger actualHeight;
@end

@implementation AppDelegate

#pragma mark - TLCaptureDelegate
- (void)capture:(TLCapture *)capture didOutputPixelBuffer:(CVPixelBufferRef)pixelBuffer {
    if (self.encoder) {
        [self.encoder encodePixelBuffer:pixelBuffer];
    }
}

#pragma mark - 启动流程
- (BOOL)run {
    TLConfig *cfg = [TLConfig sharedConfig];

    // 1) 采集
    self.capture = [[TLCapture alloc] init];
    NSError *capErr = nil;
    if (![self.capture startWithError:&capErr]) {
        TLError(@"采集启动失败: %@", capErr);
        return NO;
    }
    self.actualWidth  = self.capture.width;
    self.actualHeight = self.capture.height;
    TLLog(@"实际采集分辨率: %lux%lu", (unsigned long)self.actualWidth, (unsigned long)self.actualHeight);

    // 2) 编码器（用实际采集尺寸；配置里指定分辨率时未来可在采集层缩放）
    self.encoder = [[TLVideoEncoder alloc] initWithWidth:self.actualWidth height:self.actualHeight];
    NSError *encErr = nil;
    if (![self.encoder startWithError:&encErr]) {
        TLError(@"编码器启动失败: %@", encErr);
        return NO;
    }
    self.capture.delegate = self;

    // 3) TCP server
    self.server = [[TLTCPServer alloc] initWithPort:cfg.port];
    [self.server setStreamWidth:self.actualWidth height:self.actualHeight];
    NSError *srvErr = nil;
    if (![self.server startWithError:&srvErr]) {
        TLError(@"TCP server 启动失败: %@", srvErr);
        return NO;
    }
    self.encoder.delegate = self.server;

    TLLog(@"trolldaemon 就绪；等待客户端连接 TCP %u", cfg.port);
    return YES;
}

- (void)shutdown {
    [self.capture stop];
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

        // 主线程跑 runloop，信号优雅退出
        signal(SIGTERM, SIG_IGN);
        signal(SIGINT,  SIG_IGN);
        dispatch_source_t sigSrc = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(sigSrc, ^{
            TLLog(@"收到 SIGTERM，退出");
            [app shutdown];
            exit(0);
        });
        dispatch_resume(sigSrc);

        [[NSRunLoop mainRunLoop] run];
    }
    return 0;
}
