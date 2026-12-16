/* SPDX-License-Identifier: GPL-2.0 */
/* Copyright (C) 2026 Yoni Gozman */
#ifndef WEBUI_WIFI_H
#define WEBUI_WIFI_H
#include "util.h"
/* the Wi-Fi country: the in-car table, the saved choice, what runs (JSON object) */
void wifi_country_get(struct sb *o);
/* save CC ("00" = not set) for the next start; returns an HTTP code, err filled on failure */
int wifi_country_set(const char *cc, char *err, size_t errcap);
#endif
