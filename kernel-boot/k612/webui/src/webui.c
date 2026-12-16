/*
 * openp2000-webui: the unit's web page at http://openp2000.local (prototype).
 *
 * One process, one poll() loop, no threads; one request per connection
 * (Connection: close), at most MAX_CLIENTS at a time, fixed request limits.
 * The page is compiled in (assets.h, generated from ui/). Unit data is read
 * on request only; nothing runs while nobody looks at the page.
 *
 * Security (research/webui/README.md section 4): bound to the access point's
 * address only; every /api/ call except /api/info and /api/pair needs a
 * session cookie obtained with the pairing code (shown on the unit, written to
 * --pair-file, new at every start); state-changing calls also need the CSRF
 * token, a JSON content type, a matching Origin, and --write. The Host header
 * must name the unit (DNS-rebinding guard).
 *
 *   openp2000-webui [--listen 192.168.43.1:80] [--prefix DIR] [--root /newroot]
 *                 [--core-sock PATH] [--dsp CMD] [--tone CMD] [--pair-file PATH] [--write | --write-file PATH]
 *                 [--mdns NAME --mdns-if IFACE [--mdns-port 5353]]
 *                 [--host NAME]... [--no-idle] [--pair-code CODE (tests only)]
 *
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman
 */
#define _GNU_SOURCE
#include "assets.h"
#include "carplay.h"
#include "mdns.h"
#include "status.h"
#include "util.h"
#include "wifi.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define MAX_CLIENTS 6
#define HDR_MAX 4096
#define BODY_MAX 8192	/* every route but one: */
#define BIG_BODY_MAX CARPLAY_BUTTON_BODY_MAX	/* POST /api/carplay-brand (three pictures) */
#define REQ_DEADLINE_S 5.0
#define MAX_SESSIONS 4
#define SESSION_IDLE_S (8 * 3600)
#define MAX_HOSTS 8

/* ---- configuration ------------------------------------------------------ */
static struct {
	char listen_ip[64];
	int listen_port;
	const char *pair_file;
	int write;
	const char *mdns_name, *mdns_if;
	int mdns_port;
	const char *hosts[MAX_HOSTS];
	int nhosts;
	int idle;
	const char *fixed_code;
	const char *write_file;
} C = { "192.168.43.1", 80, "/run/openp2000-webui/pair-code", 0, NULL, NULL, 5353, { 0 }, 0, 1, NULL, NULL };

/* Write actions (DSP) are allowed with --write, or only while --write-file PATH exists,
 * checked at every request: the on-unit switch (/etc/openp2000/dsp-eq.enable) can be
 * created or removed without restarting the server. */
static int write_on(void)
{
	return C.write || (C.write_file && access(C.write_file, F_OK) == 0);
}

/* ---- sessions and pairing ----------------------------------------------- */
struct session { char sid[33], csrf[33]; double last; };
static struct session S[MAX_SESSIONS];
static char pair_code[8];
static int pair_fail;
static double pair_locked_until;

static void new_token(char out[33])
{
	uint8_t r[16];
	if (rand_bytes(r, sizeof r)) { fprintf(stderr, "openp2000-webui: no randomness\n"); exit(1); }
	hex(out, r, sizeof r);
}

static void new_pair_code(void)
{
	if (C.fixed_code) { snprintf(pair_code, sizeof pair_code, "%s", C.fixed_code); return; }
	uint32_t v;
	do { if (rand_bytes(&v, sizeof v)) exit(1); } while (v >= 4294000000u);	/* uniform over 10^6 */
	snprintf(pair_code, sizeof pair_code, "%06u", v % 1000000);
	char dir[256];
	snprintf(dir, sizeof dir, "%s", C.pair_file);
	char *slash = strrchr(dir, '/');
	if (slash && slash != dir) { *slash = 0; mkdir(dir, 0700); }
	int fd = open(C.pair_file, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0600);
	if (fd >= 0) {
		fchmod(fd, 0600);
		dprintf(fd, "%s\n", pair_code);
		close(fd);
	} else
		fprintf(stderr, "openp2000-webui: cannot write %s: %s\n", C.pair_file, strerror(errno));
}

static struct session *session_find(const char *cookie_hdr, double now)
{
	if (!cookie_hdr) return NULL;
	const char *p = strstr(cookie_hdr, "omsid=");
	if (!p) return NULL;
	char sid[33];
	size_t n = strspn(p + 6, "0123456789abcdef");
	if (n != 32) return NULL;
	memcpy(sid, p + 6, 32);
	sid[32] = 0;
	for (int i = 0; i < MAX_SESSIONS; i++)
		if (S[i].sid[0] && ct_eq(S[i].sid, sid)) {
			if (now - S[i].last > SESSION_IDLE_S) { memset(&S[i], 0, sizeof S[i]); return NULL; }
			S[i].last = now;
			return &S[i];
		}
	return NULL;
}

static struct session *session_new(double now)
{
	int slot = 0;
	for (int i = 0; i < MAX_SESSIONS; i++) {
		if (!S[i].sid[0]) { slot = i; break; }
		if (S[i].last < S[slot].last) slot = i;	/* evict the least recently used */
	}
	new_token(S[slot].sid);
	new_token(S[slot].csrf);
	S[slot].last = now;
	return &S[slot];
}

/* ---- HTTP --------------------------------------------------------------- */
struct req {
	char method[8], path[256], query[128];
	const char *host, *cookie, *csrf, *origin, *ctype;
	const char *body;
	size_t body_len;
};

struct client {
	int fd;
	char buf[HDR_MAX + BIG_BODY_MAX + 1];	/* BSS: only the pages a request fills are used */
	size_t len;
	double deadline;
	struct sb out;
	size_t outpos;
	int writing;
};
static struct client CL[MAX_CLIENTS];

static const char *reason(int code)
{
	switch (code) {
	case 200: return "OK"; case 400: return "Bad Request"; case 401: return "Unauthorized";
	case 403: return "Forbidden"; case 404: return "Not Found"; case 405: return "Method Not Allowed";
	case 408: return "Request Timeout"; case 409: return "Conflict"; case 413: return "Payload Too Large";
	case 415: return "Unsupported Media Type"; case 421: return "Misdirected Request"; case 429: return "Too Many Requests";
	case 501: return "Not Implemented"; case 502: return "Bad Gateway"; case 503: return "Service Unavailable"; case 504: return "Gateway Timeout";
	default: return "Internal Server Error";
	}
}

static void respond(struct client *c, int code, const char *ctype, const char *body, size_t len, const char *extra)
{
	sb_free(&c->out);
	sb_printf(&c->out, "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %zu\r\nConnection: close\r\n"
			   "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n"
			   "Referrer-Policy: no-referrer\r\nCross-Origin-Resource-Policy: same-origin\r\n",
		  code, reason(code), ctype, len);
	if (!strncmp(ctype, "text/html", 9))
		sb_printf(&c->out, "Content-Security-Policy: %s\r\nPermissions-Policy: microphone=(self), camera=(), geolocation=()\r\n", PAGE_CSP);
	if (extra) sb_puts(&c->out, extra);
	sb_puts(&c->out, "\r\n");
	sb_putn(&c->out, body, len);
	c->outpos = 0;
	c->writing = 1;
}

static void json_reply(struct client *c, int code, struct sb *b, const char *extra)
{
	if (b->oom) { respond(c, 500, "application/json", "{\"error\":\"out of memory\"}", 25, NULL); return; }
	respond(c, code, "application/json", b->s ? b->s : "{}", b->s ? b->len : 2, extra);
}

static void json_error(struct client *c, int code, const char *msg)
{
	struct sb b;
	sb_init(&b);
	sb_puts(&b, "{\"error\":");
	sb_jstr(&b, msg);
	sb_puts(&b, "}");
	json_reply(c, code, &b, NULL);
	sb_free(&b);
}

/* Host must name the unit; the port, if any, is ignored */
static int host_ok(const char *h)
{
	if (!h) return 0;
	char name[128];
	size_t n = strcspn(h, ":\r\n");
	if (h[0] == '[' || n >= sizeof name) return 0;
	memcpy(name, h, n);
	name[n] = 0;
	if (!strcasecmp(name, C.listen_ip) || !strcasecmp(name, "openp2000.local") || !strcasecmp(name, "openp2000")) return 1;
	if (C.mdns_name) { char m[96]; snprintf(m, sizeof m, "%s.local", C.mdns_name); if (!strcasecmp(name, m)) return 1; }
	for (int i = 0; i < C.nhosts; i++) if (!strcasecmp(name, C.hosts[i])) return 1;
	return 0;
}

/* Origin, when the browser sends one, must be http(s)://<the Host value> */
static int origin_ok(const char *origin, const char *host)
{
	if (!origin) return 1;
	size_t hl = strcspn(host, "\r\n"), ol = strcspn(origin, "\r\n");
	const char *o = origin;
	if (!strncmp(o, "http://", 7)) o += 7;
	else if (!strncmp(o, "https://", 8)) o += 8;
	else return 0;
	return (size_t)(origin + ol - o) == hl && !strncasecmp(o, host, hl);
}

static const char *hdr(const char *head, const char *name)
{
	size_t n = strlen(name);
	for (const char *p = strstr(head, "\r\n"); p; p = strstr(p, "\r\n")) {
		p += 2;
		if (!strncasecmp(p, name, n) && p[n] == ':') {
			p += n + 1;
			while (*p == ' ' || *p == '\t') p++;
			return p;
		}
		if (p[0] == '\r') break;
	}
	return NULL;
}

/* copy a header value (to CRLF) */
static void hdr_copy(const char *v, char *out, size_t cap)
{
	size_t n = v ? strcspn(v, "\r\n") : 0;
	if (n >= cap) n = cap - 1;
	if (v) memcpy(out, v, n);
	out[n] = 0;
}

static int query_int(const char *q, const char *key, int def)
{
	size_t kl = strlen(key);
	for (const char *p = q; p && *p;) {
		if (!strncmp(p, key, kl) && p[kl] == '=') return atoi(p + kl + 1);
		p = strchr(p, '&');
		if (p) p++;
	}
	return def;
}

/* ---- API ---------------------------------------------------------------- */
/* is there a test-signal program? the page greys its buttons without one */
static int tone_on(void) { return !access(g_tone_cmd, X_OK); }

static void api_info(struct client *c, struct session *s)
{
	struct sb b;
	sb_init(&b);
	sb_printf(&b, "{\"name\":\"OpenP2000\",\"version\":\"%s\",\"paired\":%s,\"write\":%s,\"tone\":%s", WEBUI_VERSION,
		  s ? "true" : "false", write_on() ? "true" : "false", tone_on() ? "true" : "false");
	if (s) { sb_puts(&b, ",\"csrf\":"); sb_jstr(&b, s->csrf); }
	sb_puts(&b, "}");
	json_reply(c, 200, &b, NULL);
	sb_free(&b);
}

static void api_pair(struct client *c, struct req *r, double now)
{
	if (now < pair_locked_until) {
		struct sb b;
		sb_init(&b);
		sb_printf(&b, "{\"error\":\"too many wrong codes\",\"retry_s\":%d}", (int)(pair_locked_until - now) + 1);
		json_reply(c, 429, &b, NULL);
		sb_free(&b);
		return;
	}
	char code[16] = "";
	const char *ve, *v = json_member(r->body, r->body + r->body_len, "code", &ve);
	if (!v || json_str(v, ve, code, sizeof code)) { json_error(c, 400, "expected {\"code\":\"123456\"}"); return; }
	if (!ct_eq(code, pair_code)) {
		pair_fail++;
		if (pair_fail >= 5) {
			/* 30 s, doubling per further failure, at most 15 min */
			int shift = pair_fail - 5 < 5 ? pair_fail - 5 : 5;
			pair_locked_until = now + (30 << shift);
		}
		json_error(c, 403, "wrong code");
		return;
	}
	pair_fail = 0;
	struct session *s = session_new(now);
	char extra[160];
	snprintf(extra, sizeof extra, "Set-Cookie: omsid=%s; Path=/; HttpOnly; SameSite=Strict; Max-Age=%d\r\n", s->sid, SESSION_IDLE_S);
	struct sb b;
	sb_init(&b);
	sb_puts(&b, "{\"paired\":true,\"csrf\":");
	sb_jstr(&b, s->csrf);
	sb_printf(&b, ",\"write\":%s,\"tone\":%s}", write_on() ? "true" : "false", tone_on() ? "true" : "false");
	json_reply(c, 200, &b, extra);
	sb_free(&b);
}

static void api_status(struct client *c, double now)
{
	struct sb b;
	char core_ver[64] = "";
	sb_init(&b);
	sb_puts(&b, "{");
	core_status(&b, now, core_ver, sizeof core_ver);
	sb_puts(&b, ",");
	status_system(&b, now, core_ver);
	sb_puts(&b, "}");
	json_reply(c, 200, &b, NULL);
	sb_free(&b);
}

static void api_dsp(struct client *c, const char *cmd, const char *const *args, const char *in, size_t in_len)
{
	struct sb b;
	sb_init(&b);
	int rc = dsp_run(&b, cmd, args, in, in_len);
	if (b.len) json_reply(c, rc ? rc : 200, &b, NULL);	/* the backend's own JSON, also for refusals */
	else json_error(c, rc, rc == 503 ? "backend not available" : rc == 504 ? "backend timed out" : "backend gave no valid answer");
	sb_free(&b);
}

static void api_dsp_test(struct client *c, struct req *r)
{
	const char *end = r->body + r->body_len, *ve, *v;
	char sig[16] = "";
	double level = -20, secs = 15;
	int record = 0;
	v = json_member(r->body, end, "signal", &ve);
	if (!v || json_str(v, ve, sig, sizeof sig)) { json_error(c, 400, "signal missing"); return; }
	if (strcmp(sig, "pink") && strcmp(sig, "sweep") && strcmp(sig, "lrsweep") && strcmp(sig, "stop")) {
		json_error(c, 400, "signal must be pink, sweep, lrsweep or stop");
		return;
	}
	/* record: the unit's microphone records the left/right sweep (GET /api/dsp/recording) */
	if ((v = json_member(r->body, end, "record", &ve))) {
		if (ve - v == 4 && !memcmp(v, "true", 4)) record = 1;
		else if (!(ve - v == 5 && !memcmp(v, "false", 5))) { json_error(c, 400, "record must be true or false"); return; }
		if (record && strcmp(sig, "lrsweep")) { json_error(c, 400, "record only with lrsweep"); return; }
	}
	if ((v = json_member(r->body, end, "level_dbfs", &ve)) && json_num(v, ve, &level)) { json_error(c, 400, "level_dbfs"); return; }
	if ((v = json_member(r->body, end, "seconds", &ve)) && json_num(v, ve, &secs)) { json_error(c, 400, "seconds"); return; }
	/* hard limits regardless of the backend's own: quiet and short */
	if (level > -10) level = -10;
	if (level < -50) level = -50;
	if (secs < 1) secs = 1;
	if (secs > 30) secs = 30;
	char lv[16], sv[16];
	snprintf(lv, sizeof lv, "%.0f", level);
	snprintf(sv, sizeof sv, "%.0f", secs);
	const char *args[] = { sig, "--level-dbfs", lv, "--seconds", sv, record ? "--record" : NULL, NULL };
	if (!tone_on()) { json_error(c, 503, "Test signal not available on this build"); return; }
	api_dsp(c, g_tone_cmd, args, NULL, 0);
}

/* the last --record measurement, written by openp2000-testsignal into its run
 * directory (the same environment variable, else /run); 404 until complete */
static void api_dsp_recording(struct client *c)
{
	const char *run = getenv("OPENP2000_TESTSIGNAL_RUN");
	char path[300];
	snprintf(path, sizeof path, "%s/openp2000-testsignal.wav", run ? run : "/run");
	int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
	struct stat st;
	if (fd < 0) { json_error(c, 404, "no recording yet"); return; }
	if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size < 44 || st.st_size > (1 << 20)) {
		close(fd);
		json_error(c, 500, "the recording is not usable");
		return;
	}
	char *buf = malloc(st.st_size);
	ssize_t n = buf ? read(fd, buf, st.st_size) : -1;
	close(fd);
	if (n != st.st_size) json_error(c, 500, "the recording could not be read");
	else respond(c, 200, "audio/wav", buf, n, NULL);
	free(buf);
}

static void route(struct client *c, struct req *r, double now)
{
	if (!host_ok(r->host)) { json_error(c, 421, "unknown host name"); return; }
	int get = !strcmp(r->method, "GET"), post = !strcmp(r->method, "POST");
	if (get && (!strcmp(r->path, "/") || !strcmp(r->path, "/index.html"))) {
		respond(c, 200, "text/html; charset=utf-8", (const char *)page_html, page_html_len, NULL);
		return;
	}
	if (strncmp(r->path, "/api/", 5)) { json_error(c, 404, "not found"); return; }
	char cookie[128], csrf[48];
	hdr_copy(r->cookie, cookie, sizeof cookie);
	hdr_copy(r->csrf, csrf, sizeof csrf);
	struct session *s = session_find(cookie, now);

	if (post) {
		/* every POST: JSON body (no simple-form CSRF), Origin matching the Host */
		if (!r->ctype || strncasecmp(r->ctype, "application/json", 16)) { json_error(c, 415, "JSON body required"); return; }
		if (!origin_ok(r->origin, r->host)) { json_error(c, 403, "cross-origin request"); return; }
		if (!json_is_object(r->body ? r->body : "", r->body_len)) { json_error(c, 400, "body is not a JSON object"); return; }
	}
	if (get && !strcmp(r->path, "/api/info")) { api_info(c, s); return; }
	if (post && !strcmp(r->path, "/api/pair")) { api_pair(c, r, now); return; }
	if (!s) { json_error(c, 401, "pair first"); return; }
	if (post && !ct_eq(csrf, s->csrf)) { json_error(c, 403, "missing or wrong CSRF token"); return; }

	if (get && !strcmp(r->path, "/api/status")) { api_status(c, now); return; }
	if (get && !strcmp(r->path, "/api/logs")) {
		struct sb b; sb_init(&b); status_log_list(&b); json_reply(c, 200, &b, NULL); sb_free(&b); return;
	}
	if (get && !strncmp(r->path, "/api/logs/", 10)) {
		struct sb b; sb_init(&b);
		if (status_log(&b, r->path + 10, query_int(r->query, "lines", 200))) json_error(c, 404, "no such log");
		else json_reply(c, 200, &b, NULL);
		sb_free(&b);
		return;
	}
	/* the Wi-Fi country (research/wifi-country-20261212.md): a file in the root for the next
	 * start, nothing sent to the radio or the MCU. A paired session and the CSRF token are
	 * enough (the pairing code is on the unit's screen); the DSP write switch does not apply. */
	if (get && !strcmp(r->path, "/api/wifi-country")) {
		struct sb b; sb_init(&b); wifi_country_get(&b); json_reply(c, 200, &b, NULL); sb_free(&b); return;
	}
	if (post && !strcmp(r->path, "/api/wifi-country")) {
		char cc[8] = "", err[96] = "";
		const char *ve, *v = json_member(r->body, r->body + r->body_len, "country", &ve);
		if (!v || json_str(v, ve, cc, sizeof cc)) { json_error(c, 400, "expected {\"country\":\"XX\"}"); return; }
		int rc = wifi_country_set(cc, err, sizeof err);
		if (rc != 200) { json_error(c, rc, err); return; }
		struct sb b; sb_init(&b); wifi_country_get(&b); json_reply(c, 200, &b, NULL); sb_free(&b); return;
	}
	/* CarPlay's driving side and the button back to the car (research/carplay-hand-and-button-20261216.md):
	 * files in the root for the next start, as the Wi-Fi country; nothing sent to the phone or the MCU */
	if (get && !strcmp(r->path, "/api/driving-side")) {
		struct sb b; sb_init(&b); driving_side_get(&b); json_reply(c, 200, &b, NULL); sb_free(&b); return;
	}
	if (post && !strcmp(r->path, "/api/driving-side")) {
		char side[16] = "", err[96] = "";
		const char *ve, *v = json_member(r->body, r->body + r->body_len, "side", &ve);
		if (!v || json_str(v, ve, side, sizeof side)) { json_error(c, 400, "expected {\"side\":\"lhd\"|\"rhd\"|\"default\"}"); return; }
		int rc = driving_side_set(side, err, sizeof err);
		if (rc != 200) { json_error(c, rc, err); return; }
		struct sb b; sb_init(&b); driving_side_get(&b); json_reply(c, 200, &b, NULL); sb_free(&b); return;
	}
	if (get && !strcmp(r->path, "/api/carplay-brand")) {
		struct sb b; sb_init(&b); carplay_button_get(&b); json_reply(c, 200, &b, NULL); sb_free(&b); return;
	}
	if (post && !strcmp(r->path, "/api/carplay-brand")) {
		char err[200] = "";
		int rc = carplay_button_set(r->body, r->body_len, err, sizeof err);
		if (rc != 200) { json_error(c, rc, err); return; }
		struct sb b; sb_init(&b); carplay_button_get(&b); json_reply(c, 200, &b, NULL); sb_free(&b); return;
	}
	if (get && !strcmp(r->path, "/api/dsp")) { const char *a[] = { "get", NULL }; api_dsp(c, g_dsp_cmd, a, NULL, 0); return; }
	if (get && !strcmp(r->path, "/api/dsp/recording")) { api_dsp_recording(c); return; }
	if (post && !strcmp(r->path, "/api/logout")) {
		memset(s, 0, sizeof *s);
		respond(c, 200, "application/json", "{}", 2, "Set-Cookie: omsid=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0\r\n");
		return;
	}
	if (post && !strncmp(r->path, "/api/dsp/", 9)) {
		if (!write_on()) { json_error(c, 403, "write actions are off on this unit (see the README: write switch)"); return; }
		const char *op = r->path + 9;
		/* set: the body goes to openp2000-dsp's stdin as it is ({"eq":..,"apply":..,"save":..}
		 * or {"bands":[{"index":..}]}); the tool validates every field before any I/O */
		if (!strcmp(op, "eq")) { const char *a[] = { "set", NULL }; api_dsp(c, g_dsp_cmd, a, r->body, r->body_len); return; }
		if (!strcmp(op, "save")) { const char *a[] = { "save", NULL }; api_dsp(c, g_dsp_cmd, a, NULL, 0); return; }
		if (!strcmp(op, "reset")) { const char *a[] = { "reset", "--apply", NULL }; api_dsp(c, g_dsp_cmd, a, NULL, 0); return; }
		if (!strcmp(op, "test")) { api_dsp_test(c, r); return; }
	}
	if (get || post) json_error(c, 404, "not found");
	else json_error(c, 405, "method not allowed");
}

/* parse once the header (and body) are complete; 0 = need more, 1 = handled */
static int try_request(struct client *c, double now)
{
	c->buf[c->len] = 0;
	char *eoh = strstr(c->buf, "\r\n\r\n");
	if (!eoh) {
		if (c->len >= HDR_MAX) { json_error(c, 413, "header too large"); return 1; }
		return 0;
	}
	size_t hlen = eoh + 4 - c->buf;
	if (hlen > HDR_MAX) { json_error(c, 413, "header too large"); return 1; }
	struct req r;
	memset(&r, 0, sizeof r);
	char target[400];
	if (sscanf(c->buf, "%7s %399s HTTP/1.%*c", r.method, target) != 2) { json_error(c, 400, "bad request line"); return 1; }
	char *q = strchr(target, '?');
	if (q) { *q = 0; snprintf(r.query, sizeof r.query, "%s", q + 1); }
	if (strlen(target) >= sizeof r.path || target[0] != '/' || strstr(target, "..") || strchr(target, '%')) {
		json_error(c, 400, "bad path");
		return 1;
	}
	strcpy(r.path, target);
	*eoh = 0;	/* header lookups stop here */
	r.host = hdr(c->buf, "Host");
	r.cookie = hdr(c->buf, "Cookie");
	r.csrf = hdr(c->buf, "X-CSRF-Token");
	r.origin = hdr(c->buf, "Origin");
	r.ctype = hdr(c->buf, "Content-Type");
	const char *cl = hdr(c->buf, "Content-Length");
	if (hdr(c->buf, "Transfer-Encoding")) { json_error(c, 400, "chunked bodies not accepted"); return 1; }
	long blen = cl ? strtol(cl, NULL, 10) : 0;
	long bmax = !strcmp(r.method, "POST") && !strcmp(r.path, "/api/carplay-brand") ? BIG_BODY_MAX : BODY_MAX;
	if (blen < 0 || blen > bmax) { json_error(c, 413, "body too large"); return 1; }
	if (c->len < hlen + (size_t)blen) { *eoh = '\r'; return 0; }
	r.body = c->buf + hlen;
	r.body_len = blen;
	c->buf[hlen + blen] = 0;
	/* a copy of Host: route() compares it after other parsing */
	char host[128];
	hdr_copy(r.host, host, sizeof host);
	r.host = r.host ? host : NULL;
	route(c, &r, now);
	return 1;
}

static void client_close(struct client *c)
{
	if (c->fd >= 0) close(c->fd);
	sb_free(&c->out);
	c->fd = -1;
	c->len = 0;
	c->writing = 0;
}

/* ---- main --------------------------------------------------------------- */
static int open_listener(void)
{
	int fd = socket(AF_INET, SOCK_STREAM, 0);
	if (fd < 0) return -1;
	int on = 1;
	setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
	struct sockaddr_in sa = { .sin_family = AF_INET, .sin_port = htons(C.listen_port) };
	if (inet_pton(AF_INET, C.listen_ip, &sa.sin_addr) != 1 || bind(fd, (struct sockaddr *)&sa, sizeof sa) || listen(fd, 8)) {
		close(fd);
		return -1;
	}
	fcntl(fd, F_SETFL, O_NONBLOCK);
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	return fd;
}

static void lower_priority(void)
{
	if (!C.idle) return;
#ifdef SCHED_IDLE
	/* below every nice level: runs only when the CPU would otherwise idle */
	struct sched_param sp = { 0 };
	if (sched_setscheduler(0, SCHED_IDLE, &sp)) fprintf(stderr, "openp2000-webui: SCHED_IDLE: %s\n", strerror(errno));
#endif
	if (setpriority(PRIO_PROCESS, 0, 19)) {}
	/* a ceiling on our own memory; the page and buffers need well under 1 MiB. The soft limit
	 * only: openp2000-testsignal, our child, lifts it again for the player */
	struct rlimit rl;
	if (!getrlimit(RLIMIT_DATA, &rl)) {
		rl.rlim_cur = 8 << 20;
		setrlimit(RLIMIT_DATA, &rl);
	}
}

static void usage(void)
{
	fprintf(stderr, "usage: openp2000-webui [--listen IP:PORT] [--prefix DIR] [--root PATH] [--core-sock PATH] [--dsp CMD] [--tone CMD]\n"
			"         [--pair-file PATH] [--write | --write-file PATH] [--mdns NAME --mdns-if IFACE [--mdns-port N]] [--host NAME]... [--no-idle]\n");
	exit(2);
}

int main(int argc, char **argv)
{
	for (int i = 1; i < argc; i++) {
		const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
#define ARG(name) (!strcmp(a, name) && v && (i++, 1))
		if (ARG("--listen")) {
			const char *colon = strrchr(v, ':');
			if (!colon || colon - v >= (long)sizeof C.listen_ip) usage();
			memcpy(C.listen_ip, v, colon - v);
			C.listen_ip[colon - v] = 0;
			C.listen_port = atoi(colon + 1);
		} else if (ARG("--prefix")) g_prefix = v;
		else if (ARG("--root")) g_root = v;
		else if (ARG("--core-sock")) g_core_sock = v;
		else if (ARG("--dsp")) g_dsp_cmd = v;
		else if (ARG("--tone")) g_tone_cmd = v;
		else if (ARG("--pair-file")) C.pair_file = v;
		else if (ARG("--mdns")) C.mdns_name = v;
		else if (ARG("--mdns-if")) C.mdns_if = v;
		else if (ARG("--mdns-port")) C.mdns_port = atoi(v);
		else if (ARG("--pair-code")) C.fixed_code = v;
		else if (ARG("--host")) { if (C.nhosts < MAX_HOSTS) C.hosts[C.nhosts++] = v; }
		else if (ARG("--write-file")) C.write_file = v;
		else if (!strcmp(a, "--write")) C.write = 1;
		else if (!strcmp(a, "--no-idle")) C.idle = 0;
		else usage();
	}
	signal(SIGPIPE, SIG_IGN);
	signal(SIGCHLD, SIG_DFL);
	if (rand_open()) { fprintf(stderr, "openp2000-webui: /dev/urandom: %s\n", strerror(errno)); return 1; }
	lower_priority();
	new_pair_code();
	for (int i = 0; i < MAX_CLIENTS; i++) CL[i].fd = -1;

	int mfd = -1;
	if (C.mdns_name && C.mdns_if) {
		mfd = mdns_open(C.mdns_name, C.mdns_if, C.mdns_port);
		if (mfd < 0) fprintf(stderr, "openp2000-webui: mdns socket: %s (continuing without)\n", strerror(errno));
	}
	int lfd = -1;
	double next_bind = 0, next_tick = 0;
	int said = 0;
	for (;;) {
		double now = mono_now();
		/* the access point's address may appear late (hostapd, ifconfig): retry */
		if (lfd < 0 && now >= next_bind) {
			lfd = open_listener();
			if (lfd >= 0) fprintf(stderr, "openp2000-webui: listening on %s:%d (write actions %s)\n", C.listen_ip, C.listen_port, write_on() ? "on" : "off");
			else if (!said++) fprintf(stderr, "openp2000-webui: cannot listen on %s:%d yet (%s); retrying every 5 s\n", C.listen_ip, C.listen_port, strerror(errno));
			next_bind = now + 5;
		}
		if (mfd >= 0 && now >= next_tick) { mdns_tick(now); next_tick = now + 1; }

		struct pollfd pf[MAX_CLIENTS + 2];
		int np = 0, li = -1, mi = -1, active = 0;
		for (int i = 0; i < MAX_CLIENTS; i++) if (CL[i].fd >= 0) active++;
		if (lfd >= 0 && active < MAX_CLIENTS) { li = np; pf[np++] = (struct pollfd){ lfd, POLLIN, 0 }; }
		if (mfd >= 0) { mi = np; pf[np++] = (struct pollfd){ mfd, POLLIN, 0 }; }
		int map[MAX_CLIENTS];
		for (int i = 0; i < MAX_CLIENTS; i++) {
			map[i] = -1;
			if (CL[i].fd < 0) continue;
			map[i] = np;
			pf[np++] = (struct pollfd){ CL[i].fd, CL[i].writing ? POLLOUT : POLLIN, 0 };
		}
		/* idle: wake only for the bind retry / mDNS tick; no clients means no timeouts */
		int timeout = (lfd < 0 || mfd >= 0) ? 1000 : active ? 500 : -1;
		int r = poll(pf, np, timeout);
		if (r < 0 && errno != EINTR) { perror("poll"); return 1; }
		now = mono_now();
		if (mi >= 0 && (pf[mi].revents & POLLIN)) mdns_input();
		if (li >= 0 && (pf[li].revents & POLLIN)) {
			for (int i = 0; i < MAX_CLIENTS; i++) {
				if (CL[i].fd >= 0) continue;
				int fd = accept(lfd, NULL, NULL);
				if (fd < 0) break;
				fcntl(fd, F_SETFL, O_NONBLOCK);
				fcntl(fd, F_SETFD, FD_CLOEXEC);
				CL[i].fd = fd;
				CL[i].len = 0;
				CL[i].writing = 0;
				CL[i].deadline = now + REQ_DEADLINE_S;
				sb_init(&CL[i].out);
			}
		}
		for (int i = 0; i < MAX_CLIENTS; i++) {
			struct client *c = &CL[i];
			if (c->fd < 0) continue;
			short re = map[i] >= 0 ? pf[map[i]].revents : 0;
			if (!c->writing && (re & (POLLIN | POLLHUP | POLLERR))) {
				ssize_t got = read(c->fd, c->buf + c->len, HDR_MAX + BIG_BODY_MAX - c->len);
				if (got <= 0) { if (got == 0 || (errno != EAGAIN && errno != EINTR)) { client_close(c); continue; } }
				else {
					c->len += got;
					if (!try_request(c, now) && c->len >= HDR_MAX + BIG_BODY_MAX) json_error(c, 413, "request too large");
				}
			}
			if (c->writing && c->out.s) {
				ssize_t w = write(c->fd, c->out.s + c->outpos, c->out.len - c->outpos);
				if (w > 0) c->outpos += w;
				if ((w < 0 && errno != EAGAIN && errno != EINTR) || c->outpos >= c->out.len) { client_close(c); continue; }
			}
			if (now > c->deadline) {
				if (!c->writing) { json_error(c, 408, "request timeout"); c->deadline = now + 2; }
				else client_close(c);
			}
		}
	}
}
