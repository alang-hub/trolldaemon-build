#!/bin/bash
# 组装 rootless deb：TrollLinkPanel.app -> /var/jb/Applications/
# 用法: ./package-panel.sh build/TrollLinkPanel
# 在 Mac 上运行（需 ldid + dpkg-deb）；本机 Windows 不执行。

set -e

BIN=${1:-build/TrollLinkPanel}
if [ ! -f "$BIN" ]; then
  echo "找不到二进制: $BIN"; exit 1
fi

APPDIR="TrollLinkPanel.app"
APPROOT="/var/jb/Applications/$APPDIR"
PKG=pkgroot

rm -rf "$APPDIR" "$PKG"
mkdir -p "$APPDIR" "$PKG/DEBIAN"
mkdir -p "$PKG/var/jb/Applications"

# ---- 组装 App bundle ----
cp "$BIN" "$APPDIR/TrollLinkPanel"
cp Info.plist "$APPDIR/Info.plist"
mkdir -p "$APPDIR/Resources"
# rootless SpringBoard 认约定名 Icon.png；两种都放确保图标显示
cp Resources/AppIcon.png "$APPDIR/Icon.png"
cp Resources/AppIcon.png "$APPDIR/Resources/Icon.png"

# ---- ldid 假签（越狱用）+ setuid root ----
# 注意顺序：先签名（ldid 只改 Mach-O 代码目录），再改权限位（不动代码哈希）。
# 属主统一由 dpkg-deb --root-owner-group 在打包时写成 0:0，无需 chown
# （非 root 的 CI runner 上 chown 会 Operation not permitted）。
ldid -Sentitlements.plist "$APPDIR/TrollLinkPanel"
find "$APPDIR" -type d -exec chmod 755 {} \;
find "$APPDIR" -type f -exec chmod 644 {} \;
chmod 4755 "$APPDIR/TrollLinkPanel"     # setuid root：执行 launchctl 需要

# ---- 放入 deb 根 ----
cp -a "$APPDIR" "$PKG/var/jb/Applications/"

# ---- DEBIAN 脚本 ----
cp control "$PKG/DEBIAN/control"
cp postinst "$PKG/DEBIAN/postinst"
chmod 755 "$PKG/DEBIAN/postinst"

# 属主由下方 dpkg-deb --root-owner-group 统一写成 0:0，无需 chown（兼容非 root CI）

DEB=com.trolllink.panel_1.0.0_iphoneos-arm64.deb
dpkg-deb -Zxz --root-owner-group --build "$PKG" "$DEB"
echo "==> 生成 $DEB"
dpkg-deb -I "$DEB" | head -20
