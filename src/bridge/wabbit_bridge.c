#include "wabbit_bridge.h"

#include "stdafx.h"
#include "calc.h"
#include "colorlcd.h"
#include "keys.h"
#include "lcd.h"
#include "savestate.h"
#include "sendfile.h"
#include "var.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define WB_EXPORT __attribute__((visibility("default")))

/* Referenced by utilities/savestate.cpp under -D_ANDROID */
char cache_dir[MAX_PATH] = "/tmp/";

static LPCALC g_calc = NULL;
static uint8_t g_red_palette[256];
static uint8_t g_green_palette[256];
static uint8_t g_blue_palette[256];

static void on_rom_load(LPCALC calc, LPVOID lParam) {
    (void)lParam;
    if (calc != NULL) {
        calc->running = TRUE;
    }
}

static void init_grayscale_palette(void) {
    for (int i = 0; i < 256; i++) {
        g_red_palette[i]   = (uint8_t)((0x9E * (255 - i)) / 255);
        g_green_palette[i] = (uint8_t)((0xAB * (255 - i)) / 255);
        g_blue_palette[i]  = (uint8_t)((0x88 * (255 - i)) / 255);
    }
}

WB_EXPORT bool wb_init(const char *dir) {
    if (g_calc != NULL) {
        wb_shutdown();
    }

    if (dir != NULL && dir[0] != '\0') {
        size_t len = strlen(dir);
        if (len >= MAX_PATH - 16) {
            strncpy(cache_dir, "/tmp/", MAX_PATH - 1);
            cache_dir[MAX_PATH - 1] = '\0';
        } else {
            strcpy(cache_dir, dir);
            if (cache_dir[len - 1] != '/') {
                cache_dir[len] = '/';
                cache_dir[len + 1] = '\0';
            }
        }
    } else {
        strcpy(cache_dir, "/tmp/");
    }

    mkdir(cache_dir, 0755);
    init_grayscale_palette();

    auto_turn_on = TRUE;
    g_calc = calc_slot_new();
    if (g_calc == NULL) {
        return false;
    }
    g_calc->model = INVALID_MODEL;
    g_calc->active = FALSE;
    g_calc->running = FALSE;
    calc_register_event(g_calc, ROM_LOAD_EVENT, &on_rom_load, NULL);

    return true;
}

WB_EXPORT bool wb_load_file(const char *rom_or_sav_path) {
    if (g_calc == NULL || rom_or_sav_path == NULL || rom_or_sav_path[0] == '\0') {
        return false;
    }

    TIFILE_t *tifile = importvar(rom_or_sav_path, TRUE);
    if (tifile == NULL) {
        return false;
    }
    bool is_rom = (tifile->type == ROM_TYPE);
    FreeTiFile(tifile);

    auto_turn_on = TRUE;
    LINK_ERR err = SendFile(g_calc, rom_or_sav_path, SEND_CUR);
    if (err != LERR_SUCCESS) {
        return false;
    }

    g_calc->running = TRUE;
    if (is_rom && g_calc->cpu.pio.lcd != NULL) {
        /* Give cold ROM boots enough time to initialize LCD and reach home/RAM-cleared screen. */
        if (!g_calc->cpu.pio.lcd->active) {
            calc_turn_on(g_calc);
            g_calc->running = TRUE;
        }
        int boot_ms = (g_calc->model >= TI_84PCSE) ? 3500 : 800;
        wb_step_ms(boot_ms);
    }

    return true;
}

WB_EXPORT void wb_step_ms(int ms) {
    if (g_calc == NULL || !g_calc->active || !g_calc->running || ms <= 0) {
        return;
    }

    for (int i = 0; i < ms; i++) {
        if (!g_calc->running) {
            break;
        }
        uint64_t tstates = (uint64_t)g_calc->timer_c.freq / 1000ULL;
        if (tstates == 0) {
            tstates = 6000;
        }
        calc_run_tstates(g_calc, tstates);
    }
}

WB_EXPORT int wb_get_model(void) {
    if (g_calc == NULL || !g_calc->active) {
        return -1;
    }
    return (int)g_calc->model;
}

WB_EXPORT bool wb_get_lcd_rgba(uint8_t *out_rgba, int *out_w, int *out_h) {
    if (g_calc == NULL || !g_calc->active) {
        return false;
    }

    int w = 96;
    int h = 64;
    if (g_calc->model == TI_84PCSE) {
        w = COLOR_LCD_WIDTH;
        h = COLOR_LCD_HEIGHT;
    } else if (g_calc->model == TI_85 || g_calc->model == TI_86) {
        w = 128;
        h = 64;
    }

    if (out_w != NULL) {
        *out_w = w;
    }
    if (out_h != NULL) {
        *out_h = h;
    }
    if (out_rgba == NULL) {
        return false;
    }

    LCDBase_t *lcd = g_calc->cpu.pio.lcd;
    uint8_t *image = NULL;
    if (lcd != NULL && lcd->active) {
        image = lcd->image(lcd);
    }

    if (g_calc->model == TI_84PCSE) {
        size_t total_pixels = (size_t)w * (size_t)h;
        if (image != NULL) {
            for (size_t i = 0; i < total_pixels; i++) {
                size_t src = i * 3;
                size_t dst = i * 4;
                /* ColorLCD_Image returns BGR triplets */
                out_rgba[dst + 0] = image[src + 2];
                out_rgba[dst + 1] = image[src + 1];
                out_rgba[dst + 2] = image[src + 0];
                out_rgba[dst + 3] = 0xFF;
            }
            free(image);
        } else {
            for (size_t i = 0; i < total_pixels; i++) {
                size_t dst = i * 4;
                out_rgba[dst + 0] = 0;
                out_rgba[dst + 1] = 0;
                out_rgba[dst + 2] = 0;
                out_rgba[dst + 3] = 0xFF;
            }
        }
    } else {
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) {
                uint8_t val = (image != NULL) ? image[y * LCD_WIDTH + x] : 0;
                size_t dst = ((size_t)y * (size_t)w + (size_t)x) * 4;
                out_rgba[dst + 0] = g_red_palette[val];
                out_rgba[dst + 1] = g_green_palette[val];
                out_rgba[dst + 2] = g_blue_palette[val];
                out_rgba[dst + 3] = 0xFF;
            }
        }
        if (image != NULL) {
            free(image);
        }
    }

    return true;
}

WB_EXPORT void wb_key_press(int group, int bit) {
    if (g_calc == NULL || !g_calc->active || g_calc->cpu.pio.keypad == NULL) {
        return;
    }
    if ((group == KEYGROUP_ON && bit == KEYBIT_ON) || (group >= 0 && group < 7 && bit >= 0 && bit < 8)) {
        keypad_press(&g_calc->cpu, group, bit);
    }
}

WB_EXPORT void wb_key_release(int group, int bit) {
    if (g_calc == NULL || !g_calc->active || g_calc->cpu.pio.keypad == NULL) {
        return;
    }
    if ((group == KEYGROUP_ON && bit == KEYBIT_ON) || (group >= 0 && group < 7 && bit >= 0 && bit < 8)) {
        keypad_release(&g_calc->cpu, group, bit);
    }
}

WB_EXPORT void wb_release_all_keys(void) {
    if (g_calc == NULL || !g_calc->active || g_calc->cpu.pio.keypad == NULL) {
        return;
    }
    for (int g = 0; g < 7; g++) {
        for (int b = 0; b < 8; b++) {
            keypad_release(&g_calc->cpu, g, b);
        }
    }
    keypad_release(&g_calc->cpu, KEYGROUP_ON, KEYBIT_ON);
}

WB_EXPORT void wb_reset(void) {
    if (g_calc == NULL || !g_calc->active) {
        return;
    }
    g_calc->fake_running = TRUE;
    calc_reset(g_calc);
    g_calc->fake_running = FALSE;
    if (auto_turn_on) {
        calc_turn_on(g_calc);
    }
    g_calc->running = TRUE;
}

WB_EXPORT bool wb_save_state(const char *sav_path) {
    if (g_calc == NULL || !g_calc->active || sav_path == NULL || sav_path[0] == '\0') {
        return false;
    }
    SAVESTATE_t *save = SaveSlot(g_calc, "RealCalc", "Automatic save state");
    if (save == NULL) {
        return false;
    }
    BOOL ok = WriteSave(sav_path, save, ZLIB_CMP);
    FreeSave(save);
    return ok ? true : false;
}

WB_EXPORT void wb_shutdown(void) {
    if (g_calc != NULL) {
        if (g_calc->active) {
            calc_slot_free(g_calc);
        }
        g_calc = NULL;
    }
}
