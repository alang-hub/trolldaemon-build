#import "TLDaemonProbe.h"
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <string.h>

@implementation TLDaemonProbe

+ (void)probePort:(NSInteger)port
       completion:(void (^)(BOOL, NSString *))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) {
            NSString *d = [NSString stringWithFormat:@"socket 失败: %s", strerror(errno)];
            [self finish:NO detail:d completion:completion];
            return;
        }

        // 非阻塞 connect + select 超时（1 秒），避免 UI 卡住
        int flags = fcntl(fd, F_GETFL, 0);
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);

        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_port = htons((uint16_t)port);
        addr.sin_addr.s_addr = inet_addr("127.0.0.1");

        int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
        BOOL ok = NO;
        NSString *detail = nil;
        if (rc == 0) {
            ok = YES;
            detail = [NSString stringWithFormat:@"127.0.0.1:%ld 可连接", (long)port];
        } else if (errno == EINPROGRESS) {
            fd_set wset;
            FD_ZERO(&wset);
            FD_SET(fd, &wset);
            struct timeval tv = { .tv_sec = 1, .tv_usec = 0 };
            int sel = select(fd + 1, NULL, &wset, NULL, &tv);
            if (sel > 0) {
                int soErr = 0;
                socklen_t len = sizeof(soErr);
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len);
                if (soErr == 0) {
                    ok = YES;
                    detail = [NSString stringWithFormat:@"127.0.0.1:%ld 可连接", (long)port];
                } else {
                    detail = [NSString stringWithFormat:@"连接被拒 (errno=%d)", soErr];
                }
            } else if (sel == 0) {
                detail = @"连接超时 (1s)";
            } else {
                detail = [NSString stringWithFormat:@"select 失败: %s", strerror(errno)];
            }
        } else {
            detail = [NSString stringWithFormat:@"connect 失败: %s", strerror(errno)];
        }
        close(fd);
        [self finish:ok detail:detail completion:completion];
    });
}

+ (void)finish:(BOOL)ok detail:(NSString *)d completion:(void (^)(BOOL, NSString *))completion {
    if (completion) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(ok, d ?: @"");
        });
    }
}

@end
