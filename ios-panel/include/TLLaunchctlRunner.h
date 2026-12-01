#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 命令执行结果：完整 stdout+stderr 合并文本 + 退出码。
@interface TLCommandResult : NSObject
@property (nonatomic, copy, readonly) NSString *output;   /// stdout 与 stderr 按产生顺序合并
@property (nonatomic, assign, readonly) int exitCode;
@property (nonatomic, assign, readonly) BOOL succeeded;   /// exitCode == 0
@end

/// 用 posix_spawn 执行外部命令（如 launchctl）并捕获输出。
/// App 以 setuid root 运行，故这里启动的子进程继承 root 权限。
@interface TLLaunchctlRunner : NSObject

/// 同步执行，阻塞当前线程直到进程结束。不要在 main 线程调用（UI 会卡住）。
+ (TLCommandResult *)runSync:(NSArray<NSString *> *)arguments;

/// 异步执行：在后台队列运行，完成后回主队列回调。output 一定非 nil（即使为空）。
+ (void)runAsync:(NSArray<NSString *> *)arguments
      completion:(void (^)(TLCommandResult *result))completion;

/// 便捷封装：launchctl 动作（bootstrap/bootout/kickstart ...）。
+ (void)bootstrap:(void (^)(TLCommandResult *))completion;
+ (void)bootout:(void (^)(TLCommandResult *))completion;
+ (void)kickstart:(void (^)(TLCommandResult *))completion;

@end

NS_ASSUME_NONNULL_END
