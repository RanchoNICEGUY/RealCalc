#include "firebird_bridge.h"

#include <arpa/inet.h>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <thread>
#include <vector>
#include <zlib.h>

namespace fs = std::filesystem;

namespace {

void append_be32(std::vector<uint8_t> &out, uint32_t v) {
    out.push_back(static_cast<uint8_t>((v >> 24) & 0xFF));
    out.push_back(static_cast<uint8_t>((v >> 16) & 0xFF));
    out.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
    out.push_back(static_cast<uint8_t>(v & 0xFF));
}

void append_png_chunk(std::vector<uint8_t> &out, const char type[4], const uint8_t *data, uint32_t len) {
    append_be32(out, len);
    const size_t type_pos = out.size();
    out.insert(out.end(), type, type + 4);
    if (len > 0 && data) {
        out.insert(out.end(), data, data + len);
    }
    uint32_t crc = static_cast<uint32_t>(crc32(0L, Z_NULL, 0));
    crc = static_cast<uint32_t>(crc32(crc, out.data() + type_pos, 4 + len));
    append_be32(out, crc);
}

bool write_rgba_png(const char *path, const uint8_t *rgba, int width, int height) {
    std::vector<uint8_t> raw;
    raw.reserve(static_cast<size_t>(height) * (1 + width * 4));
    for (int y = 0; y < height; ++y) {
        raw.push_back(0); // filter type 0
        const uint8_t *row = rgba + static_cast<size_t>(y) * width * 4;
        raw.insert(raw.end(), row, row + width * 4);
    }

    uLongf comp_bound = compressBound(static_cast<uLong>(raw.size()));
    std::vector<uint8_t> comp(comp_bound);
    if (compress2(comp.data(), &comp_bound, raw.data(), static_cast<uLong>(raw.size()), Z_BEST_SPEED) != Z_OK) {
        return false;
    }

    std::vector<uint8_t> png;
    const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    png.insert(png.end(), sig, sig + 8);

    uint8_t ihdr[13] = {};
    ihdr[0] = static_cast<uint8_t>((width >> 24) & 0xFF);
    ihdr[1] = static_cast<uint8_t>((width >> 16) & 0xFF);
    ihdr[2] = static_cast<uint8_t>((width >> 8) & 0xFF);
    ihdr[3] = static_cast<uint8_t>(width & 0xFF);
    ihdr[4] = static_cast<uint8_t>((height >> 24) & 0xFF);
    ihdr[5] = static_cast<uint8_t>((height >> 16) & 0xFF);
    ihdr[6] = static_cast<uint8_t>((height >> 8) & 0xFF);
    ihdr[7] = static_cast<uint8_t>(height & 0xFF);
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // RGBA
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = 0;
    append_png_chunk(png, "IHDR", ihdr, 13);
    append_png_chunk(png, "IDAT", comp.data(), static_cast<uint32_t>(comp_bound));
    append_png_chunk(png, "IEND", nullptr, 0);

    std::ofstream ofs(path, std::ios::binary);
    if (!ofs) return false;
    ofs.write(reinterpret_cast<const char *>(png.data()), static_cast<std::streamsize>(png.size()));
    return ofs.good();
}

int count_diff_pixels(const std::vector<uint8_t> &a, const std::vector<uint8_t> &b) {
    int diff = 0;
    for (size_t i = 0; i < a.size(); i += 4) {
        if (a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2]) {
            ++diff;
        }
    }
    return diff;
}

bool is_uniform_color(const std::vector<uint8_t> &frame) {
    if (frame.size() < 4) return true;
    const uint8_t r = frame[0], g = frame[1], b = frame[2];
    for (size_t i = 4; i < frame.size(); i += 4) {
        if (frame[i] != r || frame[i + 1] != g || frame[i + 2] != b) {
            return false;
        }
    }
    return true;
}

uint64_t fnv1a(const std::vector<uint8_t> &data) {
    uint64_t h = 14695981039346656037ULL;
    for (uint8_t c : data) {
        h ^= c;
        h *= 1099511628211ULL;
    }
    return h;
}

bool files_identical(const char *p1, const char *p2) {
    std::ifstream f1(p1, std::ios::binary);
    std::ifstream f2(p2, std::ios::binary);
    if (!f1 || !f2) return false;
    std::vector<char> b1(1 << 20), b2(1 << 20);
    while (f1 && f2) {
        f1.read(b1.data(), static_cast<std::streamsize>(b1.size()));
        f2.read(b2.data(), static_cast<std::streamsize>(b2.size()));
        if (f1.gcount() != f2.gcount()) return false;
        if (std::memcmp(b1.data(), b2.data(), static_cast<size_t>(f1.gcount())) != 0) return false;
    }
    return f1.eof() && f2.eof();
}

} // namespace

int main() {
    const char *orig_boot1 = "resources/roms/Boot1cx.img";
    const char *orig_flash = "resources/roms/TI-NspireCXCAS-4.5.2.8.bin";
    const char *tmp_flash = "build/tmp_nspire_boot.bin";
    const char *sav_path = "resources/snapshots/nspire_cx_cas_initial.sav";
    const char *snap_bin_path = "resources/snapshots/nspire_cx_cas_initial.bin";
    const char *png_home = "build/test_nspire.png";
    const char *png_after_key = "/tmp/test_nspire_after_key.png";

    fs::create_directories("build");
    fs::create_directories("resources/snapshots");

    std::printf("[1/5] Copying flash ROM to %s...\n", tmp_flash);
    std::error_code ec;
    fs::copy_file(orig_flash, tmp_flash, fs::copy_options::overwrite_existing, ec);
    if (ec) {
        std::fprintf(stderr, "Failed to copy flash: %s\n", ec.message().c_str());
        return 1;
    }

    std::printf("[2/5] Starting cold boot (turbo=true)...\n");
    auto t_start = std::chrono::steady_clock::now();
    if (!fb_start(orig_boot1, tmp_flash, nullptr, true)) {
        std::fprintf(stderr, "fb_start cold boot failed!\n");
        return 2;
    }

    constexpr int kPixels = 320 * 240;
    std::vector<uint8_t> curr(kPixels * 4, 0);
    std::vector<uint8_t> prev(kPixels * 4, 0);

    int transitions = 0;
    bool saw_clock_screen = false;
    bool saw_home_transition = false;
    int stable_ticks = 0;
    bool booted = false;

    for (int tick = 0; tick < 300; ++tick) { // up to 30s (100ms ticks)
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
        if (!fb_get_lcd_rgba(curr.data())) {
            std::fprintf(stderr, "fb_get_lcd_rgba failed at tick %d\n", tick);
            fb_stop(nullptr);
            return 3;
        }

        const bool uniform = is_uniform_color(curr);
        const int diff = count_diff_pixels(curr, prev);
        if (diff > 200) {
            ++transitions;
            stable_ticks = 0;
            char dbg_path[128];
            std::snprintf(dbg_path, sizeof(dbg_path), "/tmp/fb_boot_%03d.png", tick);
            write_rgba_png(dbg_path, curr.data(), 320, 240);
            auto elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                                  std::chrono::steady_clock::now() - t_start)
                                  .count();
            std::printf("  [transition] tick=%d t=%lldms uniform=%d diff=%d transitions=%d hash=%016llx -> %s\n",
                        tick, elapsed_ms, uniform ? 1 : 0, diff, transitions,
                        static_cast<unsigned long long>(fnv1a(curr)), dbg_path);

            // Detect the big switch to the dark clock screen (diff > 40000 after initial splash)
            if (elapsed_ms > 2000 && diff > 40000 && !saw_clock_screen) {
                saw_clock_screen = true;
                std::printf("  -> Detected OS startup clock screen\n");
            } else if (saw_clock_screen && diff > 40000 && !uniform) {
                saw_home_transition = true;
                fb_set_turbo(false);
                std::printf("  -> Detected transition from clock screen! Disabled turbo to prevent APD.\n");
            }
        } else if (!uniform && saw_home_transition) {
            ++stable_ticks;
        } else if (uniform && saw_home_transition) {
            // In case APD happened right before we disabled turbo, wake with ON key
            std::printf("  -> Screen went uniform (APD?), pressing ON key (0,9)...\n");
            fb_set_turbo(false);
            fb_key_set(0, 9, true);
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
            fb_key_set(0, 9, false);
            stable_ticks = 0;
        }

        prev = curr;

        if (saw_home_transition && !uniform && stable_ticks >= 10) {
            booted = true;
            break;
        }
    }

    auto boot_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                       std::chrono::steady_clock::now() - t_start)
                       .count();
    std::printf("Cold boot loop ended after %lldms (booted=%s)\n", boot_ms, booted ? "true" : "false");

    if (!write_rgba_png(png_home, curr.data(), 320, 240)) {
        std::fprintf(stderr, "Failed to write %s\n", png_home);
        fb_stop(nullptr);
        return 4;
    }
    std::printf("Wrote %s\n", png_home);

    std::printf("[3/5] Saving snapshot to %s...\n", sav_path);
    fb_set_turbo(false);
    if (!fb_save_snapshot_sync(sav_path)) {
        std::fprintf(stderr, "fb_save_snapshot_sync failed!\n");
        fb_stop(nullptr);
        return 5;
    }
    fb_stop(nullptr);

    bool flash_modified = !files_identical(orig_flash, tmp_flash);
    std::printf("Flash .bin modified on disk during boot: %s\n", flash_modified ? "YES" : "NO");
    if (flash_modified) {
        fs::copy_file(tmp_flash, snap_bin_path, fs::copy_options::overwrite_existing, ec);
        if (ec) {
            std::fprintf(stderr, "Failed to copy %s: %s\n", snap_bin_path, ec.message().c_str());
            return 6;
        }
        std::printf("Copied modified flash to %s\n", snap_bin_path);
    }

    // Remove tmp_flash before snapshot resume test to verify fallback/portability too
    fs::remove(tmp_flash, ec);

    const char *resume_flash = flash_modified ? snap_bin_path : orig_flash;

    std::printf("[4/5] Testing instant-on resume from %s...\n", sav_path);
    auto t_resume = std::chrono::steady_clock::now();
    if (!fb_start(orig_boot1, resume_flash, sav_path, false)) {
        std::fprintf(stderr, "fb_start snapshot resume failed!\n");
        return 7;
    }
    auto resume_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                         std::chrono::steady_clock::now() - t_resume)
                         .count();
    std::printf("Snapshot resumed in %lld ms\n", resume_ms);

    std::vector<uint8_t> resumed_frame(kPixels * 4, 0);
    if (!fb_get_lcd_rgba(resumed_frame.data())) {
        std::fprintf(stderr, "fb_get_lcd_rgba after resume failed!\n");
        fb_stop(nullptr);
        return 8;
    }
    std::printf("Diff between pre-save and resumed frame: %d pixels\n",
                count_diff_pixels(curr, resumed_frame));

    // If tmp_flash was deleted and snapshot header had tmp_flash, re-save snapshot pointing to resume_flash
    // so subsequent instant-on loads have zero patching overhead!
    if (!fb_save_snapshot_sync(sav_path)) {
        std::fprintf(stderr, "Warning: failed to re-save portable snapshot header\n");
    }

    std::printf("[5/5] Sending key presses (Pad / Scratchpad row=5, col=10; Enter row=0, col=1) and verifying UI response...\n");
    // Press Scratchpad key (keymap_id 65 -> row=5, col=10)
    fb_key_set(5, 10, true);
    std::this_thread::sleep_for(std::chrono::milliseconds(150));
    fb_key_set(5, 10, false);
    std::this_thread::sleep_for(std::chrono::milliseconds(800));

    std::vector<uint8_t> after_key(kPixels * 4, 0);
    if (!fb_get_lcd_rgba(after_key.data())) {
        std::fprintf(stderr, "fb_get_lcd_rgba after key failed!\n");
        fb_stop(nullptr);
        return 9;
    }
    int key_diff = count_diff_pixels(resumed_frame, after_key);
    std::printf("Pixels changed after Scratchpad key: %d\n", key_diff);

    // If Scratchpad didn't change (e.g., if a modal dialog was open), also try Enter (row=0, col=1) or On/Home (row=0, col=9)
    if (key_diff == 0) {
        std::printf("Trying Enter (row=0, col=1)...\n");
        fb_key_set(0, 1, true);
        std::this_thread::sleep_for(std::chrono::milliseconds(150));
        fb_key_set(0, 1, false);
        std::this_thread::sleep_for(std::chrono::milliseconds(800));
        fb_get_lcd_rgba(after_key.data());
        key_diff = count_diff_pixels(resumed_frame, after_key);
        std::printf("Pixels changed after Enter key: %d\n", key_diff);
    }

    if (!write_rgba_png(png_after_key, after_key.data(), 320, 240)) {
        std::fprintf(stderr, "Failed to write %s\n", png_after_key);
        fb_stop(nullptr);
        return 10;
    }
    std::printf("Wrote %s\n", png_after_key);

    fb_stop(nullptr);

    // Verify clean re-start from saved snapshot (unpatched fast path) + touchpad + reset
    std::printf("[6/6] Verifying clean restart from %s...\n", sav_path);
    auto t_resume2 = std::chrono::steady_clock::now();
    if (!fb_start(orig_boot1, resume_flash, sav_path, false)) {
        std::fprintf(stderr, "Second fb_start failed!\n");
        return 12;
    }
    auto resume2_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                          std::chrono::steady_clock::now() - t_resume2)
                          .count();
    std::printf("Second instant-on resume took %lld ms\n", resume2_ms);

    fb_touchpad_set(0.5f, 0.5f, true, false);
    std::this_thread::sleep_for(std::chrono::milliseconds(50));
    fb_touchpad_set(0.5f, 0.5f, false, false);

    fb_reset();
    std::this_thread::sleep_for(std::chrono::milliseconds(100));
    fb_stop(nullptr);

    std::printf("ALL DONE!\n");
    return (key_diff > 0 && resume2_ms < 1000) ? 0 : 11;
}
