#pragma once
#include <stdio.h>

#define ANDROID_LOG_VERBOSE 2
#define ANDROID_LOG_DEBUG   3
#define ANDROID_LOG_INFO    4
#define ANDROID_LOG_WARN    5
#define ANDROID_LOG_ERROR   6

static inline int __android_log_write(int prio, const char *tag, const char *text) {
    (void)prio;
    (void)tag;
    (void)text;
    return 0;
}

static inline int __android_log_print(int prio, const char *tag, const char *fmt, ...) {
    (void)prio;
    (void)tag;
    (void)fmt;
    return 0;
}
