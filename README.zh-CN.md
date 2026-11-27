<div align="center">

<img src="docs/assets/logo.png" width="120" height="120" alt="RealCalc Logo" />

# RealCalc

**纯粹真机形态的原生 macOS 图形计算器模拟器 —— 无窗口边框、无杂项工具栏、带清脆微动按键音效。**

[![Platform](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000?logo=apple&logoColor=white)](https://github.com/RanchoNICEGUY/RealCalc/releases)
[![Language](https://img.shields.io/badge/Swift-AppKit%20%2B%20C%2FC%2B%2B-F05138?logo=swift&logoColor=white)](src/app)
[![License](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/RanchoNICEGUY/RealCalc)](https://github.com/RanchoNICEGUY/RealCalc/releases)

**[English](README.md)** | **简体中文**

<br />

<img src="docs/assets/hero-showcase.png" width="100%" alt="RealCalc 四机型真机效果展示" />

</div>

---

## 设计初衷

市面上很多桌面计算器模拟器更像“开发者调试台”：带着厚重窗口边框、关闭按钮、录屏截屏按钮，按键还没有声音。**RealCalc** 把所有多余界面全部拿掉，让桌面上只悬浮一台干干净净的实体计算器：

- **真·无边框异形窗口**：贴合真机外轮廓透明裁切 + 原生桌面阴影，没有标题栏、没有红黄绿关闭按钮；机身外区域点击直接穿透，按住机身非按键边缘即可拖动。
- **双原生核心，四款主力机型**：
  - **TI-84 Plus**、**TI-84 Plus SE**、**TI-84 Plus C SE**：基于 [Wabbitemu](https://github.com/Sternbach-Software/Wabbitemu-Android) Z80 核心。
  - **TI-Nspire CX CAS**：基于 [Firebird](https://github.com/nspire-emus/firebird) ARM 核心（开启 **ARM64 JIT** 加速 + 完整支持中央触控板滑动与点击）。
- **低延迟微动按键音**：基于 `AVAudioEngine` 6 通道缓冲池合成清脆按下/抬起按键声；鼠标点击与 Mac 物理键盘输入均会触发音效并联动高亮对应按键。
- **静默自动现场保存**：切换机型或退出时自动将内存状态后台保存至 `~/Library/Application Support/RealCalc/state/`，下次点开秒恢复，界面上不放任何“开机/读档/存档”杂项按钮。

---

## 实机截图

<table>
  <tr>
    <td width="64%" align="center">
      <img src="docs/assets/picker.png" width="100%" alt="启动选机面板" /><br />
      <sub><b>选机面板</b> — 启动即弹出或按 <code>⌘K</code> 呼出（支持点选或按键盘 <code>1</code>–<code>4</code>）</sub>
    </td>
    <td width="36%" align="center">
      <img src="docs/assets/nspire-hd.png" width="85%" alt="TI-Nspire CX CAS 高清面板" /><br />
      <sub><b>TI-Nspire CX CAS</b> — Retina 高清面板与中央触控板</sub>
    </td>
  </tr>
</table>

---

## 下载安装（需自备合法 ROM）

> **声明**：本仓库及 GitHub Releases 发行包内**不包含任何**德州仪器（Texas Instruments）ROM、Boot1 或系统固件文件，请使用你自己合法提取的实机文件。

1. 前往 [**GitHub Releases**](https://github.com/RanchoNICEGUY/RealCalc/releases) 下载 `RealCalc-v1.0.0-macOS-arm64.dmg`（或 `.zip`），将 `RealCalc.app` 拖入 `/Applications`。
2. 由于发行版使用本地签名且启用了 ARM64 JIT 权限，首次运行前请执行一次解除隔离属性：
   ```bash
   xattr -cr /Applications/RealCalc.app
   ```
3. 将自备的 ROM / 固件文件放入以下目录：
   ```text
   ~/Library/Application Support/RealCalc/roms/
   ```
   *（如果点选机型时还没放对应 ROM，软件会弹出提示框并附带一键「打开 ROM 文件夹」按钮。）*

| 机型 | 模拟核心 | 需要放入的文件名 |
| --- | --- | --- |
| **TI-84 Plus** | Wabbitemu | `Ti-84.rom` |
| **TI-84 Plus SE** | Wabbitemu | `ti84se.rom` |
| **TI-84 Plus C SE** | Wabbitemu | `ti84pcse.rom` |
| **TI-Nspire CX CAS** | Firebird (ARM64 JIT) | `Boot1cx.img` + `TI-NspireCXCAS-4.5.2.8.bin`（或任意兼容 `.bin` 固件） |

---

## 操控方式与快捷键

所有控制功能均收进**右键菜单**与快捷键，保持机身 100% 干净：

| 操作 | 快捷键 / 手势 |
| --- | --- |
| 切换计算器机型 | `⌘K`（选机面板支持按 `1`–`4` 快选，`Esc` 关闭） |
| 窗口置顶开关 | `⌘T` |
| 按键音效开关 | `⌘M` |
| 缩放尺寸（`75%` / `100%` / `125%`） | 右键机身 → `尺寸` |
| 冷重启当前计算器 | 右键机身 → `冷重启计算器` |
| 拖动机身位置 | 按住机身非按键边缘拖动 |
| 退出（自动后台保存现场） | `⌘Q` |

---

## 从源码编译

环境要求：Apple Silicon Mac (`arm64`)、macOS 15+、Xcode Command Line Tools (`clang` / `clang++` / `swiftc`)、`git`。

```bash
git clone https://github.com/RanchoNICEGUY/RealCalc.git
cd RealCalc

# 可选：若将自有 ROM 放入 resources/roms/，构建时会自动打包进 .app
make app
```

`scripts/build_cores.sh` 会自动浅克隆上游 `Wabbitemu-Android` 与 `firebird` 到 `third_party/` 并编译 `build/libwabbitemu.a`（通过 `ld -r` 隔离导出符号）与 `build/libfirebirdcore.a`（启用 ARM64 JIT），随后 `scripts/build_app.sh` 完成签名并安装到 `/Applications/RealCalc.app`。

---

## 目录结构

```text
src/
  bridge/   # wabbit_bridge.{h,c}、firebird_bridge.{h,cpp} 与 Swift 桥接头文件
  app/      # 纯 Swift/AppKit 无边框界面、AVAudioEngine 音效与键位映射
scripts/    # build_cores.sh / build_app.sh / package_release.sh / prepare_skins.py / generate_sounds.py
resources/
  skins/    # 高清面板图、TI-84 像素级按键热区图与统一 JSON 描述
  sounds/   # 合成微动按/抬 WAV 音效
  icon/     # 1024px SVG 主图与全套 AppIcon.icns / AppIcon.appiconset
tests/      # 无头 CLI 烟雾测试（test_wabbit_cli.c / test_firebird_cli.cpp）
```

## 开源致谢与协议

- Z80 / TI-84 系列模拟核心来自 [Wabbitemu](https://github.com/Sternbach-Software/Wabbitemu-Android)。
- ARM / TI-Nspire CX CAS 模拟核心来自 [Firebird Emu](https://github.com/nspire-emus/firebird)（GNU GPLv3）。
- 本项目以 [GNU General Public License v3.0](LICENSE) 开源发布。
