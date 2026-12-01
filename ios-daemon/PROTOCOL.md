# TrollLink Video Daemon — 流协议规范 v1

> 电脑端同事请只依据本文件实现解码端，不依赖服务端源码。
> 协议目标：极简、无 RTSP/无容器、连上即可喂给硬件/软件 H.264 解码器。

## 1. 传输层

- TCP，单连接，服务端主动连接后推流（实际是服务端 listen，客户端 connect）。
- 默认端口 **5902**（可被 `--port` 覆盖）。
- 建立连接后，服务端**先发一个固定 24 字节的二进制头**，随后**持续发送纯 Annex-B H.264 裸流**。
- 裸流没有长度字段、没有时间戳、没有 RTP、没有音频。每个 NAL 用 `00 00 00 01` 起始码分隔。
- 一条连接 = 一个视频流。服务端同一时刻只服务一个客户端（新连接会等待当前客户端断开）。

## 2. 二进制头（24 字节，小端序）

| 偏移 | 类型 | 字段 | 说明 |
|---|---|---|---|
| 0 | uint8[4] | magic | 固定 `'T' 'L' 'V' 'D'`（0x54 0x4C 0x56 0x44） |
| 4 | uint8 | version | 协议版本，当前 **1** |
| 5 | uint8 | codec | 1 = H.264/AVC（保留 2 = HEVC，当前不支持） |
| 6 | uint16 LE | flags | 位标志，见下 |
| 8 | uint32 LE | width | 编码宽度（像素） |
| 12 | uint32 LE | height | 编码高度（像素） |
| 16 | uint32 LE | fps | 目标帧率（如 60），仅作声明，实际帧率以到达帧为准 |
| 20 | uint32 LE | header_size | 头部长度，固定 **24**，便于将来扩展 |

flags 位定义：

| bit | 含义 |
|---|---|
| 0 | 1 = 流内含周期性 SPS/PPS（当前实现恒为 1，出现在每个 IDR 前） |
| 1 | 1 = 无 B 帧 / 无帧重排（当前实现恒为 1，解码器可关闭 DPB 重排以降低延迟） |
| 2..15 | 保留，必须为 0 |

客户端校验：magic 不匹配或 version > 1 → 直接断开。header_size 若大于 24，可读取并忽略额外字节（当前不会）。

## 3. 视频载荷（Annex-B H.264）

连接建立后服务端立即发送的第一帧保证是 **IDR 关键帧**，且该 IDR 前会先发送 SPS 与 PPS：

```
00 00 00 01 <SPS NAL>
00 00 00 01 <PPS NAL>
00 00 00 01 <IDR slice NAL>
...后续 P 帧...
00 00 00 01 <SPS NAL>     <- 下一个 IDR（约 1~2 秒一次）
00 00 00 01 <PPS NAL>
00 00 00 01 <IDR slice NAL>
...
```

要点：

- **SPS/PPS 周期性重发**：每个 IDR 前都会附带当前 SPS/PPS。客户端应缓存最近一组 SPS/PPS。这样：
  - 连接后从任意 IDR 都能开始解码（无需等待特定时机）；
  - 运行中若 SPS/PPS 变化（分辨率/码率切换），新 IDR 会带上新版，客户端用最新一组即可。
- **关键帧间隔**：默认 1~2 秒（由服务端 `--keyframe-interval` 控制，单位秒；VideoToolbox `MaxKeyFrameIntervalDuration`）。
- **无 B 帧**：服务端将 `AllowFrameReordering = false`，解码器可把 `max_num_reorder_frames` 视为 0，显著降低延迟。
- **起始码固定 4 字节 `00 00 00 01`**（不会用 3 字节）。NAL 内部已做 emulation prevention（`00 00 03`），按标准 H.264 解析即可。
- **没有 AU（access unit） delimiter**，也没有 SEI 时间戳。一帧可能由多个 NAL 组成（如多个 slice），它们连续发送、共同属于同一个"快照"；客户端按"下一个 IDR/起始码序列边界"或直接按 NAL 喂解码器均可。若客户端需要"一帧"边界，最简单可靠的做法是把 **IDR 视为帧边界**（SPS+PPS+IDR 一起构成一帧起点）。
- **无帧率时间戳**：客户端按"收到即显示"或按头部声明 fps 匀速播放。若网络抖动，建议用 jitter buffer（32~64ms）而非依赖时间戳。

## 4. 解码端最小实现清单

1. connect(port 5902)。
2. read 24 字节，解析并校验 magic/version/header_size。
3. 进入循环：按 `00 00 00 01` 切 NAL。
   - type 7 (SPS) → 更新解码器 SPS；
   - type 8 (PPS) → 更新解码器 PPS；
   - type 5 (IDR) → 用当前 SPS/PPS 重建/重置解码器并解码（这是安全的随机接入点）；
   - type 1 (non-IDR slice) → 常规解码。
4. 输出像素：解码器输出 BGRA/NV12，按 width×height 显示即可。

FFmpeg 接入示例（无需关心头，客户端自己跳过 24 字节）：

```
ffmpeg -f h264 -i tcp://<phone-ip>:5902 -fflags nobuffer -flags low_delay -f sdl -
```

> 注意：上面这条命令会把 24 字节头当成 H.264 数据，仅用于概念演示。正式客户端必须先读掉 24 字节头，再把剩余 socket 字节流通过 pipe 或自定义 AVIO 喂给 `-f h264`。例如：
> `nc <ip> 5902 | { dd bs=24 count=1 of=/dev/null 2>/dev/null; cat; } | ffplay -f h264 -fflags nobuffer -flags low_delay -`

## 5. 参数与默认值（服务端）

| 参数 | 默认 | 说明 |
|---|---|---|
| width / height | 0×0 | 0 = 使用设备原生分辨率 |
| fps | 60 | 目标帧率 |
| port | 5902 | TCP 监听端口 |
| bitrate | 12000000 | 目标码率 bps |
| keyframe-interval | 1.0 | IDR 间隔（秒） |

## 6. 版本历史

| 版本 | 变化 |
|---|---|
| 1 | 初版：24 字节头 + Annex-B H.264 裸流，周期性 SPS/PPS，无 B 帧 |
