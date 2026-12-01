#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 通过 TCP connect 到 127.0.0.1:port 判断 daemon 是否在监听推流端口。
@interface TLDaemonProbe : NSObject
/// 异步探测。结果回主队列；listening=YES 表示端口可连接（connect 成功）。
+ (void)probePort:(NSInteger)port
       completion:(void (^)(BOOL listening, NSString *detail))completion;
@end

NS_ASSUME_NONNULL_END
