/* openp2000-webui: CarPlay state from livi-core's state socket.
 * Protocol (livi-core-proto): frames are a 4-byte little-endian length and a
 * JSON body; the client's first frame is {"type":"hello","protocol":11,
 * "client":...}; core answers {"type":"welcome","version",...,"state":{...}}
 * or {"type":"refused","reason"}. Core accepts only clients of its own uid.
 * We connect only while someone looks at the page (status requests), keep the
 * answer for CACHE_S, read only the welcome and close: no patch stream, no
 * actions, nothing is ever sent but the hello.
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
#include "status.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define CORE_PROTOCOL 11
#define CACHE_S 3.0
#define BUDGET_MS 800
#define MAX_WELCOME (1 << 20)

const char *g_core_sock = "/newroot/run/user/0/livi/core.sock";

static struct sb cache;
static double cache_at = -100;
static char cache_ver[64];

static int wait_fd(int fd, short ev, double deadline)
{
	for (;;) {
		int ms = (int)((deadline - mono_now()) * 1000);
		if (ms <= 0) return -1;
		struct pollfd p = { fd, ev, 0 };
		int r = poll(&p, 1, ms);
		if (r > 0) return 0;
		if (r < 0 && errno == EINTR) continue;
		return -1;
	}
}

static int read_full(int fd, void *buf, size_t n, double deadline)
{
	size_t got = 0;
	while (got < n) {
		ssize_t r = read(fd, (char *)buf + got, n - got);
		if (r > 0) { got += r; continue; }
		if (r == 0) return -1;
		if (errno == EINTR) continue;
		if (errno != EAGAIN || wait_fd(fd, POLLIN, deadline)) return -1;
	}
	return 0;
}

static void put_member(struct sb *o, const char *state, const char *end, const char *key, const char *as, size_t cap)
{
	const char *ve, *v = json_member(state, end, key, &ve);
	sb_printf(o, ",\"%s\":", as);
	if (v && (size_t)(ve - v) <= cap) sb_putn(o, v, ve - v);
	else sb_puts(o, "null");
}

static void query(struct sb *o, char *ver, size_t vcap)
{
	char path[512];
	struct sockaddr_un sa = { .sun_family = AF_UNIX };
	snprintf(path, sizeof path, "%s", g_core_sock);	/* not under --prefix: AF_UNIX paths are short */
	if (strlen(path) >= sizeof sa.sun_path) { sb_puts(o, "{\"reachable\":false,\"error\":\"socket path too long\"}"); return; }
	strcpy(sa.sun_path, path);
	double deadline = mono_now() + BUDGET_MS / 1000.0;
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);
	if (fd < 0) { sb_puts(o, "{\"reachable\":false,\"error\":\"socket\"}"); return; }
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	fcntl(fd, F_SETFL, O_NONBLOCK);
	if (connect(fd, (struct sockaddr *)&sa, sizeof sa) && errno != EINPROGRESS) {
		close(fd);
		sb_puts(o, "{\"reachable\":false,\"error\":\"livi-core is not running\"}");
		return;
	}
	char hello[128];
	int hl = snprintf(hello + 4, sizeof hello - 4, "{\"type\":\"hello\",\"protocol\":%d,\"client\":\"openp2000-webui\"}", CORE_PROTOCOL);
	hello[0] = hl; hello[1] = hl >> 8; hello[2] = 0; hello[3] = 0;
	if (wait_fd(fd, POLLOUT, deadline) || write(fd, hello, hl + 4) != hl + 4) {
		close(fd);
		sb_puts(o, "{\"reachable\":false,\"error\":\"cannot send hello\"}");
		return;
	}
	unsigned char lb[4];
	char *body = NULL;
	uint32_t len = 0;
	if (read_full(fd, lb, 4, deadline) == 0) {
		len = lb[0] | lb[1] << 8 | lb[2] << 16 | (uint32_t)lb[3] << 24;
		if (len > 0 && len <= MAX_WELCOME && (body = malloc(len))) {
			if (read_full(fd, body, len, deadline)) { free(body); body = NULL; }
		}
	}
	close(fd);
	if (!body) { sb_puts(o, "{\"reachable\":false,\"error\":\"no welcome within the time budget\"}"); return; }
	const char *end = body + len, *ve, *v;
	char type[32] = "";
	v = json_member(body, end, "type", &ve);
	json_str(v, ve, type, sizeof type);
	if (strcmp(type, "welcome")) {
		char reason[160] = "";
		v = json_member(body, end, "reason", &ve);
		json_str(v, ve, reason, sizeof reason);
		sb_puts(o, "{\"reachable\":true,\"refused\":");
		sb_jstr(o, reason[0] ? reason : type);
		sb_puts(o, "}");
		free(body);
		return;
	}
	v = json_member(body, end, "version", &ve);
	if (json_str(v, ve, ver, vcap)) ver[0] = 0;
	const char *se, *state = json_member(body, end, "state", &se);
	sb_puts(o, "{\"reachable\":true,\"version\":");
	sb_jstr(o, ver);
	if (state) {
		/* the members the page shows; the rest (config, telemetry) stays out */
		put_member(o, state, se, "sessions", "sessions", 4096);
		put_member(o, state, se, "front", "front", 1024);
		/* now playing without the artwork (a data URL can be large) */
		const char *ne, *np = json_member(state, se, "nowPlaying", &ne);
		sb_puts(o, ",\"now_playing\":");
		if (np && *np == '{') {
			static const char *const keys[] = { "title", "artist", "album", "app", "playing", "durationMs", "elapsedMs" };
			int first = 1;
			sb_puts(o, "{");
			for (size_t i = 0; i < sizeof keys / sizeof *keys; i++) {
				const char *ke, *kv = json_member(np, ne, keys[i], &ke);
				if (!kv || ke - kv > 1024) continue;
				sb_printf(o, "%s\"%s\":", first ? "" : ",", keys[i]);
				sb_putn(o, kv, ke - kv);
				first = 0;
			}
			sb_puts(o, "}");
		} else
			sb_puts(o, "null");
		put_member(o, state, se, "devices", "devices", 16384);
		put_member(o, state, se, "mfi", "mfi", 2048);
	}
	sb_puts(o, "}");
	free(body);
}

void core_status(struct sb *o, double now, char *version, size_t vcap)
{
	if (now - cache_at >= CACHE_S || cache.oom || !cache.s) {
		sb_free(&cache);
		cache_ver[0] = 0;
		query(&cache, cache_ver, sizeof cache_ver);
		cache_at = now;
	}
	sb_puts(o, "\"carplay\":");
	sb_putn(o, cache.s ? cache.s : "null", cache.s ? cache.len : 4);
	snprintf(version, vcap, "%s", cache_ver);
}
