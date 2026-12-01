# trolldaemon — iOS 版 scrcpy 服务端（投屏视频侧）

把 iPhone 屏幕用 **VideoToolbox 硬件 H.264 编码**，通过 TCP 推裸 Annex-B 流给电脑端解码显示。60fps + 原始清晰度，绕开 TrollVNC 的 Tight 软件编码瓶颈。

触控仍走 TrollVNC（端口 5901），本项目只负责**视频**，两者并行互不干扰。

- 目标设备：iPhone，iOS 17.3.1，**relaxin / Dopamine rootless 越狱**（文件根 `/var/jb`）。
- 安装路径：`/var/jb/usr/bin/trolldaemon`。
- 默认监听 TCP **5902**，协议见 [PROTOCOL.md](PROTOCOL.md)。

> 本机 Windows 无 Xcode/clang/swift/rust/go，**不在此处编译**。本目录是完整源码 + 编译/打包脚本，在 Mac 上编译后安装到手机。

---

## 1. 目录结构

```
ios-daemon/
├── README.md                       本文件
├── PROTOCOL.md                     流协议规范（电脑端实现依据）
├── Makefile                        theos 构建（备选；仓库未含 layout/，需自行补齐）
├── build.sh                        clang + iOS SDK 直接编译（推荐，CI 已验证）
├── package.sh                      手动 dpkg-deb 打包（build.sh 之后用）
├── control                         deb 元数据（theos / package.sh 共用）
├── entitlements.plist              ldid 签名用权限
├── com.trolllink.videodaemon.plist launchd 开机自启配置
├── postinst                        安装后注册 launchd 的脚本
├── prerm                           卸载前停止服务
├── include/
│   ├── TLConfig.h
│   ├── TLLog.h
│   ├── TLProtocol.h
│   ├── TLCapture.h
│   ├── TLVideoEncoder.h
│   ├── TLTCPServer.h
│   └── TLIOMobileFramebuffer.h     私有 API 的 dlsym 封装（无私有头文件依赖）
└── src/
    ├── main.m
    ├── TLConfig.m
    ├── TLLog.m
    ├── TLProtocol.m
    ├── TLCapture.m                 主采集：IOMobileFramebuffer + IOSurface
    ├── TLCapture+ReplayKit.m       备选采集：ReplayKit（daemon 中受限，见 §7）
    ├── TLVideoEncoder.m            VideoToolbox 硬编码 + AVCC→Annex-B
    └── TLTCPServer.m               TCP 监听与推流
```

---

## 2. 采集方案选择及理由

**主方案：IOMobileFramebuffer + IOSurface（零拷贝）**

- `IOMobileFramebufferGetLayerDefaultSurface()` 拿到屏幕的 `IOSurfaceRef`，`CVPixelBufferCreateWithIOSurface()` 包成 `CVPixelBuffer`，直接喂给 VideoToolbox。
- 全程不经过 UIKit、不需要 App 前台、不需要 `RPScreenRecorder` 的用户授权弹窗，**适合 rootless 开机自启的后台 daemon**。
- 私有符号通过 `dlopen/dlsym` 运行时解析，编译期只依赖公开 SDK 的 Foundation/VideoToolbox/CoreMedia/CoreVideo，**不需要私有 framework 头文件**。

**备选方案：ReplayKit（RPScreenRecorder）**

- 公开 API，但在无 UI 的 daemon 里基本不可用：`RPScreenRecorder` 需要前台 App 上下文与用户 consent，锁屏/后台会被系统暂停，且会弹出系统录制指示。
- 代码里保留 `TLCapture+ReplayKit.m` 作为可切换后端，启动参数 `--capture replaykit` 启用。默认 `framebuffer`。
- 诚实标注：**ReplayKit 后端在本场景（无 UI daemon）大概率无法后台采集，需在真机验证；framebuffer 后端为主推方案。**

---

## 3. 在 Mac 上编译

### 前置依赖（二选一）

- **方案 A（推荐，CI 已验证）**：Xcode + iOS SDK（有公开 SDK 即可，因为私有 API 走 dlsym），另需 `ldid`（签名）、`dpkg-deb`（打包）。GitHub Actions 用的就是这条路径（见 CI-BUILD.md）。
- **方案 B（备选）**：安装 [theos](https://github.com/theos/theos)。注意本仓库**未包含 `layout/` 目录**，theos 的 `package:` target 只打印提示、不会自动放入 plist/postinst；要用 theos 需自行创建 `layout/var/jb/...` 与 `layout/DEBIAN/...`（见 Makefile 末尾说明）。

### 方案 A：clang 直接编译 + 手动打包（推荐）

```bash
cd ios-daemon
# 1) 修改 build.sh 顶部的 SDK / 工具链路径（按你本机 Xcode 位置）
./build.sh
#   产出 build/trolldaemon（arm64 Mach-O）

# 2) ldid 签名（rootless 下私有框架访问需要 platform-application 等）
ldid -Sentitlements.plist build/trolldaemon

# 3) 打包 deb
./package.sh build/trolldaemon
#   产出 com.trolllink.videodaemon_1.0.0_iphoneos-arm64.deb
```

> build.sh 使用 `xcrun -sdk iphoneos clang`，需要 Xcode 命令行工具。公开 iOS SDK 足够（私有 API 走 dlsym）。此路径已由 GitHub Actions（macos-latest）验证可编译、签名、打包。

### 方案 B（备选）：theos 出 deb

本仓库未附带 `layout/`，`Makefile` 里的 `package:` target 只打印提示。要用 theos，需先补齐：

```bash
mkdir -p layout/DEBIAN layout/var/jb/usr/bin layout/var/jb/Library/LaunchDaemons
cp com.trolllink.videodaemon.plist layout/var/jb/Library/LaunchDaemons/
cp postinst prerm layout/DEBIAN/ && chmod 755 layout/DEBIAN/postinst layout/DEBIAN/prerm
cp control layout/DEBIAN/control
cp build/trolldaemon layout/var/jb/usr/bin/trolldaemon
# 然后用 theos: make package THEOS_PACKAGE_SCHEME=rootless
```

注意 theos 打包同样要保证 root:wheel 属主（`chown -R root:wheel layout`）。推荐直接用方案 A（build.sh + package.sh），其 deb 布局已固定为 root:wheel。

---

## 4. 安装到 relaxin rootless 设备

手机需已安装 OpenSSH / NewTerm，且知道 root 密码（rootless 默认 `alpine`）。

```bash
# 1) 传 deb
scp com.trolllink.videodaemon_1.0.0_iphoneos-arm64.deb root@<手机IP>:~/ 

# 2) 手机上安装
ssh root@<手机IP>
dpkg -i ~/com.trolllink.videodaemon_1.0.0_iphoneos-arm64.deb
# dpkg 的 postinst 会自动注册 launchd 并启动
```

手动安装（不用 deb）时：

```bash
scp build/trolldaemon root@<手机IP>:/var/jb/usr/bin/trolldaemon
ssh root@<手机IP>
chmod 755 /var/jb/usr/bin/trolldaemon
# 必须带 entitlements 签名：裸 -S 会签成空权限，导致 IOMobileFramebuffer 被拒、采集失败！
ldid -Sentitlements.plist /var/jb/usr/bin/trolldaemon   # 在 Mac 上对构建产物签；手机上若无 plist 需先 scp 过去
cp com.trolllink.videodaemon.plist /var/jb/Library/LaunchDaemons/
chown root:wheel /var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist
chmod 644 /var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist
launchctl bootstrap system /var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist
```

注意 rootless 路径：所有落地文件都在 `/var/jb` 下，plist 里 ProgramArguments 也是 `/var/jb/usr/bin/trolldaemon`。

---

## 5. 启动 / 停止 / 参数

```bash
# 前台直接运行（调试用，看日志）
/var/jb/usr/bin/trolldaemon --port 5902 --fps 60 --bitrate 12000000

# launchd 托管（开机自启，deb 安装后自动完成）
launchctl bootstrap system /var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist
launchctl kickstart -k system/com.trolllink.videodaemon   # 重启
launchctl bootout system/com.trolllink.videodaemon        # 停止

# 进程日志
# stdout/stderr 由 launchd 写到 /var/jb/var/log/trolldaemon.log
```

参数（全部可选）：

| 参数 | 默认 | 说明 |
|---|---|---|
| `--width N` / `--height N` | 0（原生） | 声明用；framebuffer 后端当前直出 IOSurface 原生分辨率（缩放钩子保留未启用），0 表示设备原生 |
| `--fps N` | 60 | 目标帧率 |
| `--port N` | 5902 | TCP 监听端口 |
| `--bitrate N` | 12000000 | 目标码率 bps |
| `--keyframe-interval SEC` | 1.0 | IDR 关键帧间隔（秒） |
| `--capture framebuffer\|replaykit` | framebuffer | 采集后端 |
| `--verbose` | 关 | 打开调试日志 |

电脑端连接：`nc <手机IP> 5902` 或按 [PROTOCOL.md](PROTOCOL.md) 自写客户端。

---

## 6. 权限注意事项

- rootless 下私有框架（`IOMobileFramebuffer`）通常要求进程带 `platform-application` entitlement，并用 `ldid`（非 Apple 官方签名）签。entitlements.plist 已给出常用组合。
- daemon 以 root 运行（launchd `User: root`），才能读取 framebuffer surface。
- 若 `launchctl` 报权限错，先 `launchctl bootout` 再 `bootstrap`，或 `killall -9 trolldaemon` 后重启。
- 手机与电脑须在同一局域网；防火墙放行 5902。

---

## 7. 已知限制（务必在真机验证）

1. **ReplayKit 后端**：在无 UI 的 daemon 里大概率无法后台采集、锁屏会被暂停、需要用户 consent；主推 framebuffer 后端。
2. **锁屏 / 密码键盘 / Face ID**：IOSurface 通常拿不到安全界面的像素（可能黑屏或停留在锁屏前的画面），这是系统边界。
3. **iOS 17 私有框架变化**：`IOMobileFramebufferGetLayerDefaultSurface` 在部分 iOS 17 版本上行为可能变化，需在真机确认 surface 有效、格式可被 VideoToolbox 接受（BGRA/NV12）。
4. **横竖屏切换**：分辨率变化时 SPS/PPS 会更新，客户端需处理 SPS/PPS 变化（PROTOCOL.md §3 已说明）。Service 端若切换失败可强制固定分辨率启动。
5. **编码延迟**：VideoToolbox 已设 `AllowFrameReordering=false` + `RealTime` + 无 B 帧，实际延迟与设备负载相关。
6. **同时投屏**：TrollVNC 与本项目可并行（不同端口）；但两者若都读 framebuffer 可能有资源竞争，需真机确认。
7. **编码色彩**：部分设备 IOSurface 是 `kCVPixelFormatType_32BGRA`，VideoToolbox 需确认可用；若失败，build.sh 里可切到 `420v` 并加转换（源码已留转换钩子）。

### 真机验证清单

- [ ] `dlopen` 私有框架成功、`IOSurfaceRef` 非空、宽高正确
- [ ] `CVPixelBufferCreateWithIOSurface` 成功且 VideoToolbox 编码无错误
- [ ] 电脑端按 PROTOCOL.md 能从第一个 IDR 正常解码
- [ ] 60fps 下 CPU/温度可接受
- [ ] 锁屏、横竖屏、切换 App 的行为符合预期
- [ ] launchd 开机自启与崩溃重启

### 装机前代码审查 · 真机确认项（静态审查无法定论，必须上机实测）

> 以下项目已做静态审查；能确定性修复的已在源码中改掉，剩余项依赖 iOS 17.3.1
> 真机运行时行为，装机后请按序确认。日志位置 `/var/jb/var/log/trolldaemon.log`。

1. **`IOMobileFramebufferGetLayerDefaultSurface` 符号名与参数签名**
   `src/TLIOMobileFramebuffer.m` 中函数指针签名为
   `IOReturn (*)(IOMobileFramebufferRef, int surfaceIndex, IOSurfaceRef *)`（surfaceIndex 传 0）。
   这是公开研究的通行签名，但 iOS 17 私有符号可能改名/改参。以 `TLIOFB_LastError()` 与
   日志中 `dlsym ... 未找到` / `GetLayerDefaultSurface 失败 (ret=...)` 判断。
   若 dlsym 失败：用 `nm -gU` / `DYLD_INSERT_LIBRARIES` 在真机上导出该框架实际符号表再修正。

2. **`dlopen` 路径优先级（已改）**
   代码现按 `IOMobileFramebuffer` → `IOMobileFramebuffer.framework/IOMobileFramebuffer`
   → `/System/Library/PrivateFrameworks/...` → `/var/jb/System/Library/PrivateFrameworks/...`
   顺序尝试。iOS 15+ 私有框架在 dyld shared cache，纯框架名通常最可靠。
   真机确认第一条即成功；若只有绝对路径成功，记录实际生效项。

3. **IOSurface pixelFormat 是否被 VideoToolbox 接受**
   `CVPixelBufferCreateWithIOSurface` 成功 ≠ 能编码。IOMobileFramebuffer 的 surface 常见为
   `kCVPixelFormatType_32BGRA`（'BGRA'），VideoToolbox 通常接受；但部分设备/版本返回私有
   fourcc，编码会返回 `kVTVideoEncoderNotAvailable` / -12911 等。
   日志 `"采集: framebuffer surface ... pixelFormat=0x..."` 会打印实际格式。
   若编码失败且格式非 BGRA/I420/NV12：需加 pixel format 转换（零拷贝不可行，改用
   `CVPixelBufferCreate` + `vImage`/`Accelerate` 拷贝），当前版本未实现，属已知边界。

4. **`SO_SNDTIMEO` 与慢客户端（已缓解）**
   `src/TLTCPServer.m` 已加 2 秒发送超时并统一用 `NSLock` 串行化 fd 访问，避免慢客户端
   无限阻塞编码回调线程。真机用 `nc <ip> 5902 > /dev/null` 不读数据模拟慢客户端，
   观察编码日志是否持续打印 `编码 N 帧`（应持续，不应卡住）。

5. **DataRateLimits 单位（已修）**
   已把 `cfg.bitrate`（bit/s）换算为 bytes/s 再传给 `kVTCompressionPropertyKey_DataRateLimits`。
   真机观察码率是否接近配置的 12 Mbps（可用 `nc ... | wc -c` 对 10 秒采样粗测）。

6. **entitlements 是否足够**
   `entitlements.plist` 给了 `platform-application` + `com.apple.private.security.no-sandbox`
   + ScreenCapture TCC。若真机报 `dlopen ... not allowed` 或 `VTCompressionSessionCreate` 权限错，
   需补 `com.apple.private.IOMobileFramebuffer.*` / `com.apple.private.videotoolbox.*` 等私有 entitlement
   （具体键名需从真机崩溃日志 / `log stream` 的错误码推断）。

7. **SIGTERM / SIGINT**
   `main.m` 用 GCD signal source 同时监听 SIGTERM 与 SIGINT，均能优雅退出并释放 5902。
   真机执行 `launchctl kickstart -k system/com.trolllink.videodaemon`
   确认能干净退出并重启（日志出现 `收到 SIGTERM，退出`）。

8. **shutdown 时序（残余低概率风险）**
   `main.m shutdown` 先停采集再停编码；若 captureQueue 上有 in-flight 帧恰好在 encoder stop 之后
   调用 `encodePixelBuffer`，会读到已 `running=NO` 的 encoder 并安全返回（有 running 检查）。
   真机反复 kickstart 20 次，确认无偶发崩溃。

---

## 7.5 状态文件（供 iOS 面板 App 读取）

daemon 运行时会把当前阶段写到一个 JSON 状态文件：

```
/var/jb/var/log/trolldaemon.status
```

内容示例（原子写入，面板可随时读取）：

```json
{"stage":"listening","detail":"等待客户端 TCP 5902","width":1292,"height":2800,
 "fps":60,"frames":0,"clients":0,"port":5902,"pid":1234,"ts":1700000000}
```

`stage` 取值与含义（面板据此显示 daemon 卡在哪一步）：
- `starting`：初始化中
- `error`：启动失败，`detail` 是具体原因（采集失败 / VideoToolbox 编码失败 / TCP 端口占用）——**5902 连不上时先看这里**
- `capturing`：IOMobileFramebuffer 采集已启动，拿到 `width×height`
- `listening`：TCP 端口已监听，等待客户端
- `streaming`：正在推流，`frames` 每 60 帧更新一次，可据此算实时 fps

iOS 控制面板 App（`ios-panel/`）读这个文件 + 读 `trolldaemon.log` + 探测 5902 端口，就能显示完整状态并一键启停。

---

## 8. 与现有 TrollLink 的关系

- 视频：本 daemon → TCP 5902 → 电脑端新的 H.264 解码显示模块。
- 触控：继续走 TrollVNC → TCP 5901 → 现有 noVNC 控制通道。
- 两条通道独立，电脑端 UI 可把视频窗口和控制叠加在一起（后续集成）。
