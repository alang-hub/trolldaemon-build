#import <Foundation/Foundation.h>

/// PROTOCOL.md 定义的 24 字节小端头部。
typedef struct __attribute__((packed)) {
    uint8_t  magic[4];      // 'T','L','V','D'
    uint8_t  version;       // 1
    uint8_t  codec;         // 1 = H.264
    uint16_t flags;         // bit0: periodic SPS/PPS, bit1: no B-frames
    uint32_t width;
    uint32_t height;
    uint32_t fps;
    uint32_t headerSize;    // 24
} TLStreamHeader;

enum {
    TLStreamHeaderSize = 24,
    TLProtocolVersion  = 1,
    TLCodecH264        = 1,
    TLFlagPeriodicSPSPPS = 1 << 0,
    TLFlagNoBFrames      = 1 << 1,
};

@interface TLProtocol : NSObject
/// 生成 24 字节头部（小端序）。
+ (NSData *)headerWithWidth:(uint32_t)width height:(uint32_t)height fps:(uint32_t)fps;
@end
