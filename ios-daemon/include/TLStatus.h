#import <Foundation/Foundation.h>

/// 轻量状态文件：daemon 把当前阶段/错误/统计写到磁盘，供 iOS 面板 App 读取。
/// 文件路径 /var/jb/var/log/trolldaemon.status（JSON）。每次写入原子替换，
/// 面板定时读取即可显示 daemon 到底卡在哪一步。
@interface TLStatus : NSObject

+ (instancetype)shared;

/// 写一个状态快照。所有字段可选，传入的字段会合并进当前状态并落盘。
/// stage: starting | capturing | listening | streaming | error
- (void)setStage:(NSString *)stage
          detail:(NSString * _Nullable)detail
          width:(NSUInteger)width
          height:(NSUInteger)height
             fps:(NSUInteger)fps
          frames:(NSUInteger)frames
        clients:(NSUInteger)clients
            port:(UInt16)port;

/// 快捷错误上报：stage=error，detail=消息。
- (void)error:(NSString *)message;

/// 读取当前状态字典（调试/面板用）。
- (NSDictionary *)current;

@end
