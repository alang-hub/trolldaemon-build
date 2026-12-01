#import <Foundation/Foundation.h>
#import "TLVideoEncoder.h"   // for TLVideoEncoderDelegate

/// TCP 推流服务器：监听端口，接受一个客户端，先发 24 字节头，再推 Annex-B 裸流。
@interface TLTCPServer : NSObject <TLVideoEncoderDelegate>

@property (nonatomic, readonly) BOOL running;
@property (nonatomic, readonly) BOOL hasClient;

- (instancetype)initWithPort:(UInt16)port;

/// 设置写入协议头的实际编码分辨率（由采集层决定，默认 0 表示使用配置值）。
- (void)setStreamWidth:(NSUInteger)width height:(NSUInteger)height;

- (BOOL)startWithError:(NSError **)error;
- (void)stop;

/// 设置编码器引用：新客户端连接时请求强制 IDR，保证首帧可立即解码。
- (void)setEncoder:(TLVideoEncoder *)encoder;

/// 有新客户端连接时，立即发送头部 + 当前 SPS/PPS（若有）。
/// 由 main 在编码器拿到首个参数集后调用一次以确保首帧可解码。
- (void)sendHeaderAndParameterSetsIfNeeded;

@end
