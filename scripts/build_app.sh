#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/RealCalc.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RES="$CONTENTS/Resources"

echo "[1/5] Verifying static libraries..."
if [ ! -f "$BUILD/libwabbitemu.a" ] || [ ! -f "$BUILD/libfirebirdcore.a" ]; then
  echo "Static cores missing; building via scripts/build_cores.sh..."
  bash "$ROOT/scripts/build_cores.sh"
fi

echo "[2/5] Compiling Swift app and linking static cores..."
mkdir -p "$MACOS" "$RES"/{roms,skins,sounds,snapshots,Assets.xcassets}

swiftc -O -swift-version 5 \
  -target arm64-apple-macosx15.0 \
  -import-objc-header "$ROOT/src/bridge/RealCalc-Bridging-Header.h" \
  -I "$ROOT/src/bridge" \
  "$ROOT/src/app/"*.swift \
  "$BUILD/libwabbitemu.a" \
  "$BUILD/libfirebirdcore.a" \
  -Xlinker -lc++ \
  -Xlinker -lz \
  -framework AppKit \
  -framework AVFoundation \
  -framework QuartzCore \
  -framework CoreGraphics \
  -o "$MACOS/RealCalc"

echo "[3/5] Writing Info.plist and copying resources..."
cat > "$CONTENTS/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>RealCalc</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.rancho.RealCalc</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>RealCalc</string>
    <key>CFBundleDisplayName</key>
    <string>RealCalc</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
PLIST

cp "$ROOT/resources/icon/out/AppIcon.icns" "$RES/AppIcon.icns"
rm -rf "$RES/Assets.xcassets/AppIcon.appiconset"
cp -R "$ROOT/resources/icon/out/AppIcon.appiconset" "$RES/Assets.xcassets/AppIcon.appiconset"

shopt -s nullglob
rom_files=("$ROOT/resources/roms/"*.rom "$ROOT/resources/roms/"*.img "$ROOT/resources/roms/"*.bin)
if [ ${#rom_files[@]} -gt 0 ]; then
  cp "${rom_files[@]}" "$RES/roms/"
else
  echo "WARNING: No ROM/firmware files found in resources/roms/. Place your own ROMs there before running RealCalc.app."
fi

snap_files=("$ROOT/resources/snapshots/"*.sav "$ROOT/resources/snapshots/"*.bin)
if [ ${#snap_files[@]} -gt 0 ]; then
  cp "${snap_files[@]}" "$RES/snapshots/"
fi
shopt -u nullglob

cp "$ROOT/resources/skins/"* "$RES/skins/"
cp "$ROOT/resources/sounds/"* "$RES/sounds/"

echo "[4/5] Codesigning RealCalc.app (ARM64 JIT entitlements)..."
codesign --force --deep --sign - --entitlements "$ROOT/entitlements.plist" "$APP"

echo "[5/5] Installing to /Applications/RealCalc.app..."
rm -rf /Applications/RealCalc.app
cp -R "$APP" /Applications/RealCalc.app
codesign --verify --deep --strict /Applications/RealCalc.app

echo "Done: /Applications/RealCalc.app"
