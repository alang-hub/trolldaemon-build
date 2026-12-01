#!/bin/bash
# trolldaemon 直接编译脚本（clang + iOS SDK）。
# 在 Mac 上运行；本机 Windows 不编译。
# 私有 API 通过 dlopen/dlsym 解析，链接只需公开框架。

set -e

SDK=${SDK:-iphoneos}
MINOS=${MINOS:-15.0}
CC="$(xcrun -sdk "$SDK" -find clang)"
SDKPATH="$(xcrun -sdk "$SDK" --show-sdk-path)"
OUT="build/trolldaemon"

mkdir -p build

CFILES=$(find src -name '*.m' -print)

FLAGS=(
  -ObjC
  -arch arm64
  -isysroot "$SDKPATH"
  -miphoneos-version-min="$MINOS"
  -fobjc-arc
  -fno-exceptions
  -O2
  -Iinclude
  -Wall
)

FRAMEWORKS=(
  -framework Foundation
  -framework CoreVideo
  -framework CoreMedia
  -framework VideoToolbox
  -framework IOSurface
  -framework QuartzCore
  -framework UIKit        # ReplayKit 后端需要；若仅 framebuffer 可移除
  -framework ReplayKit    # 备选后端；仅 framebuffer 时可移除
  -lobjc
  -ldl
)

echo "==> 编译 trolldaemon ($SDK, arm64, min=$MINOS)"
"$CC" "${FLAGS[@]}" $CFILES -o "$OUT" "${FRAMEWORKS[@]}"

echo "==> 生成 $OUT"
file "$OUT" || true

echo ""
echo "下一步："
echo "  ldid -Sentitlements.plist build/trolldaemon"
echo "  ./package.sh build/trolldaemon"
