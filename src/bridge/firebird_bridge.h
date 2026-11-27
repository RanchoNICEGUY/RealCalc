#pragma once
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
bool fb_start(const char *boot1_path, const char *flash_path, const char *snapshot_path_or_null, bool turbo);
void fb_set_turbo(bool enabled);
void fb_stop(const char *save_snapshot_path_or_null);
void fb_reset(void);
bool fb_get_lcd_rgba(uint8_t *out_rgba_320x240);
void fb_key_set(int row, int col, bool pressed);
void fb_touchpad_set(float x, float y, bool contact, bool down);
bool fb_save_snapshot_sync(const char *sav_path);
#ifdef __cplusplus
}
#endif
