# FrameNote

FrameNote 是一款 macOS 照片编辑工具，目标是让你在 Mac 上快速把日常照片做成适合分享或冲印的成品，同时保留原片。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/editor-dark.png">
  <img alt="FrameNote 照片编辑界面，左侧为拍立得相框和文字效果，右侧为滤镜与调色面板" src="docs/screenshots/editor-light.png">
</picture>

## 主要功能

- **修图**　裁剪、调色和局部修饰。
- **拼图**　将 2–9 张照片拼成一张，拖动调整布局。
- **加框与导出**　添加相框、文字或水印，单张或批量导出 PNG、JPEG。

## 快速运行

需要 macOS 14 或更高版本和 Swift 工具链。在项目根目录运行 `swift run FrameNote`，或用 Xcode 打开 `Package.swift`。

## 隐私

照片编辑在本机完成。打开带 GPS 的主照片时，即使未显示水印，默认也会将拍摄坐标发给 Apple 地图查询地名。可在打开照片前取消勾选「文字 → 自动查询照片地点」。

[使用指南](Guide.md)
