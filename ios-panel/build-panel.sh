#!/bin/bash
# 编译 TrollLink Panel（clang + iphoneos SDK, arm64）。在 Mac 上运行；本机 Windows 不编译。
# 私有权限通过 ldid 假签 + entitlements 提供，编译期只依赖公开框架。

set -e

SDK=${SDK:-iphoneos}
MINOS=${MINOS:-15.0}
CC="$(xcrun -sdk "$SDK" -find clang)"
SDKPATH="$(xcrun -sdk "$SDK" --show-sdk-path)"
OUT="build/TrollLinkPanel"

mkdir -p build

# 收集 src 下所有 .m
SOURCES=$(find src -name '*.m' -print | sort)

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
  -Wno-unused-parameter
)

FRAMEWORKS=(
  -framework Foundation
  -framework UIKit
  -lobjc
)

echo "==> 编译 TrollLinkPanel ($SDK, arm64, min=$MINOS)"
"$CC" "${FLAGS[@]}" $SOURCES -o "$OUT" "${FRAMEWORKS[@]}"

echo "==> 生成 $OUT"
file "$OUT" || true

echo ""
echo "下一步（在 Mac 上）:"
echo "  ./package-panel.sh build/TrollLinkPanel"
