#!/usr/bin/env python3
"""生成 TrollLink Panel 的 AppIcon.png（1024x1024），仅构建期资源，不参与 App 编译。"""
from PIL import Image, ImageDraw

SIZE = 1024
img = Image.new("RGBA", (SIZE, SIZE), (18, 24, 40, 255))
d = ImageDraw.Draw(img)

# 圆角矩形面板背景
d.rounded_rectangle([80, 80, 944, 944], radius=180, fill=(30, 42, 70, 255))

# 中央"播放"三角（视频投屏语义）
d.polygon([(430, 360), (700, 512), (430, 664)], fill=(52, 199, 123, 255))

# 底部状态条（三条，象征状态/控制/日志）
for i, y in enumerate((770, 812, 854)):
    color = [(52, 199, 123, 255), (0, 170, 255, 255), (255, 190, 60, 255)][i]
    d.rounded_rectangle([(250, y), (774, y + 18)], radius=9, fill=color)

img.save("Resources/AppIcon.png")
print("wrote Resources/AppIcon.png", img.size)
