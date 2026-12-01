# theos Makefile — rootless 打包
# 在 Mac 上：make package THEOS_PACKAGE_SCHEME=rootless

include $(THEOS)/makefiles/common.mk

TOOL_NAME = trolldaemon
trolldaemon_FILES = \
    src/main.m \
    src/TLConfig.m \
    src/TLLog.m \
    src/TLProtocol.m \
    src/TLCapture.m \
    src/TLCapture+ReplayKit.m \
    src/TLVideoEncoder.m \
    src/TLTCPServer.m \
    src/TLIOMobileFramebuffer.m \
    src/TLStatus.m

trolldaemon_FRAMEWORKS = Foundation CoreVideo CoreMedia VideoToolbox IOSurface QuartzCore UIKit ReplayKit
trolldaemon_PRIVATE_FRAMEWORKS =
trolldaemon_LIBRARIES = objc dl

# 私有 API 通过 dlopen/dlsym 解析；不需要私有头文件。
# 若 IOSurface 在 rootless SDK 中链接失败，可改用 theos 的 private framework 路径。
trolldaemon_CFLAGS = -fobjc-arc -O2 -std=gnu11
trolldaemon_LDFLAGS = -Wl,-rpath,/usr/lib

include $(THEOS_MAKE_PATH)/tool.mk

# ---- 打包布局（rootless: 前缀 /var/jb）----
THEOS_PACKAGE_BASE_VERSION = 1.0.0

after-install::
	install.exec "launchctl bootout system /var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist 2>/dev/null || true"
	install.exec "launchctl bootstrap system /var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist"

# 注意：本 Makefile 依赖 layout/ 目录提供 plist/postinst/prerm。
# 仓库未附带 layout/，直接 `make package` 不会产出含自启配置的完整 deb。
# 请先按 README §3「方案 B：theos 出 deb」补齐 layout/，或改用推荐路径
# （build.sh + ldid + package.sh，见 README §3 方案 A / CI-BUILD.md）。

include $(THEOS_MAKE_PATH)/aggregate.mk
