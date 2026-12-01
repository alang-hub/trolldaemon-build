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
/// 新连接后等待首个 IDR：在此之前丢弃非关键帧，避免客户端收到非 IDR 花屏。
@property (nonatomic, assign) BOOL awaitingFirstKeyframe;
/// 用于在新连接建立时请求强制 IDR（weak：由 AppDelegate 强持有）。
@property (nonatomic, weak) TLVideoEncoder *encoder;
/// 保护所有 socket 状态：acceptQueue（accept）与 VideoToolbox 编码回调线程
/// （encoder:didOutputAnnexB）并发访问，必须串行化，否则 clientFd 会被一边
/// close 一边 send，导致向已关闭/被复用的 fd 写数据。
@property (nonatomic, strong) NSLock *stateLock;
@end

@implementation TLTCPServer

- (instancetype)initWithPort:(UInt16)port {
    self = [super init];
    if (self) {
        _port = port;
        _listenFd = -1;
        _clientFd = -1;
        _acceptQueue = dispatch_queue_create("com.trolllink.tcp", DISPATCH_QUEUE_SERIAL);
        _stateLock = [[NSLock alloc] init];
    }
    return self;
}

- (void)setStreamWidth:(NSUInteger)width height:(NSUInteger)height {
    [self.stateLock lock];
    self.streamWidth = width;
    self.streamHeight = height;
    [self.stateLock unlock];
}

- (void)setEncoder:(TLVideoEncoder *)encoder {
    [self.stateLock lock];
    self.encoder = encoder;
    [self.stateLock unlock];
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
    [self.stateLock lock];
    self.listenFd = fd;
    self.running = YES;
    [self.stateLock unlock];
    TLLog(@"TCP server 监听 0.0.0.0:%u", self.port);

    __weak TLTCPServer *weakSelf = self;
    int capturedListenFd = fd; // cancel handler 直接用捕获的 fd，不依赖 weakSelf
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, _acceptQueue);
    dispatch_source_set_event_handler(src, ^{
        [weakSelf acceptClient];
    });
    dispatch_source_set_cancel_handler(src, ^{
        if (capturedListenFd >= 0) close(capturedListenFd);
    });
    dispatch_resume(src);
    [self.stateLock lock];
    self.acceptSource = src;
    [self.stateLock unlock];
    return YES;
}

- (void)acceptClient {
    [self.stateLock lock];
    int lfd = self.listenFd;
    [self.stateLock unlock];
    if (lfd < 0) return;

    struct sockaddr_in peer;
    socklen_t len = sizeof(peer);
    int cfd = accept(lfd, (struct sockaddr *)&peer, &len);
    if (cfd < 0) return;

    [self.stateLock lock];
    // 二次校验：stop 可能在 accept 阻塞期间发生，此时 running=NO 且 listenFd 已关闭；
    // 仍接受这个 cfd 会建立一个无人服务的连接并永久占用端口槽位。
    if (!self.running || self.listenFd < 0 || self.clientFd >= 0) {
        [self.stateLock unlock];
        TLLog(@"服务已停止或已有客户端，拒绝新连接");
        close(cfd);
        return;
    }
    int yes = 1;
    setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
    // 慢客户端保护：send 最多阻塞 2 秒，避免编码回调线程被无限卡住。
    struct timeval tv = { .tv_sec = 2, .tv_usec = 0 };
    setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    self.clientFd = cfd;
    self.hasClient = YES;
    self.headerSent = NO;
    // 新连接必须从一个 IDR 开始：设置门闩并请求编码器下一帧强制 IDR。
    // 在此之前到达的非关键帧会在 encoder:didOutputAnnexB 中被丢弃。
    self.awaitingFirstKeyframe = YES;
    TLVideoEncoder *enc = self.encoder;
    [self.stateLock unlock]; // forceKeyframe 内部有自己的锁，避免嵌套持锁

    char ip[INET_ADDRSTRLEN];
    inet_ntop(AF_INET, &peer.sin_addr, ip, sizeof(ip));
    TLLog(@"客户端连接: %s:%d", ip, ntohs(peer.sin_port));
    if (enc) [enc forceKeyframe];

    [self.stateLock lock];
    [self sendHeaderAndParameterSetsLocked];
    [self.stateLock unlock];
}

/// 内部版本：调用方必须已持有 stateLock。
- (void)sendHeaderAndParameterSetsLocked {
    if (!self.hasClient || self.clientFd < 0) return;

    TLConfig *cfg = [TLConfig sharedConfig];
    uint32_t w = self.streamWidth  > 0 ? (uint32_t)self.streamWidth  : (uint32_t)cfg.width;
    uint32_t h = self.streamHeight > 0 ? (uint32_t)self.streamHeight : (uint32_t)cfg.height;
    NSData *header = [TLProtocol headerWithWidth:w height:h fps:(uint32_t)cfg.fps];
    [self sendAllLocked:header];
    self.headerSent = YES;
    TLLog(@"已发送协议头 (%lu 字节)", (unsigned long)header.length);

    if (self.parameterSetsCache.length > 0) {
        [self sendAllLocked:self.parameterSetsCache];
        TLLog(@"已发送缓存 SPS/PPS (%lu 字节)", (unsigned long)self.parameterSetsCache.length);
    }
}

- (void)sendHeaderAndParameterSetsIfNeeded {
    [self.stateLock lock];
    [self sendHeaderAndParameterSetsLocked];
    [self.stateLock unlock];
}

/// TLVideoEncoderDelegate：编码输出 Annex-B，推送给客户端。
- (void)encoder:(TLVideoEncoder *)encoder didOutputAnnexB:(const uint8_t *)bytes length:(size_t)length keyframe:(BOOL)keyframe {
    [self.stateLock lock];
    // 每个关键帧前编码器已注入 SPS/PPS；顺便更新缓存供新连接使用。
    if (keyframe) {
        NSData *ps = [encoder currentParameterSetsAnnexB];
        if (ps) self.parameterSetsCache = ps;
    }
    if (!self.hasClient || self.clientFd < 0) {
        [self.stateLock unlock];
        return;
    }
    // 门闩：新连接后的第一个 IDR 之前，丢弃所有非关键帧。客户端因此不会
    // 收到无法独立解码的 P 帧（否则会花屏约 1 秒直到下一个自然 IDR）。
    if (self.awaitingFirstKeyframe && !keyframe) {
        [self.stateLock unlock];
        return;
    }
    if (keyframe) self.awaitingFirstKeyframe = NO;
    if (!self.headerSent) [self sendHeaderAndParameterSetsLocked];

    NSData *chunk = [NSData dataWithBytes:bytes length:length];
    [self sendAllLocked:chunk];
    [self.stateLock unlock];
}

/// 内部版本：调用方必须已持有 stateLock。失败时调用 disconnectClientLocked。
- (BOOL)sendAllLocked:(NSData *)data {
    if (self.clientFd < 0) return NO;
    const uint8_t *p = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining > 0) {
        ssize_t n = send(self.clientFd, p, remaining, 0);
        if (n <= 0) {
            if (errno == EINTR) continue;
            TLError(@"send 失败 (errno=%d)，断开客户端", errno);
            [self disconnectClientLocked];
            return NO;
        }
        p += n;
        remaining -= n;
    }
    return YES;
}

/// 内部版本：调用方必须已持有 stateLock。
- (void)disconnectClientLocked {
    if (self.clientFd >= 0) {
        close(self.clientFd);
        self.clientFd = -1;
    }
    self.hasClient = NO;
    self.headerSent = NO;
    self.awaitingFirstKeyframe = NO;
    TLLog(@"客户端断开，等待新连接");
}

- (void)disconnectClient {
    [self.stateLock lock];
    [self disconnectClientLocked];
    [self.stateLock unlock];
}

- (void)stop {
    [self.stateLock lock];
    self.running = NO;
    [self disconnectClientLocked];
    // 同步关闭 listenFd 并置 -1：accept 阻塞会被打断返回，其二次校验看到
    // running=NO 就会关闭 cfd 退出；不必等 cancel handler 异步执行。
    int lfd = self.listenFd;
    self.listenFd = -1;
    dispatch_source_t src = self.acceptSource;
    self.acceptSource = nil;
    [self.stateLock unlock];

    if (lfd >= 0) close(lfd);
    if (src) dispatch_source_cancel(src);
    TLLog(@"TCP server 停止");
}

- (void)dealloc {
    [self stop];
}

@end
