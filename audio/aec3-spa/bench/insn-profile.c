// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Yoni Gozman
/* qemu TCG plugin: executed guest instructions per translation block.
 * At exit writes "start_vaddr insns_in_block executions" lines to the file given as
 * out=<path>; symbolize.py folds them into functions of the static bench binary.
 * This counts instructions, not cycles: a NEON multiply and a branch both count 1. */
#include <glib.h>
#include <inttypes.h>
#include <stdio.h>
#include <qemu-plugin.h>

QEMU_PLUGIN_EXPORT int qemu_plugin_version = QEMU_PLUGIN_VERSION;

typedef struct { uint64_t vaddr; uint64_t insns; struct qemu_plugin_scoreboard *score; } Block;
static GHashTable *blocks;
static GMutex lock;
static char *out_path;

static void tb_trans(qemu_plugin_id_t id, struct qemu_plugin_tb *tb) {
    (void)id;
    uint64_t vaddr = qemu_plugin_tb_vaddr(tb);
    size_t n = qemu_plugin_tb_n_insns(tb);
    /* Key on (address, length): the same start can be retranslated with another length. */
    uint64_t key = vaddr * 1024 + (n & 1023);
    g_mutex_lock(&lock);
    Block *b = g_hash_table_lookup(blocks, &key);
    if (!b) {
        b = g_new0(Block, 1);
        b->vaddr = vaddr; b->insns = n;
        b->score = qemu_plugin_scoreboard_new(sizeof(uint64_t));
        uint64_t *k = g_new(uint64_t, 1); *k = key;
        g_hash_table_insert(blocks, k, b);
    }
    g_mutex_unlock(&lock);
    qemu_plugin_register_vcpu_tb_exec_inline_per_vcpu(
        tb, QEMU_PLUGIN_INLINE_ADD_U64, qemu_plugin_scoreboard_u64(b->score), 1);
}

static void at_exit(qemu_plugin_id_t id, void *data) {
    (void)id; (void)data;
    FILE *f = fopen(out_path, "w");
    if (!f) return;
    GHashTableIter it; gpointer k, v;
    g_hash_table_iter_init(&it, blocks);
    while (g_hash_table_iter_next(&it, &k, &v)) {
        Block *b = v;
        uint64_t runs = qemu_plugin_u64_sum(qemu_plugin_scoreboard_u64(b->score));
        if (runs) fprintf(f, "%" PRIx64 " %" PRIu64 " %" PRIu64 "\n", b->vaddr, b->insns, runs);
    }
    fclose(f);
}

QEMU_PLUGIN_EXPORT int qemu_plugin_install(qemu_plugin_id_t id, const qemu_info_t *info,
                                           int argc, char **argv) {
    (void)info;
    for (int i = 0; i < argc; ++i)
        if (g_str_has_prefix(argv[i], "out=")) out_path = g_strdup(argv[i] + 4);
    if (!out_path) { fprintf(stderr, "insn-profile: out=<path> required\n"); return -1; }
    blocks = g_hash_table_new(g_int64_hash, g_int64_equal);
    qemu_plugin_register_vcpu_tb_trans_cb(id, tb_trans);
    qemu_plugin_register_atexit_cb(id, at_exit, NULL);
    return 0;
}
