/* openp2000-webui helpers. SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
#include "util.h"
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

void sb_init(struct sb *b) { memset(b, 0, sizeof *b); }
void sb_free(struct sb *b) { free(b->s); sb_init(b); }

static int sb_grow(struct sb *b, size_t add)
{
	if (b->oom) return -1;
	if (b->len + add + 1 <= b->cap) return 0;
	size_t cap = b->cap ? b->cap : 256;
	while (cap < b->len + add + 1) cap *= 2;
	char *n = realloc(b->s, cap);
	if (!n) { b->oom = 1; return -1; }
	b->s = n; b->cap = cap;
	return 0;
}

void sb_putn(struct sb *b, const char *s, size_t n)
{
	if (sb_grow(b, n)) return;
	memcpy(b->s + b->len, s, n);
	b->len += n;
	b->s[b->len] = 0;
}
void sb_puts(struct sb *b, const char *s) { sb_putn(b, s, strlen(s)); }

void sb_printf(struct sb *b, const char *fmt, ...)
{
	char tmp[512];
	va_list ap;
	va_start(ap, fmt);
	int n = vsnprintf(tmp, sizeof tmp, fmt, ap);
	va_end(ap);
	if (n < 0) return;
	if ((size_t)n < sizeof tmp) { sb_putn(b, tmp, n); return; }
	if (sb_grow(b, n)) return;
	va_start(ap, fmt);
	vsnprintf(b->s + b->len, n + 1, fmt, ap);
	va_end(ap);
	b->len += n;
}

void sb_jstrn(struct sb *b, const char *s, size_t n)
{
	sb_putn(b, "\"", 1);
	for (size_t i = 0; i < n; i++) {
		unsigned char c = s[i];
		if (c == '"' || c == '\\') { char e[2] = {'\\', c}; sb_putn(b, e, 2); }
		else if (c == '\n') sb_putn(b, "\\n", 2);
		else if (c == '\t') sb_putn(b, "\\t", 2);
		else if (c < 0x20 || c == 0x7f) sb_printf(b, "\\u%04x", c);
		else if (c >= 0x80) {
			/* pass valid UTF-8 sequences, replace anything else */
			int len = (c & 0xe0) == 0xc0 ? 2 : (c & 0xf0) == 0xe0 ? 3 : (c & 0xf8) == 0xf0 ? 4 : 0;
			int ok = len && i + len <= n;
			for (int k = 1; ok && k < len; k++) ok = ((unsigned char)s[i + k] & 0xc0) == 0x80;
			if (ok) { sb_putn(b, s + i, len); i += len - 1; }
			else sb_puts(b, "\\ufffd");
		} else sb_putn(b, (const char *)&c, 1);
	}
	sb_putn(b, "\"", 1);
}
void sb_jstr(struct sb *b, const char *s) { sb_jstrn(b, s ? s : "", s ? strlen(s) : 0); }

const char *g_prefix = "";
const char *P(char *buf, size_t n, const char *path)
{
	snprintf(buf, n, "%s%s", g_prefix, path);
	return buf;
}

long read_file(const char *path, char *buf, size_t cap)
{
	int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) { if (cap) buf[0] = 0; return -1; }
	size_t got = 0;
	while (got + 1 < cap) {
		ssize_t r = read(fd, buf + got, cap - 1 - got);
		if (r < 0 && errno == EINTR) continue;
		if (r <= 0) break;
		got += r;
	}
	close(fd);
	buf[got] = 0;
	return (long)got;
}

char *read_tail(const char *path, size_t cap, size_t *len)
{
	*len = 0;
	int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) return NULL;
	struct stat st;
	char *buf = malloc(cap + 1);
	if (!buf) { close(fd); return NULL; }
	size_t got = 0;
	if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode)) {
		off_t start = st.st_size > (off_t)cap ? st.st_size - (off_t)cap : 0;
		lseek(fd, start, SEEK_SET);
		for (;;) {
			ssize_t r = read(fd, buf + got, cap - got);
			if (r < 0 && errno == EINTR) continue;
			if (r <= 0 || (got += r) >= cap) break;
		}
		if (start > 0) {	/* drop the partial first line */
			char *nl = memchr(buf, '\n', got);
			if (nl) { size_t skip = nl + 1 - buf; memmove(buf, nl + 1, got - skip); got -= skip; }
		}
	} else {
		/* a record device (/dev/kmsg) or pipe: read records, keep the last cap bytes */
		char rec[2048];
		for (;;) {
			ssize_t r = read(fd, rec, sizeof rec);
			if (r < 0 && errno == EINTR) continue;
			if (r < 0 && errno == EPIPE) continue;	/* kmsg: record overwritten */
			if (r <= 0) break;
			if ((size_t)r > cap) r = cap;
			if (got + r > cap) { size_t drop = got + r - cap; memmove(buf, buf + drop, got - drop); got -= drop; }
			memcpy(buf + got, rec, r);
			got += r;
		}
	}
	close(fd);
	buf[got] = 0;
	*len = got;
	return buf;
}

const char *read_line(const char *path, char *buf, size_t cap)
{
	if (read_file(path, buf, cap) < 0) { buf[0] = 0; return buf; }
	char *nl = strchr(buf, '\n');
	if (nl) *nl = 0;
	size_t n = strlen(buf);
	while (n && (buf[n - 1] == ' ' || buf[n - 1] == '\r')) buf[--n] = 0;
	return buf;
}

/* ---- JSON scanning ---------------------------------------------------- */
const char *json_skip_ws(const char *p, const char *end)
{
	while (p < end && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')) p++;
	return p;
}

static const char *skip_str(const char *p, const char *end)
{
	if (p >= end || *p != '"') return NULL;
	for (p++; p < end; p++) {
		if (*p == '\\') { if (++p >= end) return NULL; }
		else if (*p == '"') return p + 1;
		else if ((unsigned char)*p < 0x20) return NULL;
	}
	return NULL;
}

const char *json_skip(const char *p, const char *end, int depth)
{
	p = json_skip_ws(p, end);
	if (p >= end || depth > 32) return NULL;
	if (*p == '"') return skip_str(p, end);
	if (*p == '{' || *p == '[') {
		char close = *p == '{' ? '}' : ']';
		int obj = *p == '{';
		p = json_skip_ws(p + 1, end);
		if (p < end && *p == close) return p + 1;
		for (;;) {
			if (obj) {
				p = skip_str(json_skip_ws(p, end), end);
				if (!p) return NULL;
				p = json_skip_ws(p, end);
				if (p >= end || *p != ':') return NULL;
				p++;
			}
			p = json_skip(p, end, depth + 1);
			if (!p) return NULL;
			p = json_skip_ws(p, end);
			if (p >= end) return NULL;
			if (*p == ',') { p++; continue; }
			if (*p == close) return p + 1;
			return NULL;
		}
	}
	if (end - p >= 4 && !memcmp(p, "true", 4)) return p + 4;
	if (end - p >= 5 && !memcmp(p, "false", 5)) return p + 5;
	if (end - p >= 4 && !memcmp(p, "null", 4)) return p + 4;
	const char *s = p;
	if (p < end && *p == '-') p++;
	int digits = 0;
	while (p < end && ((*p >= '0' && *p <= '9') || *p == '.' || *p == 'e' || *p == 'E' || *p == '+' || *p == '-')) { p++; digits++; }
	return digits && p > s ? p : NULL;
}

const char *json_member(const char *obj, const char *end, const char *key, const char **vend)
{
	const char *p = json_skip_ws(obj, end);
	if (p >= end || *p != '{') return NULL;
	p = json_skip_ws(p + 1, end);
	size_t kl = strlen(key);
	while (p < end && *p == '"') {
		const char *ks = p + 1, *ke = skip_str(p, end);
		if (!ke) return NULL;
		p = json_skip_ws(ke, end);
		if (p >= end || *p != ':') return NULL;
		const char *v = json_skip_ws(p + 1, end);
		const char *ve = json_skip(v, end, 1);
		if (!ve) return NULL;
		if ((size_t)(ke - 1 - ks) == kl && !memcmp(ks, key, kl)) { *vend = ve; return v; }
		p = json_skip_ws(ve, end);
		if (p < end && *p == ',') p = json_skip_ws(p + 1, end);
		else break;
	}
	return NULL;
}

int json_str(const char *v, const char *vend, char *out, size_t cap)
{
	if (!v || v >= vend || *v != '"' || cap == 0) return -1;
	size_t o = 0;
	for (const char *p = v + 1; p < vend - 1; p++) {
		char c = *p;
		if (c == '\\') {
			if (++p >= vend - 1) return -1;
			switch (*p) {
			case 'n': c = '\n'; break;
			case 't': c = '\t'; break;
			case '"': case '\\': case '/': c = *p; break;
			default: return -1;	/* \u and others: not needed here */
			}
		}
		if (o + 1 >= cap) return -1;
		out[o++] = c;
	}
	out[o] = 0;
	return 0;
}

int json_num(const char *v, const char *vend, double *out)
{
	char tmp[40];
	if (!v || vend - v <= 0 || vend - v >= (long)sizeof tmp) return -1;
	memcpy(tmp, v, vend - v);
	tmp[vend - v] = 0;
	char *e;
	double d = strtod(tmp, &e);
	if (e == tmp || *e || d != d) return -1;
	*out = d;
	return 0;
}

int json_is_object(const char *p, size_t n)
{
	const char *end = p + n, *s = json_skip_ws(p, end);
	if (s >= end || *s != '{') return 0;
	const char *e = json_skip(s, end, 0);
	return e && json_skip_ws(e, end) == end;
}

/* ---- misc --------------------------------------------------------------- */
static int rand_fd = -1;
int rand_open(void)
{
	rand_fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
	return rand_fd < 0 ? -1 : 0;
}
int rand_bytes(void *buf, size_t n)
{
	size_t got = 0;
	while (got < n) {
		ssize_t r = read(rand_fd, (char *)buf + got, n - got);
		if (r < 0 && errno == EINTR) continue;
		if (r <= 0) return -1;
		got += r;
	}
	return 0;
}
void hex(char *out, const uint8_t *in, size_t n)
{
	static const char d[] = "0123456789abcdef";
	for (size_t i = 0; i < n; i++) { out[2 * i] = d[in[i] >> 4]; out[2 * i + 1] = d[in[i] & 15]; }
	out[2 * n] = 0;
}
int ct_eq(const char *a, const char *b)
{
	size_t la = strlen(a), lb = strlen(b);
	unsigned char d = la != lb;
	for (size_t i = 0; i < la && i < lb; i++) d |= (unsigned char)(a[i] ^ b[i]);
	return d == 0;
}
double mono_now(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}
