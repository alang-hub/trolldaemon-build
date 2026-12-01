#import "TLLog.h"
#include <stdarg.h>

static BOOL gVerbose = NO;

void TLSetVerbose(BOOL verbose) { gVerbose = verbose; }

static void TLLogv(const char *level, NSString *fmt, va_list ap) {
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss.SSS";
    NSString *ts = [df stringFromDate:[NSDate date]];
    fprintf(stdout, "[%s] %s %s\n", level, ts.UTF8String, body.UTF8String);
    fflush(stdout);
}

void TLLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt); TLLogv("INFO", fmt, ap); va_end(ap);
}
void TLDebug(NSString *fmt, ...) {
    if (!gVerbose) return;
    va_list ap; va_start(ap, fmt); TLLogv("DBG ", fmt, ap); va_end(ap);
}
void TLError(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt); TLLogv("ERR ", fmt, ap); va_end(ap);
}
