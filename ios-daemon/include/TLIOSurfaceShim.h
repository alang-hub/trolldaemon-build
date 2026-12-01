#ifndef TL_IOSURFACE_SHIM_H
#define TL_IOSURFACE_SHIM_H

// iOS SDK 里 IOSurface 头文件没有 macOS 的 <IOSurface/IOSurface.h> 这个汇总头。
// 需要什么就按可用的头引入：IOSurfaceRef.h 提供类型，IOSurfaceAPI.h 提供函数原型。
// 用 __has_include 保护，兼容不同 Xcode/iOS SDK 版本。

#if __has_include(<IOSurface/IOSurface.h>)
  #import <IOSurface/IOSurface.h>
#else
  #if __has_include(<IOSurface/IOSurfaceRef.h>)
    #import <IOSurface/IOSurfaceRef.h>
  #endif
  #if __has_include(<IOSurface/IOSurfaceAPI.h>)
    #import <IOSurface/IOSurfaceAPI.h>
  #endif
  #if __has_include(<IOSurface/IOSurfaceTypes.h>)
    #import <IOSurface/IOSurfaceTypes.h>
  #endif
#endif

#endif // TL_IOSURFACE_SHIM_H
