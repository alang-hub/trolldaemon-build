#!/bin/bash
# 手动打包 rootless deb（在 build.sh 编译 + ldid 签名之后运行）。
# 用法: ./package.sh build/trolldaemon

set -e

BIN=${1:-build/trolldaemon}
if [ ! -f "$BIN" ]; then
  echo "找不到二进制: $BIN"; exit 1
fi

PKG=pkgroot
rm -rf "$PKG"
mkdir -p "$PKG/DEBIAN" \
         "$PKG/var/jb/usr/bin" \
         "$PKG/var/jb/Library/LaunchDaemons"

cp control "$PKG/DEBIAN/control"
cp postinst "$PKG/DEBIAN/postinst"
cp prerm    "$PKG/DEBIAN/prerm"
chmod 755 "$PKG/DEBIAN/postinst" "$PKG/DEBIAN/prerm"

install -m 755 "$BIN" "$PKG/var/jb/usr/bin/trolldaemon"
install -m 644 com.trolllink.videodaemon.plist \
    "$PKG/var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist"

# 关键：Mac 上构建的文件属主是本地用户（如 501:20）。若原样打进 deb，
# launchd 会拒绝加载 root:wheel 的 plist/二进制，daemon 根本不自启。
# 同时用 chown 与 --root-owner-group 双保险，确保所有条目为 root:wheel。
chown -R root:wheel "$PKG"
DEB=com.trolllink.videodaemon_1.0.0_iphoneos-arm64.deb
dpkg-deb -Zxz --root-owner-group --build "$PKG" "$DEB"
echo "==> 生成 $DEB"
dpkg-deb -I "$DEB" | head -20
