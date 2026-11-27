<div align="center">

<img src="docs/assets/logo.png" width="120" height="120" alt="RealCalc Logo" />

# RealCalc

**A frameless, zero-clutter native macOS graphing calculator emulator with photorealistic hardware skins and tactile key sounds.**

[![Platform](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000?logo=apple&logoColor=white)](https://github.com/RanchoNICEGUY/RealCalc/releases)
[![Language](https://img.shields.io/badge/Swift-AppKit%20%2B%20C%2FC%2B%2B-F05138?logo=swift&logoColor=white)](src/app)
[![License](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/RanchoNICEGUY/RealCalc)](https://github.com/RanchoNICEGUY/RealCalc/releases)

**English** | **[简体中文](README.zh-CN.md)**

<br />

<img src="docs/assets/hero-showcase.png" width="100%" alt="RealCalc 4-Model Showcase" />

</div>

---

## Why RealCalc?

Most desktop calculator emulators feel like developer debuggers wrapped in clunky windows — titlebars, close buttons, screenshot recorders, and silent clicks. **RealCalc** strips away every distraction so only the physical calculator sits on your desktop:

- **True Frameless Silhouette**: Transparent outer contour with native macOS drop shadow — no titlebar, no traffic lights, no toolbars. Clicks outside the body pass right through; drag anywhere on the bezel to move it.
- **4 Classic TI Models, Dual Native Cores**:
  - **TI-84 Plus**, **TI-84 Plus SE**, **TI-84 Plus C SE** powered by [Wabbitemu](https://github.com/Sternbach-Software/Wabbitemu-Android) (Z80).
  - **TI-Nspire CX CAS** powered by [Firebird](https://github.com/nspire-emus/firebird) (ARM9 + **ARM64 JIT** + full Touchpad tap/drag support).
- **Tactile Mechanical Click Audio**: Low-latency polyphonic key-down / key-up sounds synthesized via `AVAudioEngine` (`6`-channel pool) with synchronized on-screen key highlights for both mouse clicks and Mac keyboard typing.
- **Instant-On Silent Snapshots**: Automatically saves and restores RAM state in the background (`~/Library/Application Support/RealCalc/state/`) when switching calculators or quitting.

---

## Screenshots

<table>
  <tr>
    <td width="64%" align="center">
      <img src="docs/assets/picker.png" width="100%" alt="Model Picker" /><br />
      <sub><b>Model Picker</b> — Frosted glass card launched at startup or via <code>⌘K</code> (press <code>1</code>–<code>4</code> or click)</sub>
    </td>
    <td width="36%" align="center">
      <img src="docs/assets/nspire-hd.png" width="85%" alt="TI-Nspire CX CAS HD" /><br />
      <sub><b>TI-Nspire CX CAS</b> — Retina faceplate &amp; live Touchpad</sub>
    </td>
  </tr>
</table>

---

## Install from Releases (Bring Your Own ROMs)

> **Legal Notice**: This repository and its GitHub Releases contain **zero** Texas Instruments ROM, Boot1, or Flash firmware files. You must dump or provide your own legal files.

1. Download `RealCalc-v1.0.0-macOS-arm64.dmg` (or `.zip`) from [**GitHub Releases**](https://github.com/RanchoNICEGUY/RealCalc/releases) and drag `RealCalc.app` into `/Applications`.
2. Since the binary is ad-hoc signed with Apple Silicon JIT entitlements, remove the macOS quarantine attribute once before first launch:
   ```bash
   xattr -cr /Applications/RealCalc.app
   ```
3. Place your legally obtained ROM / firmware files into:
   ```text
   ~/Library/Application Support/RealCalc/roms/
   ```
   *(If a ROM is missing when you pick a model, RealCalc shows a dialog with a one-click button to open that folder.)*

| Model | Engine | Required File(s) |
| --- | --- | --- |
| **TI-84 Plus** | Wabbitemu | `Ti-84.rom` |
| **TI-84 Plus SE** | Wabbitemu | `ti84se.rom` |
| **TI-84 Plus C SE** | Wabbitemu | `ti84pcse.rom` |
| **TI-Nspire CX CAS** | Firebird (ARM64 JIT) | `Boot1cx.img` + `TI-NspireCXCAS-4.5.2.8.bin` (or any compatible `.bin` flash) |

---

## Controls & Shortcuts

Right-click anywhere on the calculator body to open the minimal context menu:

| Action | Shortcut / Gesture |
| --- | --- |
| Switch Calculator | `⌘K` (or `1`–`4` in Picker, `Esc` to close) |
| Toggle Always on Top | `⌘T` |
| Toggle Key Click Sound | `⌘M` |
| Scale Size (`75%` / `100%` / `125%`) | Right-click → `尺寸` |
| Cold Restart | Right-click → `冷重启计算器` |
| Move Window | Drag any non-button bezel area |
| Quit (auto-saves state) | `⌘Q` |

---

## Build From Source

Requirements: Apple Silicon Mac (`arm64`), macOS 15+, Xcode Command Line Tools (`clang` / `clang++` / `swiftc`), `git`.

```bash
git clone https://github.com/RanchoNICEGUY/RealCalc.git
cd RealCalc

# Optional: place ROMs into resources/roms/ to bundle them inside the .app
make app
```

`scripts/build_cores.sh` automatically shallow-clones upstream `Wabbitemu-Android` and `firebird` into `third_party/`, compiles `build/libwabbitemu.a` (symbol-isolated via `ld -r`) and `build/libfirebirdcore.a` (ARM64 JIT enabled), and `scripts/build_app.sh` signs and installs `/Applications/RealCalc.app`.

---

## Project Structure

```text
src/
  bridge/   # wabbit_bridge.{h,c}, firebird_bridge.{h,cpp}, Swift bridging header
  app/      # Pure Swift/AppKit frameless UI, AVAudioEngine click sound, keymaps
scripts/    # build_cores.sh, build_app.sh, package_release.sh, prepare_skins.py, generate_sounds.py
resources/
  skins/    # Retina faceplates, pixel-exact TI-84 keymaps & unified JSON metadata
  sounds/   # Synthesized dome-switch key_down.wav / key_up.wav
  icon/     # 1024px SVG master + AppIcon.icns / AppIcon.appiconset
tests/      # Headless CLI verification tests (test_wabbit_cli.c / test_firebird_cli.cpp)
```

## Credits & License

- Z80 / TI-84 emulation core from [Wabbitemu](https://github.com/Sternbach-Software/Wabbitemu-Android).
- ARM / TI-Nspire CX CAS emulation core from [Firebird Emu](https://github.com/nspire-emus/firebird) (GNU GPLv3).
- Released under the [GNU General Public License v3.0](LICENSE).
