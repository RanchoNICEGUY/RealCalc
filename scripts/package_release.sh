#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-v1.0.0}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
REL_DIR="$BUILD/release"
APP="$REL_DIR/RealCalc.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RES="$CONTENTS/Resources"
DMG_STAGE="$REL_DIR/dmg_stage"
DMG_NAME="RealCalc-${VERSION}-macOS-arm64.dmg"
ZIP_NAME="RealCalc-${VERSION}-macOS-arm64.zip"

echo "[1/6] Ensuring static emulator cores exist..."
if [ ! -f "$BUILD/libwabbitemu.a" ] || [ ! -f "$BUILD/libfirebirdcore.a" ]; then
  bash "$ROOT/scripts/build_cores.sh"
fi

echo "[2/6] Building ROM-free Release app bundle..."
rm -rf "$REL_DIR"
mkdir -p "$MACOS" "$RES"/{skins,sounds,Assets.xcassets}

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

cat > "$CONTENTS/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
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
    <string>${VERSION#v}</string>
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
cp -R "$ROOT/resources/icon/out/AppIcon.appiconset" "$RES/Assets.xcassets/AppIcon.appiconset"
cp "$ROOT/resources/skins/"* "$RES/skins/"
cp "$ROOT/resources/sounds/"* "$RES/sounds/"

echo "[3/6] Auditing Release bundle (must contain ZERO ROM/firmware/snapshot files)..."
if find "$APP" -type f | grep -iE '\.(rom|img|bin|sav)$'; then
  echo "ERROR: Forbidden ROM/firmware/snapshot file found in Release app!"
  exit 1
fi
echo "PASS: Release bundle is 100% ROM-free."

echo "[4/6] Ad-hoc codesigning Release bundle..."
codesign --force --deep --sign - --entitlements "$ROOT/entitlements.plist" "$APP"
codesign --verify --deep --strict "$APP"

echo "[5/6] Creating DMG and ZIP archives..."
mkdir -p "$DMG_STAGE"
cp -R "$APP" "$DMG_STAGE/RealCalc.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "RealCalc ${VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$REL_DIR/$DMG_NAME"
rm -rf "$DMG_STAGE"

ditto -c -k --sequesterRsrc --keepParent "$APP" "$REL_DIR/$ZIP_NAME"

echo "[6/6] Computing SHA256SUMS..."
(cd "$REL_DIR" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)
ls -lh "$REL_DIR/$DMG_NAME" "$REL_DIR/$ZIP_NAME" "$REL_DIR/SHA256SUMS.txt"
cat "$REL_DIR/SHA256SUMS.txt"
