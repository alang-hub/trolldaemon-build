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
    src/TLIOMobileFramebuffer.m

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

# 安装额外文件到 deb
package:
	$(ECHO_NOTHING)echo "请在 theos 布局目录 layout/ 中放置以下文件（见 README）："$(ECHO_END)
	$(ECHO_NOTHING)echo "  layout/var/jb/usr/bin/trolldaemon"$(ECHO_END)
	$(ECHO_NOTHING)echo "  layout/var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist"$(ECHO_END)

include $(THEOS_MAKE_PATH)/aggregate.mk
