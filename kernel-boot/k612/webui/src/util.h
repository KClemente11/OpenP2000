/* openp2000-webui: small helpers shared by the server parts.
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
#ifndef WEBUI_UTIL_H
#define WEBUI_UTIL_H
#include <stddef.h>
#include <stdint.h>

/* growable string; on allocation failure it stays truncated and sets oom */
struct sb { char *s; size_t len, cap; int oom; };
void sb_init(struct sb *b);
void sb_free(struct sb *b);
void sb_putn(struct sb *b, const char *s, size_t n);
void sb_puts(struct sb *b, const char *s);
void sb_printf(struct sb *b, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
/* JSON string literal with quotes; control bytes and non-UTF-8-safe bytes escaped */
void sb_jstr(struct sb *b, const char *s);
void sb_jstrn(struct sb *b, const char *s, size_t n);

/* file reads below a path prefix (mock tree on the host, "" on the unit) */
extern const char *g_prefix;
const char *P(char *buf, size_t n, const char *path);	/* prefix + path */
/* read up to cap-1 bytes, NUL terminated; returns length or -1 */
long read_file(const char *path, char *buf, size_t cap);
/* the last up-to-cap bytes of a file (starting at a line boundary); malloc'd */
char *read_tail(const char *path, size_t cap, size_t *len);
/* first line of a small file, trimmed; "" if absent */
const char *read_line(const char *path, char *buf, size_t cap);

/* JSON scanning (no allocation): skip one value, return pointer past it or NULL */
const char *json_skip_ws(const char *p, const char *end);
const char *json_skip(const char *p, const char *end, int depth);
/* find a member of the object starting at p (after ws); returns value start or NULL */
const char *json_member(const char *obj, const char *end, const char *key, const char **vend);
/* copy a JSON string value (simple escapes only) into out; 0 on success */
int json_str(const char *v, const char *vend, char *out, size_t cap);
int json_num(const char *v, const char *vend, double *out);
/* the whole buffer is exactly one JSON object (optional surrounding ws) */
int json_is_object(const char *p, size_t n);

/* random bytes from /dev/urandom (opened at start); 0 on success */
int rand_open(void);
int rand_bytes(void *buf, size_t n);
void hex(char *out, const uint8_t *in, size_t n);
int ct_eq(const char *a, const char *b);	/* constant-time string compare */
double mono_now(void);
#endif
