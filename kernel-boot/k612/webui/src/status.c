/* openp2000-webui: unit data, read-only, from /proc, /sys, logs and the root's files.
 * Every path goes through P() so the host tests run against a mock tree.
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman */
#include "status.h"
#include "util.h"
#include <ctype.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/statvfs.h>
#include <unistd.h>

const char *g_root = "/newroot";	/* the OpenP2000 root as seen from outside it */

static const char *R(char *buf, size_t n, const char *path)
{
	snprintf(buf, n, "%s%s%s", g_prefix, g_root, path);
	return buf;
}

/* ---- logs -------------------------------------------------------------- */
struct logdef { const char *name, *path; int in_root; const char *what; };
static const struct logdef LOGS[] = {
	{ "autostart", "/run/p2000-autostart.status", 0, "start-up steps" },
	{ "kernel", "/dev/kmsg", 0, "kernel messages" },
	{ "net", "/var/log/net.log", 0, "Wi-Fi access point and SSH bring-up" },
	{ "mcu", "/var/log/mcu.log", 0, "MCU listener" },
	{ "hostapd", "/var/log/hostapd.log", 0, "access point daemon" },
	{ "dropbear", "/var/log/dropbear.log", 0, "SSH server" },
	{ "ui", "/tmp/openp2000-ui/log", 0, "OpenP2000 UI" },
	{ "core", "/tmp/livi-core.log", 1, "livi-core (CarPlay)" },
	{ "keys", "/tmp/openp2000-keys.log", 1, "key bridge" },
	{ "webui", "/run/openp2000-webui.log", 0, "this web server" },
};

void status_log_list(struct sb *o)
{
	sb_puts(o, "{\"logs\":[");
	for (size_t i = 0; i < sizeof LOGS / sizeof *LOGS; i++)
		sb_printf(o, "%s{\"name\":\"%s\",\"what\":\"%s\"}", i ? "," : "", LOGS[i].name, LOGS[i].what);
	sb_puts(o, "]}");
}

/* a line that might carry a secret is never served, even after masking */
static int secret_line(const char *s, size_t n)
{
	static const char *const words[] = { "passphrase", "psk", "password", "passwd", "secret", "private",
					     "seed", "credential", "authorized_keys", "wpa_key", "pmk" };
	char low[512];
	size_t m = n < sizeof low - 1 ? n : sizeof low - 1;
	for (size_t i = 0; i < m; i++) low[i] = tolower((unsigned char)s[i]);
	low[m] = 0;
	for (size_t i = 0; i < sizeof words / sizeof *words; i++)
		if (strstr(low, words[i])) return 1;
	return 0;
}

/* mask MAC addresses to their last two bytes (as openp2000-carplay logs does) */
static void mask_macs(char *s, size_t n)
{
	for (size_t i = 0; i + 17 <= n; i++) {
		int ok = 1;
		for (int k = 0; k < 17 && ok; k++)
			ok = (k % 3 == 2) ? s[i + k] == ':' : isxdigit((unsigned char)s[i + k]);
		if (ok) { for (int k = 0; k < 11; k++) if (k % 3 != 2) s[i + k] = 'x'; i += 16; }
	}
}

/* kmsg records are "pri,seq,usec,flags;text\n"; keep "[sec.usec] text" */
static size_t kmsg_line(const char *s, size_t n, char *out, size_t cap)
{
	const char *semi = memchr(s, ';', n);
	if (!semi || !isdigit((unsigned char)s[0])) { size_t m = n < cap ? n : cap; memcpy(out, s, m); return m; }
	unsigned long long us = 0;
	const char *c = memchr(s, ',', semi - s);
	if (c) { c = memchr(c + 1, ',', semi - c - 1); if (c) us = strtoull(c + 1, NULL, 10); }
	size_t rest = n - (semi + 1 - s);
	int h = snprintf(out, cap, "[%5llu.%06llu] ", us / 1000000, us % 1000000);
	if (h < 0 || (size_t)h >= cap) return 0;
	if (rest > cap - h) rest = cap - h;
	memcpy(out + h, semi + 1, rest);
	return h + rest;
}

int status_log(struct sb *o, const char *name, int lines)
{
	const struct logdef *d = NULL;
	for (size_t i = 0; i < sizeof LOGS / sizeof *LOGS; i++)
		if (!strcmp(LOGS[i].name, name)) d = &LOGS[i];
	if (!d) return -1;
	if (lines <= 0) lines = 200;
	if (lines > 1000) lines = 1000;
	char path[512];
	size_t len;
	char *buf = read_tail(d->in_root ? R(path, sizeof path, d->path) : P(path, sizeof path, d->path), 64 * 1024, &len);
	sb_printf(o, "{\"name\":\"%s\",\"present\":%s,\"lines\":[", d->name, buf ? "true" : "false");
	if (buf) {
		/* walk back to the start of the last `lines` lines */
		size_t start = len;
		int seen = 0;
		if (start && buf[start - 1] == '\n') start--;
		while (start > 0 && seen < lines) { start--; if (buf[start] == '\n') seen++; }
		if (start > 0 || (len && buf[0] == '\n')) start++;
		if (seen < lines) start = 0;
		int first = 1, redacted = 0;
		for (size_t p = start; p < len;) {
			char *nl = memchr(buf + p, '\n', len - p);
			size_t n = nl ? (size_t)(nl - (buf + p)) : len - p;
			char *s = buf + p;
			char kl[600];
			if (!strcmp(d->name, "kernel")) { n = kmsg_line(s, n, kl, sizeof kl); s = kl; }
			if (n || nl) {
				sb_puts(o, first ? "" : ",");
				first = 0;
				if (secret_line(s, n)) { sb_puts(o, "\"[line withheld]\""); redacted++; }
				else { mask_macs(s, n); sb_jstrn(o, s, n); }
			}
			p += (nl ? (size_t)(nl - (buf + p)) : len - p) + 1;
			if (!nl) break;
		}
		free(buf);
		sb_printf(o, "],\"withheld\":%d}", redacted);
	} else
		sb_puts(o, "],\"withheld\":0}");
	return 0;
}

/* ---- system ------------------------------------------------------------ */
struct cpu_sample { unsigned long long busy, total; };
static struct cpu_sample last_cpu;
static double last_cpu_at;

#define MAXP 160
struct psample { int pid; unsigned long long ticks; };
static struct psample last_p[MAXP];
static int last_np;
static double last_p_at;

static unsigned long long prev_ticks(int pid)
{
	for (int i = 0; i < last_np; i++) if (last_p[i].pid == pid) return last_p[i].ticks;
	return 0;
}

static void meminfo(struct sb *o)
{
	char path[512], buf[4096];
	read_file(P(path, sizeof path, "/proc/meminfo"), buf, sizeof buf);
	static const char *const keys[] = { "MemTotal", "MemFree", "MemAvailable", "Buffers", "Cached", "Shmem", "SwapTotal" };
	sb_puts(o, "\"memory_kib\":{");
	int first = 1;
	for (size_t i = 0; i < sizeof keys / sizeof *keys; i++) {
		char *p = strstr(buf, keys[i]);
		if (!p || p[strlen(keys[i])] != ':') continue;
		sb_printf(o, "%s\"%s\":%lu", first ? "" : ",", keys[i], strtoul(p + strlen(keys[i]) + 1, NULL, 10));
		first = 0;
	}
	sb_puts(o, "}");
}

static void cpu(struct sb *o, double now)
{
	char path[512], buf[512];
	read_file(P(path, sizeof path, "/proc/stat"), buf, sizeof buf);
	unsigned long long v[8] = { 0 };
	sscanf(buf, "cpu %llu %llu %llu %llu %llu %llu %llu %llu", &v[0], &v[1], &v[2], &v[3], &v[4], &v[5], &v[6], &v[7]);
	struct cpu_sample s = { v[0] + v[1] + v[2] + v[5] + v[6] + v[7], 0 };
	s.total = s.busy + v[3] + v[4];
	sb_puts(o, "\"cpu\":{");
	if (last_cpu_at > 0 && s.total > last_cpu.total)
		sb_printf(o, "\"busy_pct\":%.1f,\"window_s\":%.1f", 100.0 * (s.busy - last_cpu.busy) / (s.total - last_cpu.total), now - last_cpu_at);
	else
		sb_puts(o, "\"busy_pct\":null");
	read_file(P(path, sizeof path, "/proc/loadavg"), buf, sizeof buf);
	double l1 = 0, l5 = 0, l15 = 0;
	sscanf(buf, "%lf %lf %lf", &l1, &l5, &l15);
	sb_printf(o, ",\"load\":[%.2f,%.2f,%.2f]}", l1, l5, l15);
	last_cpu = s;
	last_cpu_at = now;
}

/* processes: RSS and CPU share since the previous status request, top 10 by RSS */
static void processes(struct sb *o, double now)
{
	char path[512], buf[1024];
	DIR *d = opendir(P(path, sizeof path, "/proc"));
	struct { int pid; char comm[20]; unsigned long rss_kib; double cpu; } top[10];
	int ntop = 0;
	struct psample cur[MAXP];
	int ncur = 0;
	long hz = sysconf(_SC_CLK_TCK);
	long page_kib = sysconf(_SC_PAGESIZE) / 1024;
	if (hz <= 0) hz = 100;
	double dt = last_p_at > 0 ? now - last_p_at : 0;
	struct dirent *e;
	while (d && (e = readdir(d))) {
		if (!isdigit((unsigned char)e->d_name[0])) continue;
		int pid = atoi(e->d_name);
		char sp[64];
		snprintf(sp, sizeof sp, "/proc/%d/stat", pid);
		if (read_file(P(path, sizeof path, sp), buf, sizeof buf) <= 0) continue;
		char *lp = strchr(buf, '('), *rp = strrchr(buf, ')');
		if (!lp || !rp || rp < lp) continue;
		char comm[20];
		size_t cl = rp - lp - 1 < (long)sizeof comm - 1 ? (size_t)(rp - lp - 1) : sizeof comm - 1;
		memcpy(comm, lp + 1, cl);
		comm[cl] = 0;
		/* fields after ")": state(3) ... utime(14) stime(15) ... rss(24) */
		unsigned long long ut = 0, st = 0;
		long rss = 0;
		char *f = rp + 2;
		int field = 3;
		for (char *t = strtok(f, " "); t; t = strtok(NULL, " "), field++) {
			if (field == 14) ut = strtoull(t, NULL, 10);
			else if (field == 15) st = strtoull(t, NULL, 10);
			else if (field == 24) { rss = atol(t); break; }
		}
		if (rss <= 0) continue;	/* kernel threads */
		if (ncur < MAXP) { cur[ncur].pid = pid; cur[ncur].ticks = ut + st; ncur++; }
		unsigned long long prev = prev_ticks(pid);
		double c = (dt > 0 && prev && ut + st >= prev) ? 100.0 * (ut + st - prev) / hz / dt : -1;
		unsigned long rk = rss * page_kib;
		int slot = ntop < 10 ? ntop++ : -1;
		if (slot < 0) {
			int min = 0;
			for (int i = 1; i < 10; i++) if (top[i].rss_kib < top[min].rss_kib) min = i;
			if (top[min].rss_kib >= rk) continue;
			slot = min;
		}
		top[slot].pid = pid;
		snprintf(top[slot].comm, sizeof top[slot].comm, "%s", comm);
		top[slot].rss_kib = rk;
		top[slot].cpu = c;
	}
	if (d) closedir(d);
	memcpy(last_p, cur, ncur * sizeof *cur);
	last_np = ncur;
	last_p_at = now;
	/* sort by RSS, descending */
	for (int i = 0; i < ntop; i++)
		for (int j = i + 1; j < ntop; j++)
			if (top[j].rss_kib > top[i].rss_kib) { typeof(top[0]) t = top[i]; top[i] = top[j]; top[j] = t; }
	sb_puts(o, "\"processes\":[");
	for (int i = 0; i < ntop; i++) {
		sb_printf(o, "%s{\"pid\":%d,\"name\":", i ? "," : "", top[i].pid);
		sb_jstr(o, top[i].comm);
		sb_printf(o, ",\"rss_kib\":%lu,\"cpu_pct\":", top[i].rss_kib);
		if (top[i].cpu >= 0) sb_printf(o, "%.1f}", top[i].cpu); else sb_puts(o, "null}");
	}
	sb_puts(o, "]");
}

static void temps(struct sb *o)
{
	char path[512], buf[64];
	DIR *d = opendir(P(path, sizeof path, "/sys/class/thermal"));
	struct dirent *e;
	int first = 1;
	sb_puts(o, "\"temperatures\":[");
	while (d && (e = readdir(d))) {
		if (strncmp(e->d_name, "thermal_zone", 12)) continue;
		char tp[300], ty[300], name[64];
		snprintf(tp, sizeof tp, "/sys/class/thermal/%s/temp", e->d_name);
		snprintf(ty, sizeof ty, "/sys/class/thermal/%s/type", e->d_name);
		if (read_file(P(path, sizeof path, tp), buf, sizeof buf) <= 0) continue;
		read_line(P(path, sizeof path, ty), name, sizeof name);
		sb_printf(o, "%s{\"zone\":", first ? "" : ",");
		sb_jstr(o, name[0] ? name : e->d_name);
		sb_printf(o, ",\"celsius\":%.1f}", atol(buf) / 1000.0);
		first = 0;
	}
	if (d) closedir(d);
	sb_puts(o, "]");
	if (first) sb_puts(o, ",\"temperatures_note\":\"no thermal driver in this kernel (CONFIG_THERMAL is off)\"");
}

static void fs_entry(struct sb *o, int *first, const char *label, const char *mnt, int in_root)
{
	char path[512], mounts[8192];
	struct statvfs v;
	const char *p = in_root ? R(path, sizeof path, mnt) : P(path, sizeof path, mnt);
	sb_printf(o, "%s{\"name\":\"%s\",\"path\":", *first ? "" : ",", label);
	sb_jstr(o, mnt);
	*first = 0;
	/* type and mode from /proc/mounts (the path as the kernel sees it) */
	char want[256];
	snprintf(want, sizeof want, " %s%s ", in_root ? g_root : "", mnt);
	char mp[512];
	read_file(P(mp, sizeof mp, "/proc/mounts"), mounts, sizeof mounts);
	char *m = strstr(mounts, want);
	if (m) {
		char type[32] = "", opts[64] = "";
		sscanf(m + strlen(want), "%31s %63s", type, opts);
		sb_printf(o, ",\"mounted\":true,\"type\":\"%s\",\"rw\":%s", type, !strncmp(opts, "rw", 2) ? "true" : "false");
	} else
		sb_puts(o, ",\"mounted\":false");
	if (statvfs(p, &v) == 0)
		sb_printf(o, ",\"size_kib\":%llu,\"free_kib\":%llu}", (unsigned long long)v.f_blocks * v.f_frsize / 1024,
			  (unsigned long long)v.f_bavail * v.f_frsize / 1024);
	else
		sb_puts(o, "}");
}

static void storage(struct sb *o)
{
	int first = 1;
	sb_puts(o, "\"storage\":[");
	fs_entry(o, &first, "flash state", "/r/state", 0);
	fs_entry(o, &first, "root", "", 1);
	fs_entry(o, &first, "ram /tmp", "/tmp", 0);
	fs_entry(o, &first, "ram /run", "/run", 0);
	sb_puts(o, "],\"ubi\":[");
	char path[512], buf[64];
	DIR *d = opendir(P(path, sizeof path, "/sys/class/ubi"));
	struct dirent *e;
	first = 1;
	while (d && (e = readdir(d))) {
		if (strncmp(e->d_name, "ubi", 3) || strchr(e->d_name, '_') || !isdigit((unsigned char)e->d_name[3])) continue;
		sb_printf(o, "%s{\"dev\":\"%s\"", first ? "" : ",", e->d_name);
		first = 0;
		static const char *const attrs[] = { "mtd_num", "total_eraseblocks", "avail_eraseblocks", "bad_peb_count",
						     "reserved_for_bad", "max_ec", "eraseblock_size" };
		for (size_t i = 0; i < sizeof attrs / sizeof *attrs; i++) {
			char ap[300];
			snprintf(ap, sizeof ap, "/sys/class/ubi/%s/%s", e->d_name, attrs[i]);
			if (read_line(P(path, sizeof path, ap), buf, sizeof buf)[0])
				sb_printf(o, ",\"%s\":%ld", attrs[i], atol(buf));
		}
		sb_puts(o, ",\"volumes\":[");
		DIR *vd = opendir(P(path, sizeof path, "/sys/class/ubi"));
		struct dirent *ve;
		int vf = 1;
		size_t dl = strlen(e->d_name);
		while (vd && (ve = readdir(vd))) {
			if (strncmp(ve->d_name, e->d_name, dl) || ve->d_name[dl] != '_') continue;
			char vp[300], name[64], corr[16], bytes[32];
			snprintf(vp, sizeof vp, "/sys/class/ubi/%s/name", ve->d_name);
			read_line(P(path, sizeof path, vp), name, sizeof name);
			snprintf(vp, sizeof vp, "/sys/class/ubi/%s/corrupted", ve->d_name);
			read_line(P(path, sizeof path, vp), corr, sizeof corr);
			snprintf(vp, sizeof vp, "/sys/class/ubi/%s/data_bytes", ve->d_name);
			read_line(P(path, sizeof path, vp), bytes, sizeof bytes);
			sb_printf(o, "%s{\"vol\":\"%s\",\"name\":", vf ? "" : ",", ve->d_name);
			sb_jstr(o, name);
			sb_printf(o, ",\"data_bytes\":%ld,\"corrupted\":%s}", atol(bytes), corr[0] == '1' ? "true" : "false");
			vf = 0;
		}
		if (vd) closedir(vd);
		sb_puts(o, "]}");
	}
	if (d) closedir(d);
	sb_puts(o, "]");
}

static void versions(struct sb *o, const char *core_version)
{
	char path[512], buf[512];
	sb_puts(o, "\"versions\":{\"webui\":\"" WEBUI_VERSION "\",\"kernel\":");
	read_line(P(path, sizeof path, "/proc/version"), buf, sizeof buf);
	/* "Linux version 6.12.x (...) #1 ..." -> the release only */
	char rel[64] = "";
	sscanf(buf, "Linux version %63s", rel);
	sb_jstr(o, rel);
	sb_puts(o, ",\"kernel_id\":");
	sb_jstr(o, read_line(P(path, sizeof path, "/etc/p2000-kernel-id"), buf, sizeof buf));
	sb_puts(o, ",\"root\":");
	sb_jstr(o, read_line(R(path, sizeof path, "/etc/p2000-root"), buf, sizeof buf));
	sb_puts(o, ",\"root_source\":");
	sb_jstr(o, read_line(P(path, sizeof path, "/run/p2000-root.src"), buf, sizeof buf));
	sb_puts(o, ",\"core\":");
	if (core_version && *core_version) sb_jstr(o, core_version); else sb_puts(o, "null");
	sb_puts(o, "}");
}

/* Wi-Fi clients: complete ARP entries on wlan0 (no hostapd control socket needed) */
static void wifi(struct sb *o)
{
	char path[512], buf[8192];
	read_file(P(path, sizeof path, "/proc/net/arp"), buf, sizeof buf);
	sb_puts(o, "\"wifi\":{\"clients\":[");
	int first = 1, n = 0;
	char *save, *line = strtok_r(buf, "\n", &save);
	for (line = line ? strtok_r(NULL, "\n", &save) : NULL; line; line = strtok_r(NULL, "\n", &save)) {
		char ip[48], hw[8], flags[8], mac[24], mask[8], dev[24];
		if (sscanf(line, "%47s %7s %7s %23s %7s %23s", ip, hw, flags, mac, mask, dev) != 6) continue;
		if (strcmp(dev, "wlan0") || strtol(flags, NULL, 16) != 2) continue;
		mask_macs(mac, strlen(mac));
		sb_printf(o, "%s{\"ip\":", first ? "" : ",");
		sb_jstr(o, ip);
		sb_puts(o, ",\"mac\":");
		sb_jstr(o, mac);
		sb_puts(o, "}");
		first = 0;
		n++;
	}
	char st[64];
	read_line(P(path, sizeof path, "/run/p2000-net.status"), st, sizeof st);
	sb_printf(o, "],\"count\":%d,\"net_status\":", n);
	sb_jstr(o, st);
	sb_puts(o, "}");
}

/* Bluetooth: adapters and ACL connections (hciN:H entries in sysfs) */
static void bluetooth(struct sb *o)
{
	char path[512];
	DIR *d = opendir(P(path, sizeof path, "/sys/class/bluetooth"));
	struct dirent *e;
	int adapters = 0, conns = 0;
	while (d && (e = readdir(d))) {
		if (strncmp(e->d_name, "hci", 3)) continue;
		if (strchr(e->d_name, ':')) conns++; else adapters++;
	}
	if (d) closedir(d);
	sb_printf(o, "\"bluetooth\":{\"adapters\":%d,\"connections\":%d}", adapters, conns);
}

/* MCU: the newest decoded lines of the listener's log (the key FIFO has one
 * reader, the UI, so this never touches it) */
static void mcu(struct sb *o)
{
	char path[512];
	size_t len;
	char *buf = read_tail(P(path, sizeof path, "/var/log/mcu.log"), 16 * 1024, &len);
	sb_puts(o, "\"mcu\":{");
	if (!buf) { sb_puts(o, "\"present\":false}"); return; }
	int acc = -1, rev = -1, head = -1, gpio_rev = -1;
	double t_status = -1, t_any = -1;
	char ver[64] = "", stats[96] = "";
	for (char *save, *l = strtok_r(buf, "\n", &save); l; l = strtok_r(NULL, "\n", &save)) {
		double t;
		if (sscanf(l, "%lf", &t) == 1) t_any = t;
		char *s;
		if ((s = strstr(l, "status acc="))) {
			int a, b2, r, h;
			if (sscanf(s, "status acc=%d bit2=%d reverse=%d headlight=%d", &a, &b2, &r, &h) == 4) {
				acc = a; rev = r; head = h; t_status = t_any;
			}
		} else if ((s = strstr(l, "gpio5 reverse="))) {
			gpio_rev = !strncmp(s + 14, "on", 2);
		} else if ((s = strstr(l, "version \""))) {
			snprintf(ver, sizeof ver, "%s", s + 9);
			char *q = strchr(ver, '"');
			if (q) *q = 0;
		} else if ((s = strstr(l, "stats bytes="))) {
			snprintf(stats, sizeof stats, "%s", s + 6);
		}
	}
	free(buf);
	sb_puts(o, "\"present\":true");
	if (acc >= 0) sb_printf(o, ",\"acc\":%s,\"reverse\":%s,\"headlight\":%s,\"status_t\":%.3f", acc ? "true" : "false",
				 rev ? "true" : "false", head ? "true" : "false", t_status);
	if (gpio_rev >= 0) sb_printf(o, ",\"reverse_gpio\":%s", gpio_rev ? "true" : "false");
	sb_printf(o, ",\"log_t\":%.3f,\"version\":", t_any);
	sb_jstr(o, ver);
	sb_puts(o, ",\"stats\":");
	sb_jstr(o, stats);
	sb_puts(o, "}");
}

static void autostart(struct sb *o)
{
	char path[512], buf[4096];
	read_file(P(path, sizeof path, "/run/p2000-autostart.status"), buf, sizeof buf);
	int failed = 0, done = 0;
	for (char *save, *l = strtok_r(buf, "\n", &save); l; l = strtok_r(NULL, "\n", &save)) {
		if (strstr(l, " failed")) failed++;
		if (strstr(l, " done ")) done = 1;
	}
	sb_printf(o, "\"autostart\":{\"done\":%s,\"failed_steps\":%d}", done ? "true" : "false", failed);
}

void status_system(struct sb *o, double now, const char *core_version)
{
	char path[512], buf[128];
	double up = 0;
	read_file(P(path, sizeof path, "/proc/uptime"), buf, sizeof buf);
	sscanf(buf, "%lf", &up);
	sb_printf(o, "\"uptime_s\":%.0f,", up);
	versions(o, core_version); sb_puts(o, ",");
	cpu(o, now); sb_puts(o, ",");
	meminfo(o); sb_puts(o, ",");
	temps(o); sb_puts(o, ",");
	storage(o); sb_puts(o, ",");
	wifi(o); sb_puts(o, ",");
	bluetooth(o); sb_puts(o, ",");
	mcu(o); sb_puts(o, ",");
	autostart(o); sb_puts(o, ",");
	processes(o, now);
}
