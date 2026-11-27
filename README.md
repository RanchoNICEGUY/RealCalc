# RealCalc

极简原生 macOS 真机图形计算器模拟器（无窗口边框、无红黄绿按钮、无杂项工具栏、带微动按键音效），基于双原生 C/C++ 核心驱动：
- **TI-84 Plus**（96×64 黑白）
- **TI-84 Plus Silver Edition**（96×64 黑白）
- **TI-84 Plus C Silver Edition**（320×240 彩屏）
- **TI-Nspire CX CAS**（320×240 彩屏 + 中央触控板，ARM64 JIT 加速）

> **声明 / Legal Notice**：本仓库**不包含任何**德州仪器（Texas Instruments）ROM、Boot1 或系统固件文件（`.rom` / `.img` / `.bin` / `.sav`）。请使用你自己合法提取的实机固件。

---

## 核心特性 / Features

- **纯粹真机形态**：无标题栏、无边框、透明异形外轮廓 + 原生桌面阴影；按住机身非按键区域拖动位置，外轮廓以外点击直接穿透。
- **开箱即选，极简交互**：启动展示毛玻璃四机型选机卡片（支持点击或数字键 `1`–`4`）；切换机型或退出时后台静默保存现场快照（`~/Library/Application Support/RealCalc/state/`）。
- **低延迟微动音效**：基于 `AVAudioEngine` 6 通道内存缓冲池合成清脆按下/抬起按键音，支持鼠标点击与 Mac 实体键盘联动高亮。
- **隐藏设置入口**：右键点击计算器机身调出菜单，或使用快捷键：
  - `⌘K`：切换计算器机型
  - `⌘T`：窗口置顶开关
  - `⌘M`：按键音效开关
  - `⌘Q`：退出（自动保存现场）
  - 右键菜单支持缩放尺寸 `75% / 100% / 125%` 与冷重启。

---

## 准备固件 / Supply Your Own ROMs

在构建 `.app` 前，将你的合法文件放入 [`resources/roms/`](resources/roms/.gitkeep)（已加入 `.gitignore`，不会被提交）：

| 机型 | 引擎 | 需要的文件名 |
| --- | --- | --- |
| TI-84 Plus | Wabbitemu | `Ti-84.rom` |
| TI-84 Plus SE | Wabbitemu | `ti84se.rom` |
| TI-84 Plus C SE | Wabbitemu | `ti84pcse.rom` |
| TI-Nspire CX CAS | Firebird | `Boot1cx.img` + `TI-NspireCXCAS-4.5.2.8.bin` |

---

## 从源码构建 / Build From Source

环境要求：Apple Silicon Mac (`arm64`)、macOS 15+、Xcode Command Line Tools (`clang` / `clang++` / `swiftc`)、`git`。

```bash
# 1. 拉取上游模拟核心、编译静态库并打包安装到 /Applications/RealCalc.app
make app
```

`scripts/build_cores.sh` 会自动浅克隆上游 `Wabbitemu-Android` 与 `firebird` 源码到 `third_party/` 并编译 `libwabbitemu.a`（通过 `ld -r` 符号隔离）与 `libfirebirdcore.a`（启用 ARM64 JIT）。

---

## 架构目录 / Architecture

```text
src/
  bridge/   # wabbit_bridge.{h,c}, firebird_bridge.{h,cpp}, Swift bridging header
  app/      # 纯 Swift AppKit 界面、AVAudioEngine 音效、皮肤热区与键位映射
scripts/    # build_cores.sh / build_app.sh / prepare_skins.py / generate_sounds.py
resources/
  skins/    # 高清面板图、TI-84 像素热区图与统一 JSON 描述
  sounds/   # 合成微动按/抬 WAV 音效
  icon/     # 1024px SVG 主图与全套 AppIcon.icns / appiconset
tests/      # 无头 CLI 烟雾测试（test_wabbit_cli.c / test_firebird_cli.cpp）
```

## 开源致谢与协议 / Credits & License

- Z80 / TI-84 系列模拟核心来自 [Wabbitemu](https://github.com/Sternbach-Software/Wabbitemu-Android)。
- ARM / TI-Nspire CX CAS 模拟核心来自 [Firebird Emu](https://github.com/nspire-emus/firebird)（GNU GPLv3）。
- 本项目整体以 [GNU GPLv3](LICENSE) 发布。
