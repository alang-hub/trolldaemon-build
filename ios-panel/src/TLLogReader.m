#import "TLLogReader.h"

static NSString * const kLogPath = @"/var/jb/var/log/trolldaemon.log";

@implementation TLLogReader

+ (NSString *)logPath { return kLogPath; }

+ (NSString *)readLastLines:(NSUInteger)maxLines {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:kLogPath]) {
        return [NSString stringWithFormat:@"(日志文件不存在：daemon 可能从未启动过，或日志路径不同)\n路径: %@", kLogPath];
    }
    NSError *err = nil;
    NSString *content = [NSString stringWithContentsOfFile:kLogPath
                                                  encoding:NSUTF8StringEncoding
                                                     error:&err];
    if (!content) {
        // 尝试 ASCII 容错
        content = [[NSString alloc] initWithContentsOfFile:kLogPath
                                              encoding:NSASCIIStringEncoding
                                                 error:&err];
    }
    if (!content) {
        return [NSString stringWithFormat:@"(读取日志失败: %@)", err.localizedDescription ?: @"未知错误"];
    }
    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:
                                  [NSCharacterSet newlineCharacterSet]];
    NSUInteger count = lines.count;
    NSUInteger start = (count > maxLines) ? (count - maxLines) : 0;
    NSArray<NSString *> *tail = [lines subarrayWithRange:NSMakeRange(start, count - start)];
    NSString *out = [tail componentsJoinedByString:@"\n"];
    if (out.length == 0) out = @"(日志为空)";
    return out;
}

@end
