#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TLLogReader : NSObject
+ (NSString *)logPath;
/// 同步读取日志文件最近 maxLines 行；文件不存在或不可读时返回带说明的文本。
+ (NSString *)readLastLines:(NSUInteger)maxLines;
@end

NS_ASSUME_NONNULL_END
