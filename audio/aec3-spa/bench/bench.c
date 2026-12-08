// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Yoni Gozman
/* Offline cost/quality driver for engine.cc (static armhf binary, run under qemu-user).
 *   aec-bench far.f32 mic.f32 out.f32|- [key=value ...]
 * Mono 16 kHz float32 files, processed in 320-sample blocks like the module does.
 * The keys are the plugin's aec.args keys (p2000.*). Emulated time is printed for
 * orientation only; the cost figures come from the instruction profile (run.sh). */
#define _POSIX_C_SOURCE 200809L
#include "../engine.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define BLOCK 320
static char **pairs; static int n_pairs;
static const char *lookup(void *context, const char *key) {
    (void)context;
    size_t n = strlen(key);
    for (int i = 0; i < n_pairs; ++i)
        if (!strncmp(pairs[i], key, n) && pairs[i][n] == '=') return pairs[i] + n + 1;
    return NULL;
}
static float *load(const char *path, size_t *n) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(2); }
    fseek(f, 0, SEEK_END); long size = ftell(f); fseek(f, 0, SEEK_SET);
    float *p = malloc((size_t)size);
    if (!p || fread(p, 1, (size_t)size, f) != (size_t)size) { perror("read"); exit(2); }
    fclose(f); *n = (size_t)size / sizeof(float); return p;
}
static double cpu_s(void) {
    struct timespec t; clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}
/* Kept out of line and named so the instruction profile can separate the engine
 * (everything called from here) from file loading. */
__attribute__((noinline)) int p2000_bench_run(p2000_engine *e, const float *mic, const float *far,
                                              float *out, size_t n) {
    for (size_t off = 0; off < n; off += BLOCK)
        if (p2000_engine_process(e, mic + off, far + off, out + off, BLOCK)) return -1;
    return 0;
}
int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: %s far.f32 mic.f32 out.f32|- [key=value ...]\n", argv[0]); return 2; }
    pairs = argv + 4; n_pairs = argc - 4;
    char error[160] = "", summary[400] = "";
    p2000_engine *e = p2000_engine_create(lookup, NULL, error, sizeof error, summary, sizeof summary);
    if (!e) { fprintf(stderr, "engine: %s\n", error); return 3; }
    size_t nf, nm; float *far = load(argv[1], &nf), *mic = load(argv[2], &nm);
    size_t n = (nf < nm ? nf : nm) / BLOCK * BLOCK;
    float *out = calloc(n, sizeof(float));
    double t0 = cpu_s();
    if (p2000_bench_run(e, mic, far, out, n)) return 4;
    double t = cpu_s() - t0;
    printf("config %s\n", summary);
    printf("audio_s %.2f emulated_cpu_s %.3f failed %d\n", n / 16000.0, t, p2000_engine_failed(e));
    const unsigned long long *s = (const unsigned long long *)p2000_engine_stage_ns(e);
    if (s[0] + s[1] + s[2] + s[3] + s[4])
        printf("stage_emulated_ms render %.1f hpf %.1f canceller %.1f ns %.1f gain %.1f\n",
               s[0] / 1e6, s[1] / 1e6, s[2] / 1e6, s[3] / 1e6, s[4] / 1e6);
    if (strcmp(argv[3], "-")) { FILE *f = fopen(argv[3], "wb"); fwrite(out, sizeof(float), n, f); fclose(f); }
    p2000_engine_destroy(e);
    return 0;
}
