#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>
// iOS SDK 无 <IOSurface/IOSurface.h>（macOS 路径），用自包含最小声明替代。
#import "TLIOSurfaceShim.h"

/// 私有框架 IOMobileFramebuffer 的运行时封装。
/// 编译期不链接任何私有 framework，全部 dlopen/dlsym 解析，降低对私有头文件的依赖。
/// 真机需验证符号名与签名在目标 iOS 版本（17.3.1）上是否有效。

typedef struct IOMobileFramebuffer *IOMobileFramebufferRef;
typedef int32_t IOReturn;

/// 尝试加载 IOMobileFramebuffer.framework，解析所需符号。成功返回 YES。
BOOL TLIOFB_Load(void);

/// 获取主屏幕默认 IOSurface。返回的 surface 由调用方通过 CFRelease 释放。
/// 失败返回 NULL。
IOSurfaceRef TLIOFB_CopyDefaultSurface(void);

/// 从 IOSurface 创建 CVPixelBuffer（用于喂 VideoToolbox）。失败返回 NULL。
/// 调用方负责 CVPixelBufferRelease。
CVPixelBufferRef TLIOFB_CreatePixelBufferFromSurface(IOSurfaceRef surface);

/// 诊断：返回最近一次错误的说明（静态字符串）。
const char *TLIOFB_LastError(void);
