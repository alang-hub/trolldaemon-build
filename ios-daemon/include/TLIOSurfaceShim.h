#ifndef TL_IOSURFACE_SHIM_H
#define TL_IOSURFACE_SHIM_H

// 自包含的 IOSurface 最小声明。
// iOS SDK 里没有 <IOSurface/IOSurface.h>（那是 macOS 的路径），
// 这里只声明本工程用到的类型与函数，链接期由 -framework IOSurface 提供符号。
// 这样编译不依赖 iOS SDK 内 IOSurface 头文件的具体放置路径。

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct IOSurface *IOSurfaceRef;

size_t IOSurfaceGetWidth(IOSurfaceRef buffer);
size_t IOSurfaceGetHeight(IOSurfaceRef buffer);
uint32_t IOSurfaceGetPixelFormat(IOSurfaceRef buffer);

#ifdef __cplusplus
}
#endif

#endif // TL_IOSURFACE_SHIM_H
