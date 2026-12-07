# MacFileWindows

面向 macOS 的原生文件管理器，结合 **Windows 资源管理器交互逻辑** 与 **macOS 原生清爽视觉**（Swift + AppKit，macOS 14+）。

## 核心特性

- **常驻可编辑地址栏**：面包屑导航与路径编辑双态切换（`⌘L` 全选输入），支持 `~`、`..`、引号与 shell 转义路径；输入文件自动跳转父目录并高亮定位。
- **Windows 风格文件操作**：文件夹始终置顶、`Enter` 打开、`F2` / `⌥Enter` 避扩展名行内重命名、`⌘X` 半透明剪切与 `⌘V` 移动、`Backspace` 返回上级、`⌘⌫` / `⌦` 移至废纸篓、`⌘Z` 撤销、右键新建 `.txt` / `.md` 与一键打开终端。
- **自定义快速访问 & 目录树**：支持固定/取消固定、拖拽排序与 JSON 持久化；下方为懒加载完整目录树（含 `/Volumes`）。
- **右侧实时预览框 & 双栏 & 多标签**：嵌入原生 `QLPreviewView` 单击即时预览（`⌥P` 开关，`Space` Quick Look 弹窗）；支持多标签页与左右双栏分屏跨栏拖拽/粘贴。
- **双模式搜索与实时刷新**：当前目录实时过滤 / Spotlight（`NSMetadataQuery`）全盘搜索；基于 `FSEvents` 的目录变更实时刷新与大文件传输进度取消。

## 构建与运行

需要 Xcode 16+ 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）：

```bash
# 生成 Xcode 工程
xcodegen generate

# 运行单元测试
xcodebuild -project MacFileWindows.xcodeproj -scheme MacFileWindows -destination "platform=macOS" test

# 编译 Release 并制作 DMG 安装包（输出至 dist/MacFileWindows.dmg）
./scripts/build-dmg.sh
```

## 文档

- 需求与架构规格：[docs/PRD.md](docs/PRD.md)
- 主窗口交互原型：[docs/design/main-window/README.md](docs/design/main-window/README.md)
