#import <Foundation/Foundation.h>

/// 极简日志：带时间戳输出到 stdout（launchd 会重定向到日志文件）。
/// verbose 关闭时 TLDebug 不输出；TLLog/TLError 始终输出。
void TLLog(NSString *fmt, ...);
void TLDebug(NSString *fmt, ...);
void TLError(NSString *fmt, ...);
void TLSetVerbose(BOOL verbose);
