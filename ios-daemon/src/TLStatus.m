#import "TLStatus.h"
#include <unistd.h>
#include <time.h>

static NSString *const kStatusPath = @"/var/jb/var/log/trolldaemon.status";

@implementation TLStatus {
    NSMutableDictionary *_state;
    NSLock *_lock;
}

+ (instancetype)shared {
    static TLStatus *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[TLStatus alloc] init]; });
    return s;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = [[NSLock alloc] init];
        _state = [@{ @"stage": @"starting",
                     @"detail": @"",
                     @"width": @0,
                     @"height": @0,
                     @"fps": @0,
                     @"frames": @0,
                     @"clients": @0,
                     @"port": @5902,
                     @"pid": @(getpid()),
                     @"ts": @(time(NULL)) } mutableCopy];
    }
    return self;
}

- (void)setStage:(NSString *)stage
          detail:(NSString *)detail
          width:(NSUInteger)width
          height:(NSUInteger)height
             fps:(NSUInteger)fps
          frames:(NSUInteger)frames
        clients:(NSUInteger)clients
            port:(UInt16)port {
    [_lock lock];
    _state[@"stage"] = stage ?: @"";
    _state[@"detail"] = detail ?: @"";
    _state[@"width"] = @(width);
    _state[@"height"] = @(height);
    _state[@"fps"] = @(fps);
    _state[@"frames"] = @(frames);
    _state[@"clients"] = @(clients);
    _state[@"port"] = @(port);
    _state[@"pid"] = @(getpid());
    _state[@"ts"] = @(time(NULL));
    NSDictionary *snapshot = [_state copy];
    [_lock unlock];
    [self write:snapshot];
}

- (void)error:(NSString *)message {
    [_lock lock];
    _state[@"stage"] = @"error";
    _state[@"detail"] = message ?: @"unknown error";
    _state[@"ts"] = @(time(NULL));
    NSDictionary *snapshot = [_state copy];
    [_lock unlock];
    [self write:snapshot];
}

- (NSDictionary *)current {
    [_lock lock];
    NSDictionary *s = [_state copy];
    [_lock unlock];
    return s;
}

- (void)write:(NSDictionary *)snapshot {
    NSData *json = [NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil];
    if (!json) return;
    // 原子写：先写临时文件再 rename，避免面板读到半截 JSON。
    NSString *tmp = [kStatusPath stringByAppendingString:@".tmp"];
    [json writeToFile:tmp atomically:YES];
    [[NSFileManager defaultManager] removeItemAtPath:kStatusPath error:nil];
    [[NSFileManager defaultManager] moveItemAtPath:tmp toPath:kStatusPath error:nil];
}

@end
