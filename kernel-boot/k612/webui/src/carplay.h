/* SPDX-License-Identifier: GPL-2.0 */
/* Copyright (C) 2026 Yoni Gozman */
#ifndef WEBUI_CARPLAY_H
#define WEBUI_CARPLAY_H
#include "util.h"
#include <stddef.h>
/* the driving side saved for the next start (JSON object) */
void driving_side_get(struct sb *o);
/* SIDE = "lhd", "rhd" or "default" (the stick's CP_HAND): an HTTP code, err filled on failure */
int driving_side_set(const char *side, char *err, size_t errcap);
/* the name and pictures of CarPlay's button back to the car (JSON object) */
void carplay_button_get(struct sb *o);
/* the request body ({"label":..}, {"icons":..} or {"reset":true}): an HTTP code, err filled on failure */
int carplay_button_set(const char *body, size_t len, char *err, size_t errcap);
/* the largest body that route takes (three pictures of at most 24 KB, base64) */
#define CARPLAY_BUTTON_BODY_MAX 102400
#endif
