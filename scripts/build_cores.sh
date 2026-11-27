#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
WABBIT_DIR="$ROOT/third_party/wabbitemu-android"
WABBIT_JNI="$WABBIT_DIR/app/src/main/jni"
FIREBIRD_DIR="$ROOT/third_party/firebird"
FIREBIRD_CORE="$FIREBIRD_DIR/core"

echo "[1/3] Ensuring upstream emulator cores are present..."
if [ ! -d "$WABBIT_JNI" ]; then
  mkdir -p "$ROOT/third_party"
  git clone --depth 1 https://github.com/Sternbach-Software/Wabbitemu-Android.git "$WABBIT_DIR"
fi
if [ ! -d "$FIREBIRD_CORE" ]; then
  mkdir -p "$ROOT/third_party"
  git clone --depth 1 --recurse-submodules https://github.com/nspire-emus/firebird.git "$FIREBIRD_DIR"
fi

echo "[2/3] Building build/libwabbitemu.a..."
OBJ_W="$BUILD/obj_wabbit"
mkdir -p "$OBJ_W"

WABBIT_CFLAGS=(
  -O2 -std=c11 -D_ANDROID -DHIGH_SHADE_GIF -fsigned-char -fvisibility=hidden
  -Wno-unused-command-line-argument
  -I"$ROOT/third_party/shims"
  -I"$WABBIT_JNI"
  -I"$WABBIT_JNI/core"
  -I"$WABBIT_JNI/utilities"
  -I"$WABBIT_JNI/interface"
  -I"$WABBIT_JNI/hardware"
  -I"$ROOT/src/bridge"
)
WABBIT_CXXFLAGS=(
  -O2 -std=c++14 -D_ANDROID -DHIGH_SHADE_GIF -fsigned-char -fvisibility=hidden
  -Wno-unused-command-line-argument
  -I"$ROOT/third_party/shims"
  -I"$WABBIT_JNI"
  -I"$WABBIT_JNI/core"
  -I"$WABBIT_JNI/utilities"
  -I"$WABBIT_JNI/interface"
  -I"$WABBIT_JNI/hardware"
  -I"$ROOT/src/bridge"
)

WABBIT_C_SRCS=(
  core/core.c core/indexcb.c core/alu.c core/device.c core/control.c
  interface/calc.c interface/state.c
  hardware/81hw.c hardware/83hw.c hardware/83phw.c hardware/83psehw.c hardware/86hw.c
  hardware/lcd.c hardware/link.c hardware/colorlcd.c hardware/keys.c
  utilities/var.c utilities/sendfile.c utilities/label.c utilities/linksendvar.c
  utilities/screenshothandle.c utilities/exportvar.c utilities/sound.c
  utilities/breakpoint.c utilities/zpipe.c
)
WABBIT_CPP_SRCS=(utilities/savestate.cpp utilities/gif.cpp)

WABBIT_OBJS=()
for rel in "${WABBIT_C_SRCS[@]}"; do
  obj="$OBJ_W/$(basename "${rel%.c}.o")"
  clang "${WABBIT_CFLAGS[@]}" -c "$WABBIT_JNI/$rel" -o "$obj"
  WABBIT_OBJS+=("$obj")
done
for rel in "${WABBIT_CPP_SRCS[@]}"; do
  obj="$OBJ_W/$(basename "${rel%.cpp}.o")"
  clang++ "${WABBIT_CXXFLAGS[@]}" -c "$WABBIT_JNI/$rel" -o "$obj"
  WABBIT_OBJS+=("$obj")
done

clang "${WABBIT_CFLAGS[@]}" -c "$ROOT/src/bridge/wabbit_bridge.c" -o "$OBJ_W/wabbit_bridge.o"
WABBIT_OBJS+=("$OBJ_W/wabbit_bridge.o")

cat > "$OBJ_W/wb_exports.txt" << 'EOF'
_wb_init
_wb_load_file
_wb_step_ms
_wb_get_model
_wb_get_lcd_rgba
_wb_key_press
_wb_key_release
_wb_release_all_keys
_wb_reset
_wb_save_state
_wb_shutdown
EOF

ld -r -exported_symbols_list "$OBJ_W/wb_exports.txt" "${WABBIT_OBJS[@]}" -o "$OBJ_W/wabbit_merged.o"
rm -f "$BUILD/libwabbitemu.a"
ar rcs "$BUILD/libwabbitemu.a" "$OBJ_W/wabbit_merged.o"

echo "[3/3] Building build/libfirebirdcore.a..."
OBJ_F="$BUILD/obj_firebird"
mkdir -p "$OBJ_F"

FB_CFLAGS=(-std=gnu11 -O3 -DNDEBUG -Wall -Wextra -DSUPPORT_LINUX -I"$FIREBIRD_CORE")
FB_CXXFLAGS=(-std=c++11 -O3 -DNDEBUG -Wall -Wextra -DSUPPORT_LINUX -I"$FIREBIRD_CORE")

FB_C_SRCS=(
  os/os-linux.c asmcode.c armsnippets_loader.c casplus.c des.c disasm.c
  gdbstub.c interrupt.c lcd.c link.c mem.c misc.c mmu.c schedule.c
  serial.c sha256.c usb.c usblink.c
)
FB_CPP_SRCS=(
  translate_aarch64.cpp fieldparser.cpp arm_interpreter.cpp coproc.cpp cpu.cpp
  thumb_interpreter.cpp usblink_queue.cpp usb_cx2.cpp usblink_cx2.cpp
  debug.cpp flash.cpp emu.cpp cx2.cpp keypad.cpp
)

FB_OBJS=()
for rel in "${FB_C_SRCS[@]}"; do
  obj="$OBJ_F/$(basename "${rel%.c}.o")"
  clang "${FB_CFLAGS[@]}" -c "$FIREBIRD_CORE/$rel" -o "$obj"
  FB_OBJS+=("$obj")
done
for rel in "${FB_CPP_SRCS[@]}"; do
  obj="$OBJ_F/$(basename "${rel%.cpp}.o")"
  clang++ "${FB_CXXFLAGS[@]}" -c "$FIREBIRD_CORE/$rel" -o "$obj"
  FB_OBJS+=("$obj")
done

clang -c "$FIREBIRD_CORE/asmcode_aarch64.S" -o "$OBJ_F/asmcode_aarch64.o"
FB_OBJS+=("$OBJ_F/asmcode_aarch64.o")

clang++ -std=c++17 -O2 -Wall -Wextra -Werror -I"$ROOT/src/bridge" -I"$FIREBIRD_CORE" \
  -c "$ROOT/src/bridge/firebird_bridge.cpp" -o "$OBJ_F/firebird_bridge.o"
FB_OBJS+=("$OBJ_F/firebird_bridge.o")

rm -f "$BUILD/libfirebirdcore.a"
ar rcs "$BUILD/libfirebirdcore.a" "${FB_OBJS[@]}"

echo "Done building static emulator cores:"
ls -lh "$BUILD/libwabbitemu.a" "$BUILD/libfirebirdcore.a"
