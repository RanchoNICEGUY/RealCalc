#pragma once
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
bool wb_init(const char *cache_dir);
bool wb_load_file(const char *rom_or_sav_path);
void wb_step_ms(int ms);
int  wb_get_model(void);
bool wb_get_lcd_rgba(uint8_t *out_rgba, int *out_w, int *out_h);
void wb_key_press(int group, int bit);
void wb_key_release(int group, int bit);
void wb_release_all_keys(void);
void wb_reset(void);
bool wb_save_state(const char *sav_path);
void wb_shutdown(void);
#ifdef __cplusplus
}
#endif
