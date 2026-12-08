/* SPDX-License-Identifier: GPL-3.0-or-later */
/* Copyright (C) 2026 Yoni Gozman */
#ifndef P2000_AUDIO_SETTINGS_H
#define P2000_AUDIO_SETTINGS_H

#ifdef __cplusplus
extern "C" {
#endif

#define P2000_AUDIO_SETTINGS_PATH "/data/p2000-audio/settings.conf"
#define P2000_AUDIO_SETTINGS_VERSION 1

enum P2000AudioEchoPreset {
    P2000_AUDIO_ECHO_GENTLE = 0,
    P2000_AUDIO_ECHO_DEFAULT = 1,
    P2000_AUDIO_ECHO_STRONG = 2
};
enum P2000AudioNoiseLevel {
    P2000_AUDIO_NOISE_LOW = 0,
    P2000_AUDIO_NOISE_MODERATE = 1,
    P2000_AUDIO_NOISE_HIGH = 2,
    P2000_AUDIO_NOISE_VERY_HIGH = 3
};
typedef struct P2000AudioSettings {
    int version;
    int echo_preset;
    int noise_level;
    int auto_level;
    int max_gain_db;
    int high_pass;
} P2000AudioSettings;

void p2000_audio_settings_defaults(P2000AudioSettings *out);
/* Returns 1 for an entirely valid schema, otherwise 0. Never clamps. */
int p2000_audio_settings_validate(const P2000AudioSettings *settings);
/* Returns 0 for a complete valid file, 1 for defaults (missing/malformed),
 * -1 for an invalid argument. Always initializes out on non-invalid arguments.
 * Strict complete versioned schema, <=1024 ASCII bytes, no symlinks.
 * Read/save only outside the audio frame callback. */
int p2000_audio_settings_load(const char *path, P2000AudioSettings *out);
/* Returns 0 after atomic rename and directory fsync, -1 on error (errno set).
 * Creates only the immediate parent, 0700; file 0600. No symlinks accepted. */
int p2000_audio_settings_save(const char *path, const P2000AudioSettings *settings);

#ifdef __cplusplus
}
#endif
#endif
