#import "TLIOMobileFramebuffer.h"
#import "TLLog.h"
#include <dlfcn.h>

// ---- 私有类型与函数指针签名 ----
// iOS 上 IOMobileFramebuffer 私有框架。符号签名来自公开研究，需真机验证。
typedef struct IOMobileFramebuffer *IOMobileFramebufferRef;

typedef IOReturn (*FN_IOMobileFramebufferGetMainDisplay)(IOMobileFramebufferRef *);
typedef IOReturn (*FN_IOMobileFramebufferGetLayerDefaultSurface)(IOMobileFramebufferRef, int, IOSurfaceRef *);

static void *gIOFBHandle = NULL;
static FN_IOMobileFramebufferGetMainDisplay gGetMainDisplay = NULL;
static FN_IOMobileFramebufferGetLayerDefaultSurface gGetDefaultSurface = NULL;
static const char *gLastError = "not loaded";

BOOL TLIOFB_Load(void) {
    if (gIOFBHandle && gGetMainDisplay && gGetDefaultSurface) return YES;

    // iOS 15+（含 rootless）私有框架位于 dyld shared cache，完整路径通常仍能
    // dlopen 成功；但不同越狱环境缓存索引行为有差异，按"最可能成功"排序多试
    // 几种写法：纯框架名（dyld 按名字查 cache）→ 相对 framework 路径 → 绝对路径。
    const char *paths[] = {
        "IOMobileFramebuffer",
        "IOMobileFramebuffer.framework/IOMobileFramebuffer",
        "/System/Library/PrivateFrameworks/IOMobileFramebuffer.framework/IOMobileFramebuffer",
        "/var/jb/System/Library/PrivateFrameworks/IOMobileFramebuffer.framework/IOMobileFramebuffer",
        NULL
    };
    for (int i = 0; paths[i]; i++) {
        gIOFBHandle = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
        if (gIOFBHandle) break;
    }
    if (!gIOFBHandle) {
        gLastError = dlerror();
        TLError(@"dlopen IOMobileFramebuffer 失败: %s", gLastError);
        return NO;
    }

    gGetMainDisplay = (FN_IOMobileFramebufferGetMainDisplay)
        dlsym(gIOFBHandle, "IOMobileFramebufferGetMainDisplay");
    gGetDefaultSurface = (FN_IOMobileFramebufferGetLayerDefaultSurface)
        dlsym(gIOFBHandle, "IOMobileFramebufferGetLayerDefaultSurface");

    if (!gGetMainDisplay || !gGetDefaultSurface) {
        gLastError = "dlsym: IOMobileFramebufferGetMainDisplay / GetLayerDefaultSurface 未找到";
        TLError(@"%s", gLastError);
        return NO;
    }
    gLastError = "ok";
    TLLog(@"IOMobileFramebuffer 私有符号加载成功");
    return YES;
}

IOSurfaceRef TLIOFB_CopyDefaultSurface(void) {
    if (!TLIOFB_Load()) return NULL;

    IOMobileFramebufferRef fb = NULL;
    IOReturn ret = gGetMainDisplay(&fb);
    if (ret != 0 || !fb) {
        gLastError = "IOMobileFramebufferGetMainDisplay 失败";
        TLError(@"%s (ret=%d)", gLastError, ret);
        return NULL;
    }

    IOSurfaceRef surface = NULL;
    // surface 参数：0 = kIOMobileFramebufferLayerDefaultMain
    ret = gGetDefaultSurface(fb, 0, &surface);
    if (ret != 0 || !surface) {
        gLastError = "IOMobileFramebufferGetLayerDefaultSurface 失败";
        TLError(@"%s (ret=%d)", gLastError, ret);
        return NULL;
    }
    return surface; // 调用方 CFRelease
}

CVPixelBufferRef TLIOFB_CreatePixelBufferFromSurface(IOSurfaceRef surface) {
    if (!surface) return NULL;
    CVPixelBufferRef pb = NULL;
    NSDictionary *attrs = @{
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
    };
    CVReturn cvret = CVPixelBufferCreateWithIOSurface(
        kCFAllocatorDefault,
        surface,
        (__bridge CFDictionaryRef)attrs,
        &pb
    );
    if (cvret != kCVReturnSuccess || !pb) {
        gLastError = "CVPixelBufferCreateWithIOSurface 失败";
        TLError(@"%s (cvret=%d)", gLastError, cvret);
        return NULL;
    }
    return pb; // 调用方 CVPixelBufferRelease
}

const char *TLIOFB_LastError(void) { return gLastError ? gLastError : "unknown"; }
