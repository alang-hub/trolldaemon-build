#import "TLProtocol.h"
#import <Foundation/Foundation.h>
#include <string.h>

@implementation TLProtocol

+ (NSData *)headerWithWidth:(uint32_t)width height:(uint32_t)height fps:(uint32_t)fps {
    TLStreamHeader h;
    memset(&h, 0, sizeof(h));
    h.magic[0]='T'; h.magic[1]='L'; h.magic[2]='V'; h.magic[3]='D';
    h.version = TLProtocolVersion;
    h.codec   = TLCodecH264;
    // arm64 iOS 是小端，结构体内存布局与 PROTOCOL.md 的“小端序”一致，
    // 直接赋值即可得到正确的 wire 字节（flags = 0x0003 -> 03 00）。
    h.flags   = (uint16_t)(TLFlagPeriodicSPSPPS | TLFlagNoBFrames);
    h.width   = width;
    h.height  = height;
    h.fps     = fps;
    h.headerSize = TLStreamHeaderSize;
    return [NSData dataWithBytes:&h length:TLStreamHeaderSize];
}

@end
