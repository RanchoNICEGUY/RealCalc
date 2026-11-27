#include "firebird_bridge.h"

#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>
#include <zlib.h>

#include "debug.h"
#include "emu.h"
#include "gif.h"
#include "keypad.h"
#include "lcd.h"
#include "mem.h"
#include "misc.h"
#include "usblink_queue.h"

namespace {

std::mutex g_lifecycle_mutex;
std::mutex g_state_mutex;
std::condition_variable g_state_cv;

std::mutex g_mem_mutex; // Guards lcd_cx_draw_frame vs emu_start/emu_cleanup

std::mutex g_suspend_mutex;
std::condition_variable g_suspend_cv;
bool g_pending_snapshot = false;
bool g_snapshot_done = false;
bool g_snapshot_ok = false;
std::string g_pending_snapshot_path;

std::thread g_emu_thread;
std::atomic<bool> g_thread_running{false};
std::atomic<bool> g_emu_initialized{false};
std::atomic<bool> g_desired_turbo{false};
bool g_start_done = false;
bool g_start_ok = false;

bool prepare_patched_snapshot_if_needed(const char *boot1_path,
                                        const char *flash_path,
                                        const char *snapshot_path,
                                        std::string &out_effective_path,
                                        std::string &out_temp_path) {
    out_effective_path = snapshot_path;
    out_temp_path.clear();

    if ((!boot1_path || !boot1_path[0]) && (!flash_path || !flash_path[0])) {
        return true;
    }

    gzFile in = gzopen(snapshot_path, "rb");
    if (!in) {
        return false;
    }

    decltype(emu_snapshot::header) hdr{};
    int n = gzread(in, &hdr, sizeof(hdr));
    if (n != static_cast<int>(sizeof(hdr)) || hdr.sig != SNAPSHOT_SIG || hdr.version != SNAPSHOT_VER) {
        gzclose(in);
        return true; // Let emu_start report validation error
    }

    bool need_patch = false;
    if (boot1_path && boot1_path[0]) {
        if (std::strcmp(hdr.path_boot1, boot1_path) != 0 && access(hdr.path_boot1, R_OK) != 0) {
            need_patch = true;
        }
    }
    if (flash_path && flash_path[0]) {
        if (std::strcmp(hdr.path_flash, flash_path) != 0 && access(hdr.path_flash, R_OK) != 0) {
            need_patch = true;
        }
    }

    if (!need_patch) {
        gzclose(in);
        return true;
    }

    std::string tmp_path = "/tmp/realcalc_fb_snap_" + std::to_string(static_cast<long>(getpid())) + ".sav";
    gzFile out = gzopen(tmp_path.c_str(), "wb1");
    if (!out) {
        gzclose(in);
        return true;
    }

    if (boot1_path && boot1_path[0]) {
        std::memset(hdr.path_boot1, 0, sizeof(hdr.path_boot1));
        std::strncpy(hdr.path_boot1, boot1_path, sizeof(hdr.path_boot1) - 1);
    }
    if (flash_path && flash_path[0]) {
        std::memset(hdr.path_flash, 0, sizeof(hdr.path_flash));
        std::strncpy(hdr.path_flash, flash_path, sizeof(hdr.path_flash) - 1);
    }

    bool ok = (gzwrite(out, &hdr, sizeof(hdr)) == static_cast<int>(sizeof(hdr)));
    std::vector<uint8_t> buf(64 * 1024);
    while (ok) {
        int r = gzread(in, buf.data(), static_cast<unsigned int>(buf.size()));
        if (r < 0) {
            ok = false;
            break;
        }
        if (r == 0) {
            break;
        }
        if (gzwrite(out, buf.data(), static_cast<unsigned int>(r)) != r) {
            ok = false;
            break;
        }
    }

    gzclose(in);
    if (gzclose(out) != Z_OK || !ok) {
        unlink(tmp_path.c_str());
        return true;
    }

    out_temp_path = tmp_path;
    out_effective_path = tmp_path;
    return true;
}

bool request_snapshot_on_emu_thread(const char *sav_path) {
    if (!sav_path || !sav_path[0]) {
        return false;
    }
    if (!g_thread_running.load() || !g_emu_initialized.load() || exiting) {
        return false;
    }

    {
        std::lock_guard<std::mutex> lock(g_suspend_mutex);
        g_pending_snapshot_path = sav_path;
        g_pending_snapshot = true;
        g_snapshot_done = false;
        g_snapshot_ok = false;
    }

    std::unique_lock<std::mutex> lock(g_suspend_mutex);
    bool finished = g_suspend_cv.wait_for(lock, std::chrono::seconds(15), [] {
        return g_snapshot_done || !g_thread_running.load();
    });
    if (!finished || !g_snapshot_done) {
        g_pending_snapshot = false;
        return false;
    }
    return g_snapshot_ok;
}

void fb_stop_locked(const char *save_snapshot_path_or_null) {
    if (g_thread_running.load() && save_snapshot_path_or_null && save_snapshot_path_or_null[0]) {
        request_snapshot_on_emu_thread(save_snapshot_path_or_null);
    }

    exiting = true;
    cycle_count_delta = 0;

    {
        std::lock_guard<std::mutex> lock(g_suspend_mutex);
        g_pending_snapshot = false;
    }
    g_suspend_cv.notify_all();

    if (g_emu_thread.joinable()) {
        g_emu_thread.join();
    }

    {
        std::lock_guard<std::mutex> mem_lock(g_mem_mutex);
        g_emu_initialized.store(false);
        emu_cleanup();
    }

    g_thread_running.store(false);
    exiting = false;
    cpu_events = 0;
    cycle_count_delta = 0;
}

} // namespace

/* Firebird core callbacks (Qt-free) */

extern "C" void gif_new_frame() {}

void gui_do_stuff(bool /*wait*/) {
    std::lock_guard<std::mutex> lock(g_suspend_mutex);
    if (g_pending_snapshot) {
        g_snapshot_ok = emu_suspend(g_pending_snapshot_path.c_str());
        g_pending_snapshot = false;
        g_snapshot_done = true;
        g_suspend_cv.notify_all();
    }
}

int gui_getchar() {
    return -1;
}

void gui_putchar(char /*c*/) {}

void gui_debug_vprintf(const char *fmt, va_list ap) {
    std::vfprintf(stderr, fmt, ap);
}

void gui_debug_printf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    gui_debug_vprintf(fmt, ap);
    va_end(ap);
}

void gui_status_printf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    gui_debug_vprintf(fmt, ap);
    std::fputc('\n', stderr);
    va_end(ap);
}

void gui_perror(const char *msg) {
    std::perror(msg);
}

void gui_set_busy(bool /*busy*/) {}
void gui_show_speed(double /*speed*/) {}
void gui_usblink_changed(bool /*state*/) {}
void gui_debugger_entered_or_left(bool /*entered*/) {}

void gui_debugger_request_input(debug_input_cb callback) {
    if (callback) {
        callback("c\n");
    }
}

void throttle_timer_on() {
    turbo_mode = g_desired_turbo.load();
}

void throttle_timer_off() {
    turbo_mode = true;
}

void throttle_timer_wait(unsigned int usec) {
    if (usec > 1 && !exiting && !turbo_mode) {
        std::this_thread::sleep_for(std::chrono::microseconds(usec));
    }
}

/* Contract B implementation */

extern "C" {

bool fb_start(const char *boot1_path, const char *flash_path, const char *snapshot_path_or_null, bool turbo) {
    std::lock_guard<std::mutex> lifecycle_lock(g_lifecycle_mutex);

    if (g_thread_running.load() || g_emu_thread.joinable()) {
        fb_stop_locked(nullptr);
    }

    const bool has_snapshot = (snapshot_path_or_null != nullptr && snapshot_path_or_null[0] != '\0');
    std::string effective_snapshot;
    std::string temp_snapshot;

    if (has_snapshot) {
        if (!prepare_patched_snapshot_if_needed(boot1_path, flash_path, snapshot_path_or_null,
                                                effective_snapshot, temp_snapshot)) {
            return false;
        }
    } else {
        if (!boot1_path || !boot1_path[0] || !flash_path || !flash_path[0]) {
            return false;
        }
    }

    exiting = false;
    debug_on_start = false;
    debug_on_warn = false;
    print_on_warn = false;
    boot_order = ORDER_DEFAULT;
    do_translate = true;
    cpu_events = 0;
    cycle_count_delta = 0;

    g_desired_turbo.store(turbo);
    turbo_mode = turbo;
    path_boot1 = boot1_path ? boot1_path : "";
    path_flash = flash_path ? flash_path : "";

    {
        std::lock_guard<std::mutex> lock(g_state_mutex);
        g_start_done = false;
        g_start_ok = false;
    }
    {
        std::lock_guard<std::mutex> lock(g_suspend_mutex);
        g_pending_snapshot = false;
        g_snapshot_done = false;
        g_snapshot_ok = false;
    }

    g_thread_running.store(true);
    g_emu_thread = std::thread([has_snapshot, effective_snapshot, temp_snapshot]() {
        bool ok = false;
        {
            std::lock_guard<std::mutex> mem_lock(g_mem_mutex);
            ok = emu_start(0, 0, has_snapshot ? effective_snapshot.c_str() : nullptr);
            if (!temp_snapshot.empty()) {
                unlink(temp_snapshot.c_str());
            }
            if (ok) {
                turbo_mode = g_desired_turbo.load();
            }
            g_emu_initialized.store(ok);
        }

        {
            std::lock_guard<std::mutex> state_lock(g_state_mutex);
            g_start_ok = ok;
            g_start_done = true;
        }
        g_state_cv.notify_all();

        if (ok) {
            emu_loop(!has_snapshot);
        }

        g_thread_running.store(false);
        g_suspend_cv.notify_all();
    });

    {
        std::unique_lock<std::mutex> state_lock(g_state_mutex);
        g_state_cv.wait(state_lock, [] { return g_start_done; });
    }

    if (!g_start_ok) {
        if (g_emu_thread.joinable()) {
            g_emu_thread.join();
        }
        {
            std::lock_guard<std::mutex> mem_lock(g_mem_mutex);
            g_emu_initialized.store(false);
            emu_cleanup();
        }
        g_thread_running.store(false);
        exiting = false;
        return false;
    }

    return true;
}

void fb_set_turbo(bool enabled) {
    g_desired_turbo.store(enabled);
    turbo_mode = enabled;
}

void fb_stop(const char *save_snapshot_path_or_null) {
    std::lock_guard<std::mutex> lifecycle_lock(g_lifecycle_mutex);
    fb_stop_locked(save_snapshot_path_or_null);
}

void fb_reset(void) {
    if (!g_emu_initialized.load()) {
        return;
    }
    usblink_queue_reset();
    cpu_events |= EVENT_RESET;
    cycle_count_delta = 0;
}

bool fb_get_lcd_rgba(uint8_t *out_rgba_320x240) {
    if (!out_rgba_320x240) {
        return false;
    }

    std::lock_guard<std::mutex> mem_lock(g_mem_mutex);
    if (!g_emu_initialized.load() || !mem_and_flags) {
        return false;
    }

    if (hdq1w.lcd_contrast == 0) {
        const uint8_t fill = emulate_cx ? 0 : 255;
        for (int i = 0; i < 320 * 240; ++i) {
            uint8_t *dst = out_rgba_320x240 + (i * 4);
            dst[0] = fill;
            dst[1] = fill;
            dst[2] = fill;
            dst[3] = 255;
        }
        return true;
    }

    std::array<uint16_t, 320 * 240> framebuffer{};
    lcd_cx_draw_frame(framebuffer.data());

    if (emulate_cx) {
        for (int i = 0; i < 320 * 240; ++i) {
            const uint16_t px = framebuffer[static_cast<size_t>(i)];
            const uint8_t r5 = static_cast<uint8_t>((px >> 11) & 0x1F);
            const uint8_t g6 = static_cast<uint8_t>((px >> 5) & 0x3F);
            const uint8_t b5 = static_cast<uint8_t>(px & 0x1F);
            uint8_t *dst = out_rgba_320x240 + (i * 4);
            dst[0] = static_cast<uint8_t>((r5 << 3) | (r5 >> 2));
            dst[1] = static_cast<uint8_t>((g6 << 2) | (g6 >> 4));
            dst[2] = static_cast<uint8_t>((b5 << 3) | (b5 >> 2));
            dst[3] = 255;
        }
    } else {
        for (int i = 0; i < 320 * 240; ++i) {
            const uint8_t pix = static_cast<uint8_t>(~framebuffer[static_cast<size_t>(i)] & 0xF);
            const uint8_t v = static_cast<uint8_t>((pix << 4) | pix);
            uint8_t *dst = out_rgba_320x240 + (i * 4);
            dst[0] = v;
            dst[1] = v;
            dst[2] = v;
            dst[3] = 255;
        }
    }

    return true;
}

void fb_key_set(int row, int col, bool pressed) {
    if (!g_emu_initialized.load()) {
        return;
    }
    if (row < 0 || row >= KEYPAD_ROWS || col < 0 || col >= KEYPAD_COLS) {
        return;
    }
    keypad_set_key(row, col, pressed);
}

void fb_touchpad_set(float x, float y, bool contact, bool down) {
    if (!g_emu_initialized.load()) {
        return;
    }
    touchpad_set_state(x, y, contact, down);
}

bool fb_save_snapshot_sync(const char *sav_path) {
    std::lock_guard<std::mutex> lifecycle_lock(g_lifecycle_mutex);
    return request_snapshot_on_emu_thread(sav_path);
}

} // extern "C"
