// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Yoni Gozman
/* Loads libspa-aec-p2000.so through the SPA plugin ABI exactly as
 * libpipewire-module-echo-cancel does (init2, then run() in 20 ms blocks) and
 * pushes raw float32 mono 16 kHz files through it.
 *   spa-aec-smoke PLUGIN.so far.f32 mic.f32 out.f32 [key=value ...]
 * Samples are normalised floats (+-1), the unit PipeWire uses. */
#include <dlfcn.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <spa/interfaces/audio/aec.h>
#include <spa/support/plugin.h>
#include <spa/utils/names.h>

#define BLOCK 320   /* node.latency = 320/16000, as in the proposed module config */

static float *load(const char *path, size_t *n) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(2); }
    fseek(f, 0, SEEK_END); long size = ftell(f); fseek(f, 0, SEEK_SET);
    float *p = malloc((size_t)size);
    if (!p || fread(p, 1, (size_t)size, f) != (size_t)size) { perror("read"); exit(2); }
    fclose(f); *n = (size_t)size / sizeof(float); return p;
}

int main(int argc, char **argv) {
    if (argc < 5) { fprintf(stderr, "usage: %s plugin.so far mic out [k=v...]\n", argv[0]); return 2; }
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 2; }
    int (*enumf)(const struct spa_handle_factory **, uint32_t *) = dlsym(lib, "spa_handle_factory_enum");
    const struct spa_handle_factory *fac = NULL; uint32_t idx = 0;
    if (!enumf || enumf(&fac, &idx) != 1 || strcmp(fac->name, SPA_NAME_AEC)) { fprintf(stderr, "no audio.aec factory\n"); return 2; }
    struct spa_handle *h = calloc(1, spa_handle_factory_get_size(fac, NULL));
    if (spa_handle_factory_init(fac, h, NULL, NULL, 0) < 0) { fprintf(stderr, "factory init failed\n"); return 2; }
    void *iface = NULL;
    if (spa_handle_get_interface(h, SPA_TYPE_INTERFACE_AUDIO_AEC, &iface) < 0) return 2;
    struct spa_audio_aec *aec = iface;
    printf("plugin %s, latency %s, interface version %u\n", aec->name, aec->latency, aec->iface.version);

    struct spa_dict_item items[16]; int n_items = 0;
    for (int i = 5; i < argc && n_items < 16; ++i) {
        char *eq = strchr(argv[i], '=');
        if (!eq) continue;
        *eq = 0; items[n_items++] = SPA_DICT_ITEM_INIT(argv[i], eq + 1);
    }
    struct spa_dict args = SPA_DICT_INIT(items, n_items);
    struct spa_audio_info_raw play = { .format = SPA_AUDIO_FORMAT_F32P, .rate = 16000, .channels = 1 };
    struct spa_audio_info_raw rec = play, out = play;
    int res = spa_audio_aec_init2(aec, &args, &rec, &out, &play);
    if (res < 0) { fprintf(stderr, "init2: %d\n", res); return 3; }

    size_t nf, nm; float *far = load(argv[2], &nf), *mic = load(argv[3], &nm);
    size_t n = (nf < nm ? nf : nm) / BLOCK * BLOCK;
    float *o = calloc(n, sizeof(float));
    struct timespec t0, t1; clock_gettime(CLOCK_MONOTONIC, &t0);
    for (size_t off = 0; off < n; off += BLOCK) {
        const float *r[1] = { mic + off }, *p[1] = { far + off }; float *op[1] = { o + off };
        if (spa_audio_aec_run(aec, r, p, op, BLOCK) < 0) { fprintf(stderr, "run failed at %zu\n", off); return 4; }
    }
    clock_gettime(CLOCK_MONOTONIC, &t1);
    double s = (double)(t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) * 1e-9;
    /* Emulator time only; not a CPU qualification. */
    printf("processed %zu samples (%.1f s of audio), emulated wall time %.2f s\n", n, n / 16000.0, s);
    FILE *f = fopen(argv[4], "wb"); fwrite(o, sizeof(float), n, f); fclose(f);
    spa_handle_clear(h);
    return 0;
}
