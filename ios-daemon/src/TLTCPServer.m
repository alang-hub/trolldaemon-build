#import "TLTCPServer.h"
#import "TLConfig.h"
#import "TLLog.h"
#import "TLProtocol.h"
#import "TLVideoEncoder.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>

@interface TLTCPServer ()
@property (nonatomic, assign) UInt16 port;
@property (nonatomic, assign) int listenFd;
@property (nonatomic, assign) int clientFd;
@property (nonatomic, assign) BOOL running;
@property (nonatomic, assign) BOOL hasClient;
@property (nonatomic, assign) BOOL headerSent;
@property (nonatomic, strong) dispatch_queue_t acceptQueue;
@property (nonatomic, strong) dispatch_source_t acceptSource;
@property (nonatomic, strong) NSData *parameterSetsCache; // 最近一组 SPS/PPS（Annex-B）
@property (nonatomic, assign) NSUInteger streamWidth;
@property (nonatomic, assign) NSUInteger streamHeight;
@end

@implementation TLTCPServer

- (instancetype)initWithPort:(UInt16)port {
    self = [super init];
    if (self) {
        _port = port;
        _listenFd = -1;
        _clientFd = -1;
        _acceptQueue = dispatch_queue_create("com.trolllink.tcp", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)setStreamWidth:(NSUInteger)width height:(NSUInteger)height {
    self.streamWidth = width;
    self.streamHeight = height;
}

- (BOOL)startWithError:(NSError **)error {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        if (error) *error = [NSError errorWithDomain:@"TLTCPServer" code:errno userInfo:@{NSLocalizedDescriptionKey:@"socket 创建失败"}];
        return NO;
    }
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes)); // iOS 避免 SIGPIPE 杀进程

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(self.port);
    addr.sin_addr.s_addr = INADDR_ANY;
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        if (error) *error = [NSError errorWithDomain:@"TLTCPServer" code:errno userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"bind 端口 %u 失败", self.port]}];
        close(fd);
        return NO;
    }
    if (listen(fd, 1) < 0) {
        close(fd);
        return NO;
    }
    self.listenFd = fd;
    self.running = YES;
    TLLog(@"TCP server 监听 0.0.0.0:%u", self.port);

    __weak TLTCPServer *weakSelf = self;
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, _acceptQueue);
    dispatch_source_set_event_handler(src, ^{
        [weakSelf acceptClient];
    });
    dispatch_source_set_cancel_handler(src, ^{
        if (weakSelf.listenFd >= 0) close(weakSelf.listenFd);
    });
    dispatch_resume(src);
    self.acceptSource = src;
    return YES;
}

- (void)acceptClient {
    struct sockaddr_in peer;
    socklen_t len = sizeof(peer);
    int cfd = accept(self.listenFd, (struct sockaddr *)&peer, &len);
    if (cfd < 0) return;

    if (self.clientFd >= 0) {
        TLLog(@"已有客户端，拒绝新连接");
        close(cfd);
        return;
    }
    int yes = 1;
    setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
    self.clientFd = cfd;
    self.hasClient = YES;
    self.headerSent = NO;
    char ip[INET_ADDRSTRLEN];
    inet_ntop(AF_INET, &peer.sin_addr, ip, sizeof(ip));
    TLLog(@"客户端连接: %s:%d", ip, ntohs(peer.sin_port));

    [self sendHeaderAndParameterSetsIfNeeded];
}

- (void)sendHeaderAndParameterSetsIfNeeded {
    if (!self.hasClient || self.clientFd < 0) return;

    TLConfig *cfg = [TLConfig sharedConfig];
    uint32_t w = self.streamWidth  > 0 ? (uint32_t)self.streamWidth  : (uint32_t)cfg.width;
    uint32_t h = self.streamHeight > 0 ? (uint32_t)self.streamHeight : (uint32_t)cfg.height;
    NSData *header = [TLProtocol headerWithWidth:w height:h fps:(uint32_t)cfg.fps];
    // 若编码器还没给出参数集，width/height 用 0 也没关系：客户端主要靠 SPS。
    // 但为了头部有意义，这里用采集实际尺寸（main 会先启动采集再连客户端）。
    [self sendAll:header];
    self.headerSent = YES;
    TLLog(@"已发送协议头 (%lu 字节)", (unsigned long)header.length);

    if (self.parameterSetsCache.length > 0) {
        [self sendAll:self.parameterSetsCache];
        TLLog(@"已发送缓存 SPS/PPS (%lu 字节)", (unsigned long)self.parameterSetsCache.length);
    }
}

/// TLVideoEncoderDelegate：编码输出 Annex-B，推送给客户端。
- (void)encoder:(TLVideoEncoder *)encoder didOutputAnnexB:(const uint8_t *)bytes length:(size_t)length keyframe:(BOOL)keyframe {
    // 每个关键帧前编码器已注入 SPS/PPS；顺便更新缓存供新连接使用。
    if (keyframe) {
        NSData *ps = [encoder currentParameterSetsAnnexB];
        if (ps) self.parameterSetsCache = ps;
    }
    if (!self.hasClient || self.clientFd < 0) return;
    if (!self.headerSent) [self sendHeaderAndParameterSetsIfNeeded];

    NSData *chunk = [NSData dataWithBytes:bytes length:length];
    [self sendAll:chunk];
}

- (BOOL)sendAll:(NSData *)data {
    if (self.clientFd < 0) return NO;
    const uint8_t *p = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining > 0) {
        ssize_t n = send(self.clientFd, p, remaining, 0);
        if (n <= 0) {
            if (errno == EINTR) continue;
            TLError(@"send 失败 (errno=%d)，断开客户端", errno);
            [self disconnectClient];
            return NO;
        }
        p += n;
        remaining -= n;
    }
    return YES;
}

- (void)disconnectClient {
    if (self.clientFd >= 0) {
        close(self.clientFd);
        self.clientFd = -1;
    }
    self.hasClient = NO;
    self.headerSent = NO;
    TLLog(@"客户端断开，等待新连接");
}

- (void)stop {
    self.running = NO;
    [self disconnectClient];
    if (self.acceptSource) {
        dispatch_source_cancel(self.acceptSource);
        self.acceptSource = nil;
    }
    TLLog(@"TCP server 停止");
}

- (void)dealloc {
    [self stop];
}

@end
