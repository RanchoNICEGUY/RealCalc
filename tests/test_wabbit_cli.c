#include "wabbit_bridge.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

static void write_be32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)((v >> 24) & 0xFF);
    dst[1] = (uint8_t)((v >> 16) & 0xFF);
    dst[2] = (uint8_t)((v >> 8) & 0xFF);
    dst[3] = (uint8_t)(v & 0xFF);
}

static bool write_png_chunk(FILE *f, const char type[4], const uint8_t *data, uint32_t len) {
    uint8_t header[8];
    write_be32(header, len);
    memcpy(header + 4, type, 4);
    if (fwrite(header, 1, 8, f) != 8) return false;
    if (len > 0 && fwrite(data, 1, len, f) != len) return false;

    uLong crc = crc32(0L, Z_NULL, 0);
    crc = crc32(crc, (const Bytef *)type, 4);
    if (len > 0) {
        crc = crc32(crc, (const Bytef *)data, len);
    }
    uint8_t crc_bytes[4];
    write_be32(crc_bytes, (uint32_t)crc);
    return fwrite(crc_bytes, 1, 4, f) == 4;
}

static bool save_rgba_png(const char *path, const uint8_t *rgba, int w, int h) {
    size_t raw_stride = (size_t)w * 4 + 1;
    size_t raw_size = raw_stride * (size_t)h;
    uint8_t *raw = (uint8_t *)malloc(raw_size);
    if (!raw) return false;

    for (int y = 0; y < h; y++) {
        uint8_t *row = raw + (size_t)y * raw_stride;
        row[0] = 0; /* filter type: None */
        memcpy(row + 1, rgba + (size_t)y * (size_t)w * 4, (size_t)w * 4);
    }

    uLong comp_bound = compressBound((uLong)raw_size);
    uint8_t *comp = (uint8_t *)malloc(comp_bound);
    if (!comp) {
        free(raw);
        return false;
    }

    uLong comp_size = comp_bound;
    int zerr = compress2(comp, &comp_size, raw, (uLong)raw_size, Z_DEFAULT_COMPRESSION);
    free(raw);
    if (zerr != Z_OK) {
        free(comp);
        return false;
    }

    FILE *f = fopen(path, "wb");
    if (!f) {
        free(comp);
        return false;
    }

    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    bool ok = (fwrite(sig, 1, 8, f) == 8);

    uint8_t ihdr[13];
    write_be32(ihdr + 0, (uint32_t)w);
    write_be32(ihdr + 4, (uint32_t)h);
    ihdr[8] = 8;  /* bit depth */
    ihdr[9] = 6;  /* RGBA */
    ihdr[10] = 0; /* compression */
    ihdr[11] = 0; /* filter */
    ihdr[12] = 0; /* interlace */
    ok = ok && write_png_chunk(f, "IHDR", ihdr, 13);
    ok = ok && write_png_chunk(f, "IDAT", comp, (uint32_t)comp_size);
    ok = ok && write_png_chunk(f, "IEND", NULL, 0);

    fclose(f);
    free(comp);
    return ok;
}

static void tap_key(int group, int bit) {
    wb_key_press(group, bit);
    wb_step_ms(100);
    wb_key_release(group, bit);
    wb_step_ms(180);
}

/* TI-84+ / SE / CSE key matrix (group, bit) from hardware/keys.c:
 * CLEAR = (1, 6), 5 = (3, 2), / = (1, 4), ENTER = (1, 0)
 */
static void type_55_div_5_enter(void) {
    tap_key(1, 6); /* CLEAR: dismiss RAM cleared screen if shown */
    wb_step_ms(600); /* Allow 320x240 color LCD clear/redraw on 84+CSE to complete */
    tap_key(3, 2); /* 5 */
    tap_key(3, 2); /* 5 */
    tap_key(1, 4); /* / */
    tap_key(3, 2); /* 5 */
    tap_key(1, 0); /* ENTER */
    wb_step_ms(600);
}

static bool test_rom_and_png(const char *rom_path, const char *png_path, int expected_w, int expected_h,
                              uint8_t *out_rgba, int *out_model) {
    printf("Loading %s...\n", rom_path);
    if (!wb_load_file(rom_path)) {
        fprintf(stderr, "FAILED: wb_load_file(%s)\n", rom_path);
        return false;
    }

    int model = wb_get_model();
    printf("  Loaded model = %d\n", model);
    if (out_model) *out_model = model;

    type_55_div_5_enter();

    int w = 0, h = 0;
    if (!wb_get_lcd_rgba(out_rgba, &w, &h)) {
        fprintf(stderr, "FAILED: wb_get_lcd_rgba for %s\n", rom_path);
        return false;
    }
    printf("  LCD dimensions = %dx%d (expected %dx%d)\n", w, h, expected_w, expected_h);
    if (w != expected_w || h != expected_h) {
        fprintf(stderr, "FAILED: unexpected dimensions %dx%d\n", w, h);
        return false;
    }

    /* Sanity check: image is not uniform (all one color) */
    uint8_t r0 = out_rgba[0], g0 = out_rgba[1], b0 = out_rgba[2];
    int diff_count = 0;
    for (int i = 0; i < w * h; i++) {
        if (out_rgba[i * 4 + 0] != r0 || out_rgba[i * 4 + 1] != g0 || out_rgba[i * 4 + 2] != b0) {
            diff_count++;
        }
    }
    printf("  Non-uniform pixels = %d / %d\n", diff_count, w * h);
    if (diff_count < 20) {
        fprintf(stderr, "FAILED: LCD appears blank or uniform (%d differing pixels)\n", diff_count);
        return false;
    }

    if (!save_rgba_png(png_path, out_rgba, w, h)) {
        fprintf(stderr, "FAILED: save_rgba_png(%s)\n", png_path);
        return false;
    }
    printf("  Saved %s\n", png_path);
    return true;
}

int main(void) {
    const char *env_base = getenv("REALCALC_ROOT");
    const char *base = (env_base && env_base[0]) ? env_base : ".";
    char rom_84p[512], rom_84pse[512], rom_84pcse[512];
    char png_84p[512], png_84pse[512], png_84pcse[512];

    snprintf(rom_84p, sizeof(rom_84p), "%s/resources/roms/Ti-84.rom", base);
    snprintf(rom_84pse, sizeof(rom_84pse), "%s/resources/roms/ti84se.rom", base);
    snprintf(rom_84pcse, sizeof(rom_84pcse), "%s/resources/roms/ti84pcse.rom", base);
    snprintf(png_84p, sizeof(png_84p), "%s/build/test_84p.png", base);
    snprintf(png_84pse, sizeof(png_84pse), "%s/build/test_84pse.png", base);
    snprintf(png_84pcse, sizeof(png_84pcse), "%s/build/test_84pcse.png", base);

    if (!wb_init("/tmp/realcalc_wabbit_cache")) {
        fprintf(stderr, "FAILED: wb_init\n");
        return 1;
    }

    uint8_t *rgba_mono = (uint8_t *)malloc(96 * 64 * 4);
    uint8_t *rgba_mono_after = (uint8_t *)malloc(96 * 64 * 4);
    uint8_t *rgba_color = (uint8_t *)malloc(320 * 240 * 4);
    if (!rgba_mono || !rgba_mono_after || !rgba_color) {
        fprintf(stderr, "FAILED: malloc\n");
        return 1;
    }

    int model = -1;
    if (!test_rom_and_png(rom_84p, png_84p, 96, 64, rgba_mono, &model)) return 1;

    /* Test save state -> reset -> reload state */
    const char *sav_path = "/tmp/test_84.sav";
    printf("Testing save state to %s...\n", sav_path);
    if (!wb_save_state(sav_path)) {
        fprintf(stderr, "FAILED: wb_save_state\n");
        return 1;
    }

    wb_reset();
    wb_step_ms(500);

    if (!wb_load_file(sav_path)) {
        fprintf(stderr, "FAILED: wb_load_file(%s)\n", sav_path);
        return 1;
    }
    wb_step_ms(100);

    int rw = 0, rh = 0;
    if (!wb_get_lcd_rgba(rgba_mono_after, &rw, &rh) || rw != 96 || rh != 64) {
        fprintf(stderr, "FAILED: wb_get_lcd_rgba after save/reload\n");
        return 1;
    }

    /* Compare pixels (ignoring blinking cursor pixels: allow small diff, verify majority match) */
    int exact_matches = 0;
    for (int i = 0; i < 96 * 64; i++) {
        if (memcmp(rgba_mono + i * 4, rgba_mono_after + i * 4, 4) == 0) {
            exact_matches++;
        }
    }
    printf("  Save/reload pixel match: %d / %d\n", exact_matches, 96 * 64);
    if (exact_matches < (96 * 64 * 90) / 100) {
        fprintf(stderr, "FAILED: save/reload screen diverged too much (%d matches)\n", exact_matches);
        return 1;
    }

    if (!test_rom_and_png(rom_84pse, png_84pse, 96, 64, rgba_mono, &model)) return 1;
    if (!test_rom_and_png(rom_84pcse, png_84pcse, 320, 240, rgba_color, &model)) return 1;

    wb_release_all_keys();
    wb_shutdown();
    free(rgba_mono);
    free(rgba_mono_after);
    free(rgba_color);

    printf("ALL WABBIT BRIDGE TESTS PASSED!\n");
    return 0;
}
