/* openp2000-webui: the Wi-Fi country setting (research/wifi-country-20261212.md).
 *
 * The in-car table is the initramfs's /lib/p2000/wifi-country.tab (install/
 * wifi-country.tab; the server runs outside the root, so it sees it). The owner's
 * choice is one line "country=XX" (00 = not set) in the root's
 * /var/lib/openp2000/wifi-country.conf, kept in the NAND state by p2000-state
 * flash-sync (NAND_STATE_COPY); the flash carry reads it at the next start. What
 * runs now is /run/p2000-ap.info (flash-carry.sh fc_ap_apply). Rows are checked
 * exactly as flash-carry.sh fc_row does, so the page never offers a country the
 * unit would refuse. Nothing here touches the radio or hostapd.
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
#include "status.h"
#include "util.h"
#include "wifi.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define TAB_PATH "/lib/p2000/wifi-country.tab"
#define SET_DIR "/var/lib/openp2000"
#define SET_PATH "/var/lib/openp2000/wifi-country.conf"
#define INFO_PATH "/run/p2000-ap.info"
#define TAB_MAX 32768
#define ROWS_MAX 96

struct row { char cc[3], name[48], band[4], note[200]; int chan; };

static int row_ok(const char *band, int chan, const char *cap)
{
	if (strcmp(cap, "-")) return 0;	/* rtw88 cannot hold a power cap: no capped row is usable */
	if (!strcmp(band, "2.4")) return chan == 1 || chan == 6 || chan == 11;
	if (!strcmp(band, "5")) return chan == 36;
	return 0;
}

static int cc_ok(const char *s)
{
	return (s[0] == '0' && s[1] == '0' && !s[2]) ||
	       (s[0] >= 'A' && s[0] <= 'Z' && s[1] >= 'A' && s[1] <= 'Z' && !s[2]);
}

/* the usable rows of the table, in file order; returns the count (0: no table) */
static int load(struct row *rows, int max)
{
	char path[512], *buf = malloc(TAB_MAX);
	int n = 0;
	if (!buf) return 0;
	if (read_file(P(path, sizeof path, TAB_PATH), buf, TAB_MAX) <= 0) { free(buf); return 0; }
	for (char *line = buf, *next; line && *line && n < max; line = next) {
		next = strchr(line, '\n');
		if (next) *next++ = 0;
		while (*line == ' ' || *line == '\t') line++;
		if (!*line || *line == '#') continue;
		char *f[7];
		int k = 0;
		for (char *p = line; k < 7; k++) {
			f[k] = p;
			p = strchr(p, '|');
			if (!p) { k++; break; }
			*p++ = 0;
		}
		if (k < 7) continue;
		char *end;
		long chan = strtol(f[3], &end, 10);
		if (*end || strlen(f[0]) != 2 || !cc_ok(f[0]) || !row_ok(f[2], (int)chan, f[4])) continue;
		struct row *r = &rows[n];
		snprintf(r->cc, sizeof r->cc, "%s", f[0]);
		snprintf(r->name, sizeof r->name, "%s", f[1]);
		snprintf(r->band, sizeof r->band, "%s", f[2]);
		snprintf(r->note, sizeof r->note, "%s", f[5]);
		r->chan = (int)chan;
		int dup = 0;
		for (int i = 0; i < n; i++) dup |= !strcmp(rows[i].cc, r->cc);
		if (!dup) n++;	/* the first row of a code counts, as in flash-carry.sh */
	}
	free(buf);
	return n;
}

/* "key=value" lines of a small file: the value of key, or "" */
static void file_val(const char *path, const char *key, char *out, size_t cap)
{
	char buf[512];
	size_t kl = strlen(key);
	out[0] = 0;
	if (read_file(path, buf, sizeof buf) <= 0) return;
	for (char *l = buf; l && *l; l = strchr(l, '\n') ? strchr(l, '\n') + 1 : NULL) {
		if (!strncmp(l, key, kl) && l[kl] == '=') {
			size_t n = strcspn(l + kl + 1, "\r\n");
			if (n >= cap) n = cap - 1;
			memcpy(out, l + kl + 1, n);
			out[n] = 0;
			return;
		}
	}
}

static void setting_path(char *buf, size_t n, const char *p) { snprintf(buf, n, "%s%s%s", g_prefix, g_root, p); }

/* the saved choice as flash-carry.sh fc_country reads it: "00" unless a usable code */
static void saved(char out[3])
{
	char path[512], v[16];
	struct stat st;
	setting_path(path, sizeof path, SET_PATH);
	strcpy(out, "00");
	if (lstat(path, &st) || !S_ISREG(st.st_mode) || st.st_size > 256) return;
	file_val(path, "country", v, sizeof v);
	if (strlen(v) == 2 && cc_ok(v)) strcpy(out, v);
}

static void jrow(struct sb *b, const struct row *r)
{
	sb_puts(b, "{\"cc\":");
	sb_jstr(b, r->cc);
	sb_puts(b, ",\"name\":");
	sb_jstr(b, r->name);
	sb_puts(b, ",\"band\":");
	sb_jstr(b, r->band);
	sb_printf(b, ",\"channel\":%d,\"width_mhz\":20,\"cap_dbm\":null,\"country_code\":%s,\"note\":", r->chan,
		  strcmp(r->cc, "00") ? "true" : "false");
	sb_jstr(b, r->note);
	sb_puts(b, "}");
}

void wifi_country_get(struct sb *b)
{
	struct row *rows = calloc(ROWS_MAX, sizeof *rows);
	int n = rows ? load(rows, ROWS_MAX) : 0;
	char cc[3], path[512], rc[16], rb[16], rch[16];
	saved(cc);
	/* a saved code without a usable row runs as 00: say so */
	int found = 0, have00 = 0;
	for (int i = 0; i < n; i++) { found |= !strcmp(rows[i].cc, cc); have00 |= !strcmp(rows[i].cc, "00"); }
	sb_printf(b, "{\"available\":%s,\"saved\":", n && have00 ? "true" : "false");
	sb_jstr(b, cc);
	sb_printf(b, ",\"effective\":");
	sb_jstr(b, found ? cc : "00");
	file_val(P(path, sizeof path, INFO_PATH), "country", rc, sizeof rc);
	file_val(path, "band", rb, sizeof rb);
	file_val(path, "channel", rch, sizeof rch);
	if (cc_ok(rc) && (!strcmp(rb, "2.4") || !strcmp(rb, "5")) && atoi(rch) > 0) {
		sb_puts(b, ",\"running\":{\"country\":");
		sb_jstr(b, rc);
		sb_puts(b, ",\"band\":");
		sb_jstr(b, rb);
		sb_printf(b, ",\"channel\":%d}", atoi(rch));
		sb_printf(b, ",\"pending\":%s", strcmp(rc, found ? cc : "00") ? "true" : "false");
	} else
		sb_puts(b, ",\"running\":null,\"pending\":false");
	sb_puts(b, ",\"countries\":[");
	for (int i = 0; i < n; i++) {
		if (i) sb_puts(b, ",");
		jrow(b, &rows[i]);
	}
	sb_puts(b, "]}");
	free(rows);
}

int wifi_country_set(const char *cc, char *err, size_t errcap)
{
	struct row *rows = calloc(ROWS_MAX, sizeof *rows);
	int n = rows ? load(rows, ROWS_MAX) : 0, found = 0;
	for (int i = 0; i < n; i++) found |= !strcmp(rows[i].cc, cc);
	free(rows);
	if (!n) { snprintf(err, errcap, "the in-car table is not on this unit"); return 503; }
	if (strlen(cc) != 2 || !cc_ok(cc) || !found) { snprintf(err, errcap, "not a country of the in-car table"); return 400; }
	char dir[512], path[512], tmp[540];
	setting_path(dir, sizeof dir, SET_DIR);
	setting_path(path, sizeof path, SET_PATH);
	snprintf(tmp, sizeof tmp, "%s.new", path);
	/* the root's /var/lib exists in every image; only the last directory is made here */
	if (mkdir(dir, 0755) && errno != EEXIST) { snprintf(err, errcap, "cannot create %s", SET_DIR); return 500; }
	unlink(tmp);
	int fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
	if (fd < 0) { snprintf(err, errcap, "cannot write the setting"); return 500; }
	char line[16];
	int len = snprintf(line, sizeof line, "country=%s\n", cc);
	int ok = write(fd, line, len) == len && fsync(fd) == 0;
	ok = close(fd) == 0 && ok;
	if (!ok || rename(tmp, path)) { unlink(tmp); snprintf(err, errcap, "cannot write the setting"); return 500; }
	return 200;
}
