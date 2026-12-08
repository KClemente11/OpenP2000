/* SPDX-License-Identifier: GPL-2.0 */
/* Copyright (C) 2026 Yoni Gozman */
#ifndef WEBUI_STATUS_H
#define WEBUI_STATUS_H
#include "util.h"
#define WEBUI_VERSION "0.1-proto"
extern const char *g_root;
void status_system(struct sb *o, double now, const char *core_version);
void status_log_list(struct sb *o);
int status_log(struct sb *o, const char *name, int lines);

/* livi-core state socket: one hello/welcome exchange, cached */
extern const char *g_core_sock;
void core_status(struct sb *o, double now, char *version, size_t vcap);

/* DSP backend: an external command speaking JSON (openp2000-dsp, or the mock) */
extern const char *g_dsp_cmd, *g_tone_cmd;
/* runs "cmd --json args..."; stdin_json may be NULL. A valid JSON reply is
 * appended to o. Returns 0 (exit 0), an HTTP code mapped from the exit code
 * with o filled, or 502/503/504 with o empty */
int dsp_run(struct sb *o, const char *cmd, const char *const *args, const char *stdin_json, size_t stdin_len);
#endif
