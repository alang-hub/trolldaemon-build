#import "TLLaunchctlRunner.h"
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

/// rootless 下 launchctl 绝对路径。若真机路径不同，改这里一处即可。
static NSString * const kLaunchctlPath = @"/var/jb/bin/launchctl";
static NSString * const kDaemonPlist  = @"/var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist";
static NSString * const kDaemonLabel  = @"system/com.trolllink.videodaemon";

extern char **environ;

@implementation TLCommandResult
- (instancetype)initWithOutput:(NSString *)output exitCode:(int)code {
    self = [super init];
    if (self) {
        _output = [output copy] ?: @"";
        _exitCode = code;
        _succeeded = (code == 0);
    }
    return self;
}
@end

@implementation TLLaunchctlRunner

+ (TLCommandResult *)runSync:(NSArray<NSString *> *)arguments {
    if (arguments.count == 0) {
        return [[TLCommandResult alloc] initWithOutput:@"[错误] 空命令" exitCode:-1];
    }

    int pipefd[2];
    if (pipe(pipefd) != 0) {
        return [[TLCommandResult alloc] initWithOutput:
                [NSString stringWithFormat:@"[错误] pipe() 失败: %s", strerror(errno)] exitCode:-1];
    }

    // 构造 argv（第 0 个是可执行文件路径）
    NSMutableArray<NSString *> *fullArgs = [NSMutableArray arrayWithObject:kLaunchctlPath];
    [fullArgs addObjectsFromArray:arguments];
    int argc = (int)fullArgs.count;
    char **argv = calloc(argc + 1, sizeof(char *));
    for (int i = 0; i < argc; i++) {
        argv[i] = strdup(fullArgs[i].UTF8String);
    }
    argv[argc] = NULL;

    // 子进程 stdout/stderr 都重定向到 pipe 写端
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipefd[0]);

    pid_t pid = -1;
    int spawnErr = posix_spawn(&pid, kLaunchctlPath.UTF8String, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);

    // 父进程不再需要写端
    close(pipefd[1]);

    NSString *output = @"";
    if (spawnErr != 0) {
        output = [NSString stringWithFormat:@"[错误] posix_spawn 失败: %s", strerror(spawnErr)];
        close(pipefd[0]);
    } else {
        // 边读边缓冲，直到 EOF（子进程关闭写端）。不会因管道满而死锁。
        NSMutableData *buf = [NSMutableData data];
        uint8_t chunk[4096];
        ssize_t n;
        while ((n = read(pipefd[0], chunk, sizeof(chunk))) > 0) {
            [buf appendBytes:chunk length:(NSUInteger)n];
        }
        close(pipefd[0]);
        output = [[NSString alloc] initWithData:buf encoding:NSUTF8StringEncoding]
                 ?: [[NSString alloc] initWithData:buf encoding:NSASCIIStringEncoding]
                 ?: @"[输出含非 UTF-8 字节]";
        if (output.length == 0) output = @"(命令无输出)";
    }

    // 释放 argv
    for (int i = 0; i < argc; i++) free(argv[i]);
    free(argv);

    int status = 0;
    if (spawnErr == 0) {
        while (waitpid(pid, &status, 0) < 0) {
            if (errno != EINTR) break;
        }
    }
    int code = (spawnErr == 0) ? WEXITSTATUS(status) : spawnErr;
    return [[TLCommandResult alloc] initWithOutput:output exitCode:code];
}

+ (void)runAsync:(NSArray<NSString *> *)arguments
      completion:(void (^)(TLCommandResult *))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        TLCommandResult *result = [self runSync:arguments];
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(result);
            });
        }
    });
}

#pragma mark - launchctl 动作封装

+ (void)bootstrap:(void (^)(TLCommandResult *))completion {
    [self runAsync:@[@"bootstrap", @"system", kDaemonPlist] completion:completion];
}

+ (void)bootout:(void (^)(TLCommandResult *))completion {
    // 先 bootout（可能失败：服务未注册），把结果作为信息展示，不阻断后续动作。
    [self runAsync:@[@"bootout", @"system", kDaemonPlist] completion:completion];
}

+ (void)kickstart:(void (^)(TLCommandResult *))completion {
    [self runAsync:@[@"kickstart", @"-k", kDaemonLabel] completion:completion];
}

@end
