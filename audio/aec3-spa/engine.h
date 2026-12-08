/* SPDX-License-Identifier: GPL-3.0-or-later */
/* Copyright (C) 2026 Yoni Gozman */
/* Call-audio engine of the P2000 SPA echo-cancel plugin: mono 16 kHz, 160-sample
 * (10 ms) frames, normalised float (+-1) at the boundary.
 *
 * Processing order per frame:
 *   reference -> canceller render side
 *   microphone -> HPF -> echo canceller (AEC3 | AECM | none) -> NS -> gain -> out
 *
 * The options are looked up by key through a callback, so the SPA plugin
 * (aec.args) and the offline bench (argv) share one parser. See README.md for
 * the list. p2000_engine_create allocates; p2000_engine_process does not
 * allocate in this wrapper, takes no locks and does no I/O. */
#ifndef P2000_AEC_ENGINE_H
#define P2000_AEC_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct p2000_engine p2000_engine;
typedef const char *(*p2000_lookup)(void *context, const char *key);

/* Returns NULL on an invalid option or allocation failure; a short reason is
 * copied to error (may be NULL). summary (may be NULL) receives one line that
 * describes the resolved configuration. */
p2000_engine *p2000_engine_create(p2000_lookup lookup, void *context,
                                  char *error, size_t error_size,
                                  char *summary, size_t summary_size);
void p2000_engine_destroy(p2000_engine *engine);

/* samples must be a multiple of 160. Returns 0, or -1 on a bad argument. After a
 * DSP failure the engine passes the microphone through for the rest of its life
 * (p2000_engine_failed returns 1); it never logs or resets in this call. */
int p2000_engine_process(p2000_engine *engine, const float *microphone,
                         const float *reference, float *out, uint32_t samples);
int p2000_engine_failed(const p2000_engine *engine);

/* Bench only: thread CPU nanoseconds accumulated per stage when the option
 * p2000.x.timing=1 was given (index: 0 render, 1 hpf, 2 canceller, 3 ns, 4 gain). */
const uint64_t *p2000_engine_stage_ns(const p2000_engine *engine);

#ifdef __cplusplus
}
#endif
#endif
