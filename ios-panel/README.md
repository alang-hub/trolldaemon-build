# TrollLink Panel — iOS 端 daemon 控制面板

一个装在越狱 iPhone（rootless）上的原生 UIKit App，用来在没有电脑的情况下查看和控制
`TrollLink Video Daemon`（`ios-daemon/` 产出的 `trolldaemon`）：

- 看状态：TCP 探测 5902 判断 daemon 是否在推流，显示 fps / 码率 / 端口 / 采集后端。
- 控进程：启动 / 停止 / 重启 daemon，调用 `launchctl`，**原始 stdout/stderr 全部显示在界面**。
- 看日志：读取 `/var/jb/var/log/trolldaemon.log` 最近 200 行，可刷新。
- 改配置：编辑 fps / 码率 / 端口 / 关键帧间隔 / 采集后端，一键应用到 daemon。

> 本机 Windows 不编译。本目录是完整源码 + 构建/打包脚本，在 Mac 上编译签名打包后装机。

---

## 1. 文件清单

```
ios-panel/
├── README.md                 本文件
├── Info.plist                App bundle 元数据（SceneDelegate / 图标 / 显示名）
├── entitlements.plist        ldid 假签权限（platform-application / no-sandbox）
├── control                   deb 元数据（rootless, iphoneos-arm64）
├── build-panel.sh            clang + iphoneos SDK arm64 编译
├── package-panel.sh          ldid 签名 + setuid root + 组装 .app + dpkg-deb 打包
├── postinst                  安装后 uicache 刷新图标
├── gen_icon.py               构建期生成 AppIcon.png（Python+Pillow，非 App 代码）
├── Resources/
│   └── AppIcon.png           桌面图标（1024x1024，gen_icon.py 生成）
├── include/
│   ├── TLLaunchctlRunner.h   posix_spawn 执行 launchctl
│   ├── TLDaemonProbe.h       TCP 探测端口
│   ├── TLPanelConfig.h       配置读写 + 应用
│   └── TLLogReader.h         日志读取
└── src/
    ├── main.m                UIKit 入口
    ├── AppDelegate.h/.m      应用生命周期（兼容 iOS12）
    ├── SceneDelegate.h/.m    iOS13+ 场景入口
    ├── PanelViewController.h/.m  全部 UI（纯代码，无 storyboard）
    ├── TLLaunchctlRunner.m
    ├── TLDaemonProbe.m
    ├── TLPanelConfig.m
    └── TLLogReader.m
```

---

## 2. UI 结构（纯代码，UIScrollView 纵向排布）

```
① 运行状态
   大号状态标签（绿色=端口可连接 / 红色=未监听）
   探测详情（127.0.0.1:<port> 可连接 / 连接被拒 / 超时）
   配置摘要（N fps · N Mbps · 端口 · capture · IDR 间隔）
   [刷新状态]
② 进程控制
   [启动] [停止] [重启]      -- 三个按钮，spinner 指示执行中，输出可见
③ 命令输出（含错误）
   可滚动 UITextView：显示每次 launchctl 的完整 stdout+stderr 与 exit code，
   成功/失败都有明确中文提示，绝不静默吞错。
④ daemon 配置
   fps / 码率(Mbps) / 端口 / 关键帧间隔 / 采集后端 五个输入框
   [保存并应用] [恢复默认]
⑤ daemon 日志（最近 200 行）
   [刷新日志] + 可滚动 UITextView
```

交互细节：
- 按钮执行期间禁用交互并转圈，避免重复点击。
- 所有命令结果回填到「命令输出」区；`launchctl` 的非 0 退出码、空输出、原始错误都展示。
- 启动动作先 `bootout`（清旧服务，失败视为信息）再 `bootstrap`；两步输出都显示。

---

## 3. 编译 / 打包（在 Mac 上）

前置：Xcode 命令行工具（`xcrun`/`clang`）、`ldid`、`dpkg-deb`。

```bash
cd ios-panel
# 1) 编译 arm64 可执行文件
./build-panel.sh
#   产出 build/TrollLinkPanel

# 2) ldid 假签 + setuid root + 组装 .app + 打 rootless deb
./package-panel.sh build/TrollLinkPanel
#   产出 com.trolllink.panel_1.0.0_iphoneos-arm64.deb
```

`package-panel.sh` 完成的关键动作：
1. 组 `TrollLinkPanel.app/`：可执行文件 + `Info.plist` + `AppIcon.png`。
2. `ldid -Sentitlements.plist` 假签可执行文件。
3. `chown 0:0` + `chmod 4755`（**setuid root**）。
4. 整个包 `chown -R root:wheel`，`dpkg-deb --root-owner-group --build`。
5. deb 内 App 落到 `/var/jb/Applications/TrollLinkPanel.app`，`postinst` 跑 `uicache -p` 刷图标。

> 若 AppIcon 需更换，改 `gen_icon.py` 后重跑 `python3 gen_icon.py` 覆盖 `Resources/AppIcon.png`。

---

## 4. 安装 / 用法

```bash
scp com.trolllink.panel_1.0.0_iphoneos-arm64.deb root@<手机IP>:~/
ssh root@<手机IP> 'dpkg -i ~/com.trolllink.panel_1.0.0_iphoneos-arm64.deb'
# postinst 自动 uicache；若桌面没图标：uicache -r
```

打开桌面的 **TrollLink Panel**：
- 先点「刷新状态」看 5902 是否监听；红色说明 daemon 没起来。
- 点「启动」后看「命令输出」区 raw 错误（权限/路径问题一眼可见）。
- 需要排查时点「刷新日志」看 daemon 实际报错。

---

## 5. 权限模型（为什么能启停 daemon）

App 的可执行文件是 **setuid root**（`chown root:wheel` + `chmod 4755`）：
普通用户点击图标启动时，内核以文件 owner（root）身份运行它，于是它 `posix_spawn`
出来的 `launchctl` 也继承 root 权限，能 `bootstrap/bootout/kickstart system/...` domain。

`entitlements.plist` 提供：
- `platform-application`：访问私有框架/系统服务的越狱标准权限。
- `com.apple.private.security.no-sandbox`：绕过沙盒（setuid + sandbox 会互斥）。

用 `ldid -Sentitlements.plist` 假签（越狱不认 Apple 签名）。真机上若 `launchctl` 仍报权限错，
见 §7 真机验证项。

---

## 6. 配置方案（面板改配置如何传给 daemon）

daemon 已定稿、不接受运行时 IPC，本面板采用**「改 launchd plist 的 ProgramArguments + kickstart」**方案，
完全不修改 daemon 源码，自洽闭环：

1. 用户在配置区编辑 fps / 码率(Mbps) / 端口 / 关键帧间隔 / 采集后端，点「保存并应用」。
2. 面板把配置写入自己的偏好文件 `/var/jb/var/preferences/com.trolllink.panel.plist`
   （供面板下次启动回填输入框，以及外部脚本读取）。
3. 面板读取现有 `/var/jb/Library/LaunchDaemons/com.trolllink.videodaemon.plist`，
   **仅替换 `ProgramArguments`**，保留其余键（Label/KeepAlive/UserName/日志路径等）：

   ```
   /var/jb/usr/bin/trolldaemon
     --port 5902
     --fps 60
     --bitrate 12000000          # 由界面的 Mbps × 1000000 换算
     --keyframe-interval 1.00
     --capture framebuffer
   ```

4. 写回 plist（保持 root:wheel 644），随后调用 `launchctl kickstart -k
   system/com.trolllink.videodaemon` 让新参数立即生效（输出同样回填「命令输出」区）。

这样 daemon 完全通过它早已支持的命令行参数接收配置，无需增加任何新协议或改动 daemon。
若 kickstart 失败，配置已落盘，下次开机/手动启动一样生效（界面会明确提示）。

---

## 7. 真机验证清单

- [ ] 装 deb 后桌面出现图标（若无：`uicache -r`）。
- [ ] App 能正常启动、不闪退（setuid 二进制 + ldid 签名正确）。
- [ ] 「刷新状态」能正确显示 daemon 运行/停止（TCP connect 5902 判定）。
- [ ] 「启动」后命令输出区显示 bootstrap 原始结果；exit=0 且状态变绿。
- [ ] 「停止」后状态变红；「重启」后状态恢复。
- [ ] 「刷新日志」能读到 `/var/jb/var/log/trolldaemon.log` 内容。
- [ ] 改配置→保存并应用→kickstart 后，`ps`/日志确认 daemon 用了新参数（如新端口）。
- [ ] `launchctl` 若报权限错：确认 setuid 位（`ls -l` 显示 `-rwsr-xr-x`）、entitlements 是否需补
      `com.apple.private.launchctl.*` 等键（从崩溃/错误日志推断）。
- [ ] rootless 下 `uicache` 路径 `/var/jb/usr/bin/uicache` 是否存在；若不同改 postinst。
- [ ] 横竖屏：当前只开 Portrait，UI 在目标设备屏幕尺寸下不截断（ScrollView 可滚动）。

### 已知边界
- 状态判断基于 TCP connect 成功，不代表视频帧真的在流动；若 daemon 卡在编码但端口仍 listen，
  状态会显示"运行中"，需结合日志区判断。
- 配置写入 launchd plist 会覆盖其中的 `ProgramArguments`；若 daemon 侧将来新增参数，需同步更新
  `TLPanelConfig.m` 的 `args` 数组。
