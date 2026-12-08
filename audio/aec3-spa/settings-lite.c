// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Yoni Gozman
/* Only the two pure functions of the retired audio/aec3 settings.c (no longer
 * in the tree) that its adapter.cc needed.
 * The original file also contains file I/O with vendor-glibc-2.27 stat shims
 * that do not link against the trixie glibc, and the plugin never reads files.
 * The defaults and ranges are those of that settings.c. */
#include "settings.h"

void p2000_audio_settings_defaults(P2000AudioSettings *out) {
    if (out) {
        const P2000AudioSettings defaults = {1, 1, 2, 1, 12, 1};
        *out = defaults;
    }
}
int p2000_audio_settings_validate(const P2000AudioSettings *s) {
    return s && s->version == 1 && s->echo_preset >= 0 && s->echo_preset <= 2 &&
        s->noise_level >= 0 && s->noise_level <= 3 &&
        (s->auto_level == 0 || s->auto_level == 1) &&
        s->max_gain_db >= 0 && s->max_gain_db <= 12 &&
        (s->high_pass == 0 || s->high_pass == 1);
}
