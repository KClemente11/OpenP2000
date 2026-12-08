// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Yoni Gozman
/*
 * p2000-ota: the OpenP2000 addon partition (research/ota-updates.md, option A3,
 * "Implementation (offline)"). Static ARM binary in the install-nand
 * initramfs (/bin/p2000-ota), built with the kernel's nolibc like
 * nand/p2000-statefs.c; Ed25519 and SHA-512 from the vendored Monocypher.
 *
 * The addon is the MTD partition "p2000-addon" (mtd14, the last 160 blocks
 * of the stock rootfs range; only present when ark_nand_ro split rootfs).
 * It holds its own UBI device with ONE static volume "p2000-addon" whose
 * content is
 *
 *   [0, S)              a zstd squashfs (S = manifest payload_size), mounted
 *                       at boot as an overlay lower layer above the root
 *   [align4096(S), +M)  manifest.json as signed (M bytes)
 *   [.., +64)           its Ed25519 signature
 *   [last 64 bytes]     trailer: "P2000-OTA-ADDON1", format, offsets, CRC
 *
 * written with UBI's volume update (UBI_IOCVOLUP): UBI sets the volume's
 * update marker before the first byte and clears it after the last, so a
 * power cut leaves a volume that is refused ("update incomplete") and the
 * plain root boots.
 *
 * Commands (exit 0 ok, 1 error, 2 usage, 3 no addon / empty, 4 refused,
 * 5 foreign data in the partition, 6 busy, 7 incomplete or damaged volume):
 *
 *   p2000-ota status                 read-only: partition, contents, installed addon
 *   p2000-ota verify PKG             read-only: signature, manifest, payload, compatibility
 *   p2000-ota install [--switch] PKG verify, then write the volume, read it back
 *                                    (a mismatch empties the volume again), detach;
 *                                    --switch turns addon_write on for the write and
 *                                    off again afterwards (else it must be on already)
 *   p2000-ota clear [--switch]       erase the partition (only if empty, ours or an
 *                                    interrupted format; never foreign data)
 *   p2000-ota check [--block] [--full]
 *                                    the boot check: attach READ-ONLY, the volume
 *                                    complete, its manifest signed and compatible;
 *                                    --block creates /dev/ubiblockN_0, --full also
 *                                    hashes the payload
 *   p2000-ota detach                 remove the ubiblock (if not mounted), detach
 *   p2000-ota attach-ro NAME         attach another MTD partition READ-ONLY as ubiN
 *                                    (addon-root.sh reads the failure counter from
 *                                    p2000-state this way, before init switches
 *                                    anything on); refused if NAME is writeable
 *   p2000-ota detach-ubi             detach ubiN (the --ubi number)
 *   p2000-ota selftest               the RFC 8032 vectors (also run before every verify)
 *
 * Options before the command: --root DIR (the root whose public key, version
 * and module trees count; default /), --ubi N (UBI device number, default 3).
 *
 * What the package must satisfy (package and installed volume alike):
 * Ed25519 over manifest.json with the root's key etc/openp2000/ota-pubkey.ed25519
 * (64 hex digits); format 1, product "p2000-openmmi", class "software", kind
 * "addon"; version >= the root's etc/openp2000/ota-version (absent: 0) and >=
 * min_root_version <= root version; kernel_id = the running kernel's
 * /etc/p2000-kernel-id; kmod_id = kernel_id and the root holds
 * usr/lib/p2000-kmod/<kmod_id>/p2000-kernel-id with it; every files[].path
 * below an allowed prefix (opt/openp2000/, usr/share/openp2000/, usr/lib/openp2000/);
 * the payload a zstd squashfs without xattrs whose size and SHA-512 are the
 * manifest's. install also refuses a version below the installed one (and an
 * equal version with another manifest) unless the signed manifest says
 * allow_downgrade.
 *
 * Only these MTD/UBI operations: read, MEMGETINFO, MEMGETBADBLOCK, MEMREADOOB
 * (/dev/mtdNro), MEMERASE (/dev/mtdN of p2000-addon, clear only), UBI_IOCATT,
 * UBI_IOCDET (/dev/ubi_ctrl), UBI_IOCMKVOL (/dev/ubiN), UBI_IOCVOLUP, read,
 * write, UBI_IOCVOLCRBLK, UBI_IOCVOLRMBLK (/dev/ubiN_V). The NAND driver
 * refuses any program or erase outside p2000-addon (and p2000-state) and
 * while its addon_write switch is off.
 *
 * Test hooks (environment): P2000_OTA_SYS (/sys), P2000_OTA_DEV (/dev),
 * P2000_OTA_MTD (the partition name instead of p2000-addon: the nandsim test
 * gives a writable alias of the same range for install and clear, the
 * read-only p2000-addon for the boot check, as the switch would),
 * P2000_OTA_VID (VID header offset for UBI_IOCATT; nandsim needs 2048),
 * P2000_OTA_SWITCH (the switch file), P2000_OTA_KERNEL_ID (the running
 * kernel id file), P2000_OTA_CUT (stop the volume update after that many
 * bytes and exit 7: an interrupted update), P2000_OTA_POWERCUT="MIN MAX"
 * (install: right after the read-write attach, switch on UBI's own power-cut
 * emulation in debugfs, tst_emulate_power_cut after MIN..MAX writes; test
 * kernels only).
 */
#ifndef P2000_NOLIBC
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#endif
#include <mtd/mtd-user.h>
#include "monocypher/monocypher-ed25519.h"

/* include/uapi/mtd/ubi-user.h of 6.12 */
struct p2000_ubi_attach_req {
	int32_t ubi_num;
	int32_t mtd_num;
	int32_t vid_hdr_offset;
	int16_t max_beb_per1024;
	int8_t disable_fm;
	int8_t need_resv_pool;
	int8_t padding[8];
};
struct p2000_ubi_mkvol_req {
	int32_t vol_id;
	int32_t alignment;
	int64_t bytes;
	int8_t vol_type;
	uint8_t flags;
	int16_t name_len;
	int8_t padding2[4];
	char name[128];
} __attribute__((packed));
struct p2000_ubi_blkcreate_req {
	int8_t padding[128];
} __attribute__((packed));
#define UBI_IOCATT_ _IOW('o', 64, struct p2000_ubi_attach_req)
#define UBI_IOCDET_ _IOW('o', 65, int32_t)
#define UBI_IOCMKVOL_ _IOW('o', 0, struct p2000_ubi_mkvol_req)
#define UBI_IOCVOLUP_ _IOW('O', 0, int64_t)
#define UBI_IOCVOLCRBLK_ _IOW('O', 7, struct p2000_ubi_blkcreate_req)
#define UBI_IOCVOLRMBLK_ _IO('O', 8)
#define UBI_VOL_NUM_AUTO_ (-1)
#define UBI_STATIC_VOLUME_ 4
#define UBI_VOL_SKIP_CRC_CHECK_FLG_ 0x1

#define EC_MAGIC 0x55424923u		/* "UBI#" */
#define VID_MAGIC 0x55424921u		/* "UBI!" */
#define LAYOUT_VOL_ID 0x7fffefffu
#define VTBL_REC 172
#define VTBL_RECS 128
#define MAX_BEB_PER1024 2		/* 2 PEBs reserved for bad blocks: 160 - 4 - 2 = 154 LEBs */

static const char *ADDON_MTD = "p2000-addon";
#define ADDON_VOL "p2000-addon"
#define PRODUCT "p2000-openmmi"	/* a p2000-* id: unchanged by the OpenP2000 rename */
#define TRAILER_MAGIC "P2000-OTA-ADDON1"
#define TRAILER_SIZE 64
#define MAX_MANIFEST 65536
#define MAX_PAYLOAD (154UL * 126976UL)	/* the whole volume; the real limit is read from UBI */
#define PUBKEY_FILE "etc/openp2000/ota-pubkey.ed25519"
#define VERSION_FILE "etc/openp2000/ota-version"
#define KMOD_DIR "usr/lib/p2000-kmod"
#define SQ_ZSTD 6

enum { E_OK = 0, E_ERR = 1, E_USAGE = 2, E_NONE = 3, E_REFUSED = 4, E_FOREIGN = 5, E_BUSY = 6, E_INCOMPLETE = 7 };
enum { C_OURS = 0, C_EMPTY = 3, C_BLANK = 4, C_FOREIGN = 5, C_NOVOL = 6 };

static const char *sysdir = "/sys", *devdir = "/dev", *rootdir = "/";
static const char *switch_path = "/sys/module/ark_nand_ro/parameters/addon_write";
static const char *kid_path = "/etc/p2000-kernel-id";
static int ubinum = 3;

/* cleanup state: what to undo when the tool stops */
static int attached_rw = -1;	/* ubi number this run attached read-write */
static int switched_on;		/* this run turned addon_write on */

static const char *allowed_prefixes[] = { "opt/openp2000/", "usr/share/openp2000/", "usr/lib/openp2000/", 0 };

/* ---- output, small helpers -------------------------------------------------------- */

static void cleanup(void);

static void say(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	fputs("ota: ", stdout);
	vfprintf(stdout, fmt, ap);
	fputc('\n', stdout);
	va_end(ap);
}

static void die_code(int code, const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	fputs("ota: error: ", stdout);
	vfprintf(stdout, fmt, ap);
	fputc('\n', stdout);
	va_end(ap);
	cleanup();
	exit(code);
}
#define die(...) die_code(E_ERR, __VA_ARGS__)

/* snprintf for %s %d %u %lu only (nolibc has no snprintf) */
static void xfmt(char *d, size_t n, const char *fmt, ...)
{
	va_list ap;
	size_t o = 0;
	char num[24], *q;
	const char *s;

	va_start(ap, fmt);
	while (*fmt && o + 1 < n) {
		if (*fmt != '%') {
			d[o++] = *fmt++;
			continue;
		}
		fmt++;
		s = num;
		if (*fmt == 's') {
			s = va_arg(ap, const char *);
		} else {
			unsigned long v;
			int neg = 0;

			if (*fmt == 'l') {
				fmt++;
				v = va_arg(ap, unsigned long);
			} else if (*fmt == 'd') {
				int x = va_arg(ap, int);

				neg = x < 0;
				v = neg ? -(unsigned long)x : (unsigned long)x;
			} else {
				v = va_arg(ap, unsigned int);
			}
			q = num + sizeof(num) - 1;
			*q = 0;
			do
				*--q = '0' + v % 10;
			while (v /= 10);
			if (neg)
				*--q = '-';
			s = q;
		}
		fmt++;
		while (*s && o + 1 < n)
			d[o++] = *s++;
	}
	d[o] = 0;
	va_end(ap);
}

/* a u64 as decimal, into a static buffer (one at a time) */
static const char *u64s(uint64_t v)
{
	static char b[2][24];
	static int k;
	char *q;

	k ^= 1;
	q = b[k] + sizeof(b[k]) - 1;
	*q = 0;
	do
		*--q = '0' + v % 10;
	while (v /= 10);
	return q;
}

static int exists(const char *path)
{
	int fd = open(path, O_RDONLY);

	if (fd < 0)
		return 0;
	close(fd);
	return 1;
}

static int read_file(const char *path, char *buf, size_t n)
{
	int fd = open(path, O_RDONLY);
	ssize_t r;

	if (fd < 0)
		return -1;
	r = read(fd, buf, n - 1);
	close(fd);
	if (r < 0)
		return -1;
	buf[r] = 0;
	while (r > 0 && (buf[r - 1] == '\n' || buf[r - 1] == ' ' || buf[r - 1] == '\r'))
		buf[--r] = 0;
	return 0;
}

static int write_file(const char *path, const char *s)
{
	int fd = open(path, O_WRONLY);
	ssize_t r;

	if (fd < 0)
		return -1;
	r = write(fd, s, strlen(s));
	close(fd);
	return r == (ssize_t)strlen(s) ? 0 : -1;
}

static unsigned long sys_ul(const char *fmt, int a, int b)
{
	char path[256], buf[64];

	xfmt(path, sizeof(path), fmt, sysdir, a, b);
	if (read_file(path, buf, sizeof(buf)))
		return (unsigned long)-1;
	return strtoul(buf, NULL, 0);
}

static void root_path(char *d, size_t n, const char *rel)
{
	size_t l = strlen(rootdir);

	xfmt(d, n, "%s%s%s", rootdir, l && rootdir[l - 1] == '/' ? "" : "/", rel);
}

static uint32_t crc_table[256];
static void crc_init(void)
{
	uint32_t c;
	int i, k;

	for (i = 0; i < 256; i++) {
		c = i;
		for (k = 0; k < 8; k++)
			c = c & 1 ? 0xedb88320u ^ (c >> 1) : c >> 1;
		crc_table[i] = c;
	}
}
/* as UBI computes it: crc32_le(~0, ...), no final inversion */
static uint32_t ubi_crc(const unsigned char *p, size_t n)
{
	uint32_t c = 0xffffffffu;

	while (n--)
		c = crc_table[(c ^ *p++) & 0xff] ^ (c >> 8);
	return c;
}
static uint32_t be32(const unsigned char *p)
{
	return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}
static uint32_t le32(const unsigned char *p)
{
	return (uint32_t)p[3] << 24 | (uint32_t)p[2] << 16 | (uint32_t)p[1] << 8 | p[0];
}
static uint64_t le64(const unsigned char *p)
{
	return (uint64_t)le32(p + 4) << 32 | le32(p);
}
static void put_le32(unsigned char *p, uint32_t v)
{
	p[0] = v;
	p[1] = v >> 8;
	p[2] = v >> 16;
	p[3] = v >> 24;
}

static int unhex(const char *s, size_t len, unsigned char *out, size_t n)
{
	size_t i;

	if (len != 2 * n)
		return -1;
	for (i = 0; i < 2 * n; i++) {
		char c = s[i];
		int v = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;

		if (v < 0)
			return -1;
		if (i & 1)
			out[i / 2] |= v;
		else
			out[i / 2] = v << 4;
	}
	return 0;
}

static int pread_full(int fd, void *buf, size_t n, unsigned long ofs)
{
	unsigned char *b = buf;
	ssize_t r;

	if (lseek(fd, ofs, SEEK_SET) != (off_t)ofs)
		return -1;
	while (n) {
		r = read(fd, b, n);
		if (r <= 0)
			return -1;
		b += r;
		n -= r;
	}
	return 0;
}

static int write_full(int fd, const void *buf, size_t n)
{
	const unsigned char *b = buf;
	ssize_t r;

	while (n) {
		r = write(fd, b, n);
		if (r <= 0)
			return -1;
		b += r;
		n -= r;
	}
	return 0;
}

static void wait_path(const char *path)
{
	int i;

	for (i = 0; i < 100 && !exists(path); i++)
		usleep(50000);
}

/* ---- Ed25519: the RFC 8032 vectors (tests 1 and 2) --------------------------------- */

static int selftest(void)
{
	static const char *pk1 = "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a";
	static const char *sig1 = "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b";
	static const char *pk2 = "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c";
	static const char *sig2 = "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00";
	unsigned char pk[32], sig[64], msg2 = 0x72;
	int bad = 0;

	unhex(pk1, 64, pk, 32);
	unhex(sig1, 128, sig, 64);
	bad |= crypto_ed25519_check(sig, pk, NULL, 0) != 0;
	sig[10] ^= 1;
	bad |= crypto_ed25519_check(sig, pk, NULL, 0) == 0;
	unhex(pk2, 64, pk, 32);
	unhex(sig2, 128, sig, 64);
	bad |= crypto_ed25519_check(sig, pk, &msg2, 1) != 0;
	msg2 ^= 1;
	bad |= crypto_ed25519_check(sig, pk, &msg2, 1) == 0;
	return bad;
}

/* ---- a minimal JSON reader: validates the whole text, finds members ----------------- */

struct jv {
	const char *p;	/* first byte of the value */
	const char *e;	/* one past its last byte */
};

static const char *jws(const char *p, const char *e)
{
	while (p < e && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r'))
		p++;
	return p;
}

/* end of the value at p, or NULL if it is not valid JSON (depth-limited) */
static const char *jskip(const char *p, const char *e, int depth)
{
	if (depth > 8)
		return NULL;
	p = jws(p, e);
	if (p >= e)
		return NULL;
	if (*p == '"') {
		for (p++; p < e && *p != '"'; p++) {
			if ((unsigned char)*p < 0x20)
				return NULL;
			if (*p == '\\') {
				p++;
				if (p >= e || !strchr("\"\\/bfnrtu", *p))
					return NULL;
			}
		}
		return p < e ? p + 1 : NULL;
	}
	if (*p == '{' || *p == '[') {
		char close = *p == '{' ? '}' : ']';
		int obj = *p == '{', first = 1;

		p = jws(p + 1, e);
		if (p < e && *p == close)
			return p + 1;
		for (;;) {
			if (!first) {
				p = jws(p, e);
				if (p < e && *p == close)
					return p + 1;
				if (p >= e || *p != ',')
					return NULL;
				p++;
			}
			first = 0;
			if (obj) {
				p = jws(p, e);
				if (p >= e || *p != '"')
					return NULL;
				p = jskip(p, e, depth + 1);
				if (!p)
					return NULL;
				p = jws(p, e);
				if (p >= e || *p != ':')
					return NULL;
				p++;
			}
			p = jskip(p, e, depth + 1);
			if (!p)
				return NULL;
		}
	}
	if (*p == '-' || (*p >= '0' && *p <= '9')) {
		if (*p == '-')
			p++;
		if (p >= e || *p < '0' || *p > '9')
			return NULL;
		while (p < e && ((*p >= '0' && *p <= '9') || *p == '.' || *p == 'e' || *p == 'E' || *p == '+' || *p == '-'))
			p++;
		return p;
	}
	if (e - p >= 4 && !strncmp(p, "true", 4))
		return p + 4;
	if (e - p >= 5 && !strncmp(p, "false", 5))
		return p + 5;
	if (e - p >= 4 && !strncmp(p, "null", 4))
		return p + 4;
	return NULL;
}

/*
 * The member key of the object o: 1 found (v set), 0 absent, -1 the key
 * appears twice (refused: two readers could see two values).
 */
static int jget(struct jv o, const char *key, struct jv *v)
{
	const char *p = jws(o.p, o.e), *k, *ke;
	size_t kl = strlen(key);
	int found = 0;

	if (p >= o.e || *p != '{')
		return 0;
	p = jws(p + 1, o.e);
	if (p < o.e && *p == '}')
		return 0;
	for (;;) {
		p = jws(p, o.e);
		k = p + 1;
		ke = jskip(p, o.e, 1);
		if (!ke)
			return -1;
		p = jws(ke, o.e) + 1;	/* past ':' */
		p = jws(p, o.e);
		if ((size_t)(ke - 1 - k) == kl && !strncmp(k, key, kl)) {
			if (found)
				return -1;
			found = 1;
			v->p = p;
			v->e = jskip(p, o.e, 1);
		}
		p = jskip(p, o.e, 1);
		if (!p)
			return -1;
		p = jws(p, o.e);
		if (p >= o.e || *p == '}')
			return found;
		p++;	/* ',' */
	}
}

/* a string without escapes: its bytes [*s, *s + *n) */
static int jstr(struct jv v, const char **s, size_t *n)
{
	const char *q;

	if (v.e - v.p < 2 || *v.p != '"' || v.e[-1] != '"')
		return -1;
	for (q = v.p + 1; q < v.e - 1; q++)
		if (*q == '\\')
			return -1;
	*s = v.p + 1;
	*n = v.e - v.p - 2;
	return 0;
}

static int jstreq(struct jv v, const char *want)
{
	const char *s;
	size_t n;

	return !jstr(v, &s, &n) && n == strlen(want) && !strncmp(s, want, n);
}

/* a non-negative integer below 2^53 */
static int juint(struct jv v, uint64_t *out)
{
	const char *p = v.p;
	uint64_t x = 0;

	if (p >= v.e || *p < '0' || *p > '9' || (*p == '0' && v.e - p > 1))
		return -1;
	for (; p < v.e; p++) {
		if (*p < '0' || *p > '9')
			return -1;
		x = x * 10 + (*p - '0');
		if (x >= (1ULL << 53))
			return -1;
	}
	*out = x;
	return 0;
}

/* ---- the manifest -------------------------------------------------------------------- */

struct manifest {
	uint64_t version, min_root, size;
	unsigned char sha512[64];
	char kernel_id[65], kmod_id[65];
	char build[96];
	int allow_downgrade;
	unsigned int nfiles;
};

static unsigned char pubkey[32];

static int load_pubkey(char *why, size_t n)
{
	char path[512], buf[160];

	root_path(path, sizeof(path), PUBKEY_FILE);
	if (read_file(path, buf, sizeof(buf))) {
		xfmt(why, n, "no public key %s in the root", path);
		return -1;
	}
	if (unhex(buf, strlen(buf), pubkey, 32)) {
		xfmt(why, n, "%s is not 64 lowercase hex digits", path);
		return -1;
	}
	return 0;
}

static uint64_t root_version(void)
{
	char path[512], buf[64];
	struct jv v;
	uint64_t x = 0;

	root_path(path, sizeof(path), VERSION_FILE);
	if (read_file(path, buf, sizeof(buf)))
		return 0;
	v.p = buf;
	v.e = buf + strlen(buf);
	if (juint(v, &x))
		return (uint64_t)-1;	/* unreadable: nothing is newer, everything refused */
	return x;
}

static int path_allowed(const char *s, size_t n)
{
	int i;
	size_t j;

	for (j = 0; j < n; j++)
		if ((j == 0 || s[j - 1] == '/') && s[j] == '.' &&
		    (j + 1 == n || s[j + 1] == '/' || (s[j + 1] == '.' && (j + 2 == n || s[j + 2] == '/'))))
			return 0;
	for (i = 0; allowed_prefixes[i]; i++) {
		size_t l = strlen(allowed_prefixes[i]);

		if (n > l && !strncmp(s, allowed_prefixes[i], l))
			return 1;
	}
	return 0;
}

/*
 * Signature, fields and compatibility with the running kernel and the root.
 * why gets the reason on refusal (E_REFUSED).
 */
static int manifest_check(const unsigned char *m, size_t mlen, const unsigned char *sig,
			  struct manifest *mf, char *why, size_t wn)
{
	struct jv top = { (const char *)m, (const char *)m + mlen }, v, files;
	char path[512], buf[160];
	const char *s;
	size_t n;
	uint64_t fmt, rv;

	memset(mf, 0, sizeof(*mf));
	if (selftest()) {
		xfmt(why, wn, "Ed25519 self-test FAILED: nothing can be verified");
		return -1;
	}
	if (load_pubkey(why, wn))
		return -1;
	if (crypto_ed25519_check(sig, pubkey, m, mlen)) {
		xfmt(why, wn, "bad signature (not signed with the key in this root)");
		return -1;
	}
	{
		const char *end = jskip(top.p, top.e, 0);
		size_t i;

		for (i = 0; i < mlen; i++)
			if (!m[i])
				end = NULL;
		if (!end || *jws(top.p, top.e) != '{' || jws(end, top.e) != top.e) {
			xfmt(why, wn, "manifest is not one JSON object");
			return -1;
		}
	}
#define NEED(key) do { int r_ = jget(top, key, &v); if (r_ != 1) { \
		xfmt(why, wn, r_ < 0 ? "manifest: %s given twice" : "manifest: no %s", key); return -1; } } while (0)
	NEED("format");
	if (juint(v, &fmt) || fmt != 1) {
		xfmt(why, wn, "manifest: format is not 1");
		return -1;
	}
	NEED("product");
	if (!jstreq(v, PRODUCT)) {
		xfmt(why, wn, "manifest: product is not %s", PRODUCT);
		return -1;
	}
	NEED("class");
	if (!jstreq(v, "software")) {
		xfmt(why, wn, "manifest: class is not software");
		return -1;
	}
	NEED("kind");
	if (!jstreq(v, "addon")) {
		xfmt(why, wn, "manifest: kind is not addon");
		return -1;
	}
	NEED("version");
	if (juint(v, &mf->version) || !mf->version) {
		xfmt(why, wn, "manifest: version is not a positive integer");
		return -1;
	}
	if (jget(top, "min_root_version", &v) == 1 && juint(v, &mf->min_root)) {
		xfmt(why, wn, "manifest: bad min_root_version");
		return -1;
	}
	if (jget(top, "allow_downgrade", &v) == 1)
		mf->allow_downgrade = v.e - v.p == 4 && !strncmp(v.p, "true", 4);
	if (jget(top, "build", &v) == 1 && !jstr(v, &s, &n)) {
		if (n >= sizeof(mf->build))
			n = sizeof(mf->build) - 1;
		memcpy(mf->build, s, n);
		mf->build[n] = 0;
	}
	NEED("kernel_id");
	if (jstr(v, &s, &n) || n != 64 || unhex(s, n, (unsigned char *)buf, 32)) {
		xfmt(why, wn, "manifest: kernel_id is not 64 hex digits");
		return -1;
	}
	memcpy(mf->kernel_id, s, 64);
	NEED("kmod_id");
	if (jstr(v, &s, &n) || n != 64 || unhex(s, n, (unsigned char *)buf, 32)) {
		xfmt(why, wn, "manifest: kmod_id is not 64 hex digits");
		return -1;
	}
	memcpy(mf->kmod_id, s, 64);
	NEED("payload_size");
	if (juint(v, &mf->size) || mf->size < 4096 || mf->size > MAX_PAYLOAD) {
		xfmt(why, wn, "manifest: payload_size out of range (4096..%lu)", MAX_PAYLOAD);
		return -1;
	}
	NEED("payload_sha512");
	if (jstr(v, &s, &n) || unhex(s, n, mf->sha512, 64)) {
		xfmt(why, wn, "manifest: payload_sha512 is not 128 hex digits");
		return -1;
	}
	NEED("files");
	files = v;
	{
		const char *p = jws(files.p, files.e);

		if (p >= files.e || *p != '[') {
			xfmt(why, wn, "manifest: files is not a list");
			return -1;
		}
		p = jws(p + 1, files.e);
		while (p < files.e && *p != ']') {
			struct jv el = { p, jskip(p, files.e, 1) }, pv;

			if (!el.e || jget(el, "path", &pv) != 1 || jstr(pv, &s, &n) || !path_allowed(s, n)) {
				xfmt(why, wn, "manifest: files[%u] has no path or one outside opt/openp2000/, usr/share/openp2000/, usr/lib/openp2000/",
				     mf->nfiles);
				return -1;
			}
			mf->nfiles++;
			p = jws(el.e, files.e);
			if (p < files.e && *p == ',')
				p = jws(p + 1, files.e);
		}
		if (!mf->nfiles) {
			xfmt(why, wn, "manifest: files is empty");
			return -1;
		}
	}
#undef NEED
	/* compatibility */
	rv = root_version();
	if (rv == (uint64_t)-1) {
		xfmt(why, wn, "the root's %s is not an integer", VERSION_FILE);
		return -1;
	}
	if (mf->version < rv) {
		xfmt(why, wn, "version %s is older than the root's %s", u64s(mf->version), u64s(rv));
		return -1;
	}
	if (mf->min_root > rv) {
		xfmt(why, wn, "needs a root of version %s or later (this root: %s)", u64s(mf->min_root), u64s(rv));
		return -1;
	}
	if (read_file(kid_path, buf, sizeof(buf)) || strlen(buf) != 64) {
		xfmt(why, wn, "cannot read the running kernel id (%s)", kid_path);
		return -1;
	}
	if (memcmp(buf, mf->kernel_id, 64)) {
		xfmt(why, wn, "built for kernel %s, running %s", mf->kernel_id, buf);
		return -1;
	}
	if (memcmp(mf->kmod_id, mf->kernel_id, 64)) {
		xfmt(why, wn, "kmod_id differs from kernel_id");
		return -1;
	}
	xfmt(path, sizeof(path), "%s/%s/p2000-kernel-id", KMOD_DIR, mf->kmod_id);
	{
		char p2[600];

		root_path(p2, sizeof(p2), path);
		if (read_file(p2, buf, sizeof(buf)) || strlen(buf) != 64 || memcmp(buf, mf->kmod_id, 64)) {
			xfmt(why, wn, "the root has no module tree %s/%s for this kernel", KMOD_DIR, mf->kmod_id);
			return -1;
		}
	}
	return 0;
}

/* the squashfs super block: zstd, no xattrs, bytes_used within size and < 4096 short of it */
static int squashfs_check(const unsigned char *sb, uint64_t size, char *why, size_t wn)
{
	uint64_t used = le64(sb + 40), xattr = le64(sb + 56);	/* bytes_used, xattr_id_table_start */
	unsigned int comp = sb[20] | sb[21] << 8;

	if (memcmp(sb, "hsqs", 4)) {
		xfmt(why, wn, "payload is not a squashfs");
		return -1;
	}
	if (comp != SQ_ZSTD) {
		xfmt(why, wn, "payload squashfs is not zstd (compressor %u)", comp);
		return -1;
	}
	if (xattr != ~0ULL) {
		xfmt(why, wn, "payload squashfs has extended attributes (overlay xattrs could hide root files)");
		return -1;
	}
	if (used > size || size - used >= 4096) {
		xfmt(why, wn, "payload squashfs uses %s bytes of %s", u64s(used), u64s(size));
		return -1;
	}
	return 0;
}

/* ---- the package: a ustar archive manifest.json, manifest.sig, overlay.sqsh ----------- */

struct pkg {
	int fd;
	unsigned long size;
	unsigned char *manifest;
	size_t mlen;
	unsigned char sig[64];
	unsigned long payload_off, payload_len;
	struct manifest mf;
};

static unsigned long octal(const unsigned char *p, size_t n, int *bad)
{
	unsigned long v = 0;
	size_t i = 0;

	while (i < n && p[i] == ' ')
		i++;
	for (; i < n && p[i] >= '0' && p[i] <= '7'; i++)
		v = v * 8 + (p[i] - '0');
	for (; i < n; i++)
		if (p[i] != 0 && p[i] != ' ')
			*bad = 1;
	return v;
}

/* the header at ofs: a regular file called name; returns its size, -1 refused */
static long tar_entry(int fd, unsigned long ofs, unsigned long fsize, const char *name, char *why, size_t wn)
{
	unsigned char h[512];
	unsigned int i, sum = 0;
	int bad = 0;
	unsigned long sz, chk;

	if (ofs + 512 > fsize || pread_full(fd, h, 512, ofs)) {
		xfmt(why, wn, "package truncated (no header for %s)", name);
		return -1;
	}
	for (i = 0; i < 512; i++)
		sum += i >= 148 && i < 156 ? ' ' : h[i];
	chk = octal(h + 148, 8, &bad);
	sz = octal(h + 124, 12, &bad);
	if (bad || chk != sum || memcmp(h + 257, "ustar", 5)) {
		xfmt(why, wn, "package: bad tar header where %s should be", name);
		return -1;
	}
	if (strncmp((const char *)h, name, 100) || h[345] != 0 || (h[156] != '0' && h[156] != 0)) {
		xfmt(why, wn, "package: expected the regular file %s", name);
		return -1;
	}
	if (ofs + 512 + sz > fsize) {
		xfmt(why, wn, "package truncated (%s)", name);
		return -1;
	}
	return (long)sz;
}

static unsigned long round512(unsigned long x)
{
	return (x + 511) & ~511UL;
}

/* parse, verify the signature and fields; payload hash only with hash != 0 */
static int pkg_open(struct pkg *k, const char *path, int hash, char *why, size_t wn)
{
	unsigned long ofs = 0;
	unsigned char sb[96];
	long n;

	memset(k, 0, sizeof(*k));
	k->fd = open(path, O_RDONLY);
	if (k->fd < 0) {
		xfmt(why, wn, "cannot open %s: %s", path, strerror(errno));
		return -1;
	}
	k->size = lseek(k->fd, 0, SEEK_END);
	n = tar_entry(k->fd, ofs, k->size, "manifest.json", why, wn);
	if (n < 0)
		return -1;
	if (n == 0 || n > MAX_MANIFEST) {
		xfmt(why, wn, "manifest.json size %d out of range", (int)n);
		return -1;
	}
	k->mlen = n;
	k->manifest = malloc(k->mlen + 1);
	if (!k->manifest || pread_full(k->fd, k->manifest, k->mlen, ofs + 512))
		die("reading the manifest");
	k->manifest[k->mlen] = 0;
	ofs += 512 + round512(n);
	n = tar_entry(k->fd, ofs, k->size, "manifest.sig", why, wn);
	if (n < 0)
		return -1;
	if (n != 64) {
		xfmt(why, wn, "manifest.sig is %d bytes, not 64", (int)n);
		return -1;
	}
	if (pread_full(k->fd, k->sig, 64, ofs + 512))
		die("reading the signature");
	ofs += 512 + 512;
	n = tar_entry(k->fd, ofs, k->size, "overlay.sqsh", why, wn);
	if (n < 0)
		return -1;
	k->payload_off = ofs + 512;
	k->payload_len = n;
	ofs += 512 + round512(n);
	/* the rest: end-of-archive blocks only */
	{
		unsigned char z[512];
		unsigned long o;
		unsigned int i;

		for (o = ofs; o < k->size; o += 512) {
			if (o + 512 > k->size || pread_full(k->fd, z, 512, o)) {
				xfmt(why, wn, "package: trailing bytes after the archive");
				return -1;
			}
			for (i = 0; i < 512; i++)
				if (z[i]) {
					xfmt(why, wn, "package: more entries than manifest.json, manifest.sig, overlay.sqsh");
					return -1;
				}
		}
	}
	if (manifest_check(k->manifest, k->mlen, k->sig, &k->mf, why, wn))
		return -1;
	if (k->payload_len != k->mf.size) {
		xfmt(why, wn, "overlay.sqsh is %lu bytes, the manifest says %s", k->payload_len, u64s(k->mf.size));
		return -1;
	}
	if (pread_full(k->fd, sb, sizeof(sb), k->payload_off))
		die("reading the payload");
	if (squashfs_check(sb, k->mf.size, why, wn))
		return -1;
	if (hash) {
		crypto_sha512_ctx c;
		unsigned char *buf = malloc(65536), h[64];
		unsigned long left = k->payload_len, o = k->payload_off;

		if (!buf)
			die("out of memory");
		crypto_sha512_init(&c);
		while (left) {
			size_t m = left < 65536 ? left : 65536;

			if (pread_full(k->fd, buf, m, o))
				die("reading the payload");
			crypto_sha512_update(&c, buf, m);
			left -= m;
			o += m;
		}
		crypto_sha512_final(&c, h);
		free(buf);
		if (memcmp(h, k->mf.sha512, 64)) {
			xfmt(why, wn, "overlay.sqsh does not have the SHA-512 the manifest names");
			return -1;
		}
	}
	return 0;
}

/* ---- the volume layout ------------------------------------------------------------------ */

static unsigned long meta_off(uint64_t size)
{
	return ((unsigned long)size + 4095) & ~4095UL;
}

static unsigned long vol_total(uint64_t size, size_t mlen)
{
	return meta_off(size) + mlen + 64 + TRAILER_SIZE;
}

static void make_trailer(unsigned char *t, uint64_t size, size_t mlen)
{
	memset(t, 0, TRAILER_SIZE);
	memcpy(t, TRAILER_MAGIC, 16);
	put_le32(t + 16, 1);
	put_le32(t + 20, meta_off(size));
	put_le32(t + 24, mlen);
	put_le32(t + 28, size);
	put_le32(t + 32, vol_total(size, mlen));
	put_le32(t + 60, ubi_crc(t, 60));
}

/* ---- MTD / UBI ------------------------------------------------------------------------- */

static int mtd_by_name(const char *name)
{
	char path[256], buf[128];
	int i;

	for (i = 0; i < 64; i++) {
		xfmt(path, sizeof(path), "%s/class/mtd/mtd%d/name", sysdir, i);
		if (read_file(path, buf, sizeof(buf)) == 0 && !strcmp(buf, name))
			return i;
	}
	return -1;
}

/* the UBI device attached to mtd n, or -1 */
static int ubi_on_mtd(int n)
{
	int i;

	for (i = 0; i < 32; i++)
		if (sys_ul("%s/class/ubi/ubi%d/mtd_num", i, 0) == (unsigned long)n)
			return i;
	return -1;
}

/* volume of ubi u called name; *nvol counts all volumes */
static int find_vol(int u, const char *name, int *nvol)
{
	char path[256], buf[256];
	int i, found = -1;

	*nvol = 0;
	for (i = 0; i < 128; i++) {
		xfmt(path, sizeof(path), "%s/class/ubi/ubi%d_%d/name", sysdir, u, i);
		if (read_file(path, buf, sizeof(buf)))
			continue;
		(*nvol)++;
		if (!strcmp(buf, name))
			found = i;
	}
	return found;
}

static int mtd_writeable(int n)
{
	unsigned long fl = sys_ul("%s/class/mtd/mtd%d/flags", n, 0);

	return fl != (unsigned long)-1 && (fl & MTD_WRITEABLE);
}

static int is_mounted(const char *dev)
{
	char buf[4096], *p;
	int fd = open("/proc/mounts", O_RDONLY);
	ssize_t r;
	size_t l = strlen(dev);

	if (fd < 0)
		return 0;
	r = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	if (r <= 0)
		return 0;
	buf[r] = 0;
	for (p = buf; p && *p; p = strchr(p, '\n') ? strchr(p, '\n') + 1 : NULL)
		if (!strncmp(p, dev, l) && p[l] == ' ')
			return 1;
	return 0;
}

static void attach(int mtd)
{
	struct p2000_ubi_attach_req r;
	const char *vid = getenv("P2000_OTA_VID");
	char path[256];
	int cfd;

	memset(&r, 0, sizeof(r));
	r.ubi_num = ubinum;
	r.mtd_num = mtd;
	r.vid_hdr_offset = vid ? atoi(vid) : 0;
	r.max_beb_per1024 = MAX_BEB_PER1024;
	r.disable_fm = 1;
	xfmt(path, sizeof(path), "%s/ubi_ctrl", devdir);
	cfd = open(path, O_RDONLY);
	if (cfd < 0)
		die("%s: %s", path, strerror(errno));
	if (ioctl(cfd, UBI_IOCATT_, &r) < 0)
		die("UBI attach of mtd%d as ubi%d failed: %s (dmesg says why)", mtd, ubinum, strerror(errno));
	close(cfd);
	xfmt(path, sizeof(path), "%s/ubi%d", devdir, ubinum);
	wait_path(path);
}

static int detach_dev(int u)
{
	char path[256];
	int32_t n = u;
	int fd, r;

	xfmt(path, sizeof(path), "%s/ubi_ctrl", devdir);
	fd = open(path, O_RDONLY);
	if (fd < 0)
		return -1;
	r = ioctl(fd, UBI_IOCDET_, &n);
	close(fd);
	return r;
}

/* /dev/ubiblockU_V of a volume: remove it unless mounted; 0 gone, -1 busy */
static int block_remove(int u, int v)
{
	char blk[128], path[128];
	int fd;

	xfmt(blk, sizeof(blk), "%s/ubiblock%d_%d", devdir, u, v);
	if (!exists(blk))
		return 0;
	if (is_mounted(blk))
		return -1;
	xfmt(path, sizeof(path), "%s/ubi%d_%d", devdir, u, v);
	fd = open(path, O_RDONLY);
	if (fd < 0 || ioctl(fd, UBI_IOCVOLRMBLK_, NULL) < 0) {
		if (fd >= 0)
			close(fd);
		return -1;
	}
	close(fd);
	return 0;
}

/* nothing of ours attached to mtd: the ubiblock removed and UBI detached; E_BUSY if mounted */
static int release_mtd(int mtd)
{
	int u = ubi_on_mtd(mtd), v, nvol;

	if (u < 0)
		return 0;
	v = find_vol(u, ADDON_VOL, &nvol);
	if (v >= 0 && block_remove(u, v))
		return E_BUSY;
	if (detach_dev(u))
		return E_BUSY;
	return 0;
}

static void cleanup(void)
{
	if (attached_rw >= 0) {
		detach_dev(attached_rw);
		attached_rw = -1;
	}
	if (switched_on) {
		write_file(switch_path, "0");
		switched_on = 0;
	}
}

static void switch_on(int mtd, int want_switch)
{
	if (mtd_writeable(mtd))
		return;
	if (!want_switch)
		die_code(E_REFUSED, "mtd%d is not writeable: NAND writing for %s is switched off (%s; or give --switch)",
			 mtd, ADDON_MTD, switch_path);
	if (write_file(switch_path, "1"))
		die_code(E_REFUSED, "the NAND driver refused addon_write=1 (%s: %s)", switch_path, strerror(errno));
	switched_on = 1;
	say("NAND writing switched on for %s only", ADDON_MTD);
	if (!mtd_writeable(mtd))
		die_code(E_REFUSED, "mtd%d still not writeable after the switch", mtd);
}

/* ---- classification of the raw partition (as nand/p2000-statefs.c) -------------------- */

struct part {
	int num, fd;
	struct mtd_info_user info;
	unsigned int blocks, ppb;
	unsigned char *buf;
};

static void part_open(struct part *p, int num)
{
	char path[256];

	p->num = num;
	xfmt(path, sizeof(path), "%s/mtd%dro", devdir, num);
	p->fd = open(path, O_RDONLY);
	if (p->fd < 0)
		die("%s: %s", path, strerror(errno));
	if (ioctl(p->fd, MEMGETINFO, &p->info))
		die("MEMGETINFO: %s", strerror(errno));
	if (p->info.writesize != 2048 || p->info.erasesize != 131072 || p->info.oobsize != 64 ||
	    p->info.size % p->info.erasesize)
		die("mtd%d geometry %u/%u/%u is not 2048/131072/64", num, p->info.writesize, p->info.erasesize,
		    p->info.oobsize);
	p->blocks = p->info.size / p->info.erasesize;
	p->ppb = p->info.erasesize / p->info.writesize;
	p->buf = malloc(p->info.erasesize);
	if (!p->buf)
		die("out of memory");
}

static int block_bad(struct part *p, unsigned int b)
{
	long long ofs = (long long)b * p->info.erasesize;
	int r = ioctl(p->fd, MEMGETBADBLOCK, &ofs);

	if (r < 0)
		die("MEMGETBADBLOCK %u: %s", b, strerror(errno));
	return r > 0;
}

static int all_ff(const unsigned char *b, size_t n)
{
	while (n--)
		if (*b++ != 0xff)
			return 0;
	return 1;
}

static int block_erased(struct part *p, unsigned int b)
{
	unsigned char oob[64];
	struct mtd_oob_buf ob;
	unsigned int i;

	if (pread_full(p->fd, p->buf, p->info.erasesize, b * p->info.erasesize))
		die("read mtd%d block %u", p->num, b);
	if (!all_ff(p->buf, p->info.erasesize))
		return 0;
	for (i = 0; i < p->ppb; i++) {
		memset(&ob, 0, sizeof(ob));
		ob.start = b * p->info.erasesize + i * p->info.writesize;
		ob.length = sizeof(oob);
		ob.ptr = oob;
		if (ioctl(p->fd, MEMREADOOB, &ob))
			die("MEMREADOOB: %s", strerror(errno));
		if (!all_ff(oob, sizeof(oob)))
			return 0;
	}
	return 1;
}

static int parse_vtbl(const unsigned char *v, char *names, size_t nn, unsigned int *nvol)
{
	unsigned int i;

	*nvol = 0;
	names[0] = 0;
	for (i = 0; i < VTBL_RECS; i++) {
		const unsigned char *r = v + i * VTBL_REC;
		unsigned int nl = r[14] << 8 | r[15];

		if (ubi_crc(r, VTBL_REC - 4) != be32(r + VTBL_REC - 4))
			return 0;
		if (be32(r) == 0)
			continue;
		if (nl == 0 || nl > 127)
			return 0;
		(*nvol)++;
		if (strlen(names) + nl + 2 < nn) {
			size_t l = strlen(names);

			if (l) {
				names[l++] = ',';
				names[l] = 0;
			}
			memcpy(names + l, r + 16, nl);
			names[l + nl] = 0;
		}
	}
	return 1;
}

static int classify(struct part *p, unsigned int *erased, unsigned int *bad)
{
	unsigned char *pg = malloc(4096), *vt = malloc(VTBL_REC * VTBL_RECS);
	unsigned int b, layout_ok = 0, nvol_seen = 0, ubi = 0, nonubi = 0, ec_only = 0;
	char vols[256] = "";

	if (!pg || !vt)
		die("out of memory");
	*erased = *bad = 0;
	for (b = 0; b < p->blocks; b++) {
		unsigned long base = b * p->info.erasesize;
		uint32_t vid_off, data_off;
		const unsigned char *vid;

		if (block_bad(p, b)) {
			(*bad)++;
			continue;
		}
		if (pread_full(p->fd, pg, 4096, base))
			die("read mtd%d block %u", p->num, b);
		if (all_ff(pg, 2048)) {
			if (block_erased(p, b))
				(*erased)++;
			else
				nonubi++;
			continue;
		}
		if (be32(pg) != EC_MAGIC || pg[4] != 1 || ubi_crc(pg, 60) != be32(pg + 60)) {
			nonubi++;
			continue;
		}
		vid_off = be32(pg + 16);
		data_off = be32(pg + 20);
		if (vid_off < 64 || vid_off + 64 > 4096 || data_off < vid_off + 64 ||
		    data_off + VTBL_REC * VTBL_RECS > p->info.erasesize) {
			nonubi++;
			continue;
		}
		vid = pg + vid_off;
		if (all_ff(vid, 64)) {
			if (pread_full(p->fd, p->buf, p->info.erasesize, base))
				die("read mtd%d block %u", p->num, b);
			if (all_ff(p->buf + vid_off, p->info.erasesize - vid_off))
				ec_only++;
			else
				ubi++;
			continue;
		}
		ubi++;
		if (be32(vid) != VID_MAGIC || ubi_crc(vid, 60) != be32(vid + 60))
			continue;
		if (be32(vid + 8) == LAYOUT_VOL_ID) {
			char names[256];
			unsigned int nvol;

			if (pread_full(p->fd, vt, VTBL_REC * VTBL_RECS, base + data_off))
				die("read mtd%d block %u", p->num, b);
			if (parse_vtbl(vt, names, sizeof(names), &nvol)) {
				if (!layout_ok || nvol > nvol_seen) {
					xfmt(vols, sizeof(vols), "%s", names);
					nvol_seen = nvol;
				}
				layout_ok = 1;
			}
		}
	}
	free(pg);
	free(vt);
	if (layout_ok)
		return nvol_seen == 0 ? C_NOVOL : nvol_seen == 1 && !strcmp(vols, ADDON_VOL) ? C_OURS : C_FOREIGN;
	if (!ubi && !nonubi && !ec_only)
		return C_EMPTY;
	if (!ubi && !nonubi)
		return C_BLANK;
	return C_FOREIGN;
}

static const char *cname(int c)
{
	return c == C_OURS ? "ours" : c == C_EMPTY ? "empty" : c == C_BLANK ? "blank-ubi" :
	       c == C_NOVOL ? "ours-novol" : "foreign";
}

/* quick: does any good block start with a valid EC header? (boot path: reads page 0 only) */
static int any_ec(int mtd)
{
	struct part p;
	unsigned int b;
	int found = 0;

	part_open(&p, mtd);
	for (b = 0; b < p.blocks && !found; b++) {
		if (block_bad(&p, b))
			continue;
		if (pread_full(p.fd, p.buf, 64, b * p.info.erasesize))
			continue;
		found = be32(p.buf) == EC_MAGIC && p.buf[4] == 1 && ubi_crc(p.buf, 60) == be32(p.buf + 60);
	}
	close(p.fd);
	free(p.buf);
	return found;
}

/* ---- the installed addon --------------------------------------------------------------- */

struct installed {
	int ubi, vol;
	unsigned long data_bytes;
	uint64_t size;
	unsigned char *manifest;
	size_t mlen;
	unsigned char sig[64];
	struct manifest mf;
};

/*
 * The volume of an attached device: present, static, complete, its trailer
 * and manifest signed and compatible. full: also the payload's SHA-512.
 */
static int installed_read(int u, struct installed *in, int full, char *why, size_t wn)
{
	char path[256], buf[64];
	unsigned char t[TRAILER_SIZE], sb[96];
	int nvol, fd;
	unsigned long mo;

	memset(in, 0, sizeof(*in));
	in->ubi = u;
	in->vol = find_vol(u, ADDON_VOL, &nvol);
	if (nvol == 0) {
		xfmt(why, wn, "ubi%d has no volume (formatted, nothing installed)", u);
		return E_NONE;
	}
	if (in->vol < 0 || nvol != 1) {
		xfmt(why, wn, "ubi%d holds %d volumes, not only %s", u, nvol, ADDON_VOL);
		return E_FOREIGN;
	}
	xfmt(path, sizeof(path), "%s/class/ubi/ubi%d_%d/type", sysdir, u, in->vol);
	if (read_file(path, buf, sizeof(buf)) || strcmp(buf, "static")) {
		xfmt(why, wn, "volume %s is not static", ADDON_VOL);
		return E_FOREIGN;
	}
	if (sys_ul("%s/class/ubi/ubi%d_%d/upd_marker", u, in->vol) != 0) {
		xfmt(why, wn, "volume %s: update incomplete (interrupted install)", ADDON_VOL);
		return E_INCOMPLETE;
	}
	if (sys_ul("%s/class/ubi/ubi%d_%d/corrupted", u, in->vol) != 0) {
		xfmt(why, wn, "volume %s is corrupted", ADDON_VOL);
		return E_INCOMPLETE;
	}
	in->data_bytes = sys_ul("%s/class/ubi/ubi%d_%d/data_bytes", u, in->vol);
	if (in->data_bytes == 0) {
		xfmt(why, wn, "volume %s is empty (cleared or never installed)", ADDON_VOL);
		return E_NONE;
	}
	if (in->data_bytes == (unsigned long)-1 || in->data_bytes < 4096 + TRAILER_SIZE) {
		xfmt(why, wn, "volume %s: %lu bytes", ADDON_VOL, in->data_bytes);
		return E_INCOMPLETE;
	}
	xfmt(path, sizeof(path), "%s/ubi%d_%d", devdir, u, in->vol);
	fd = open(path, O_RDONLY);
	if (fd < 0)
		die("%s: %s", path, strerror(errno));
	if (pread_full(fd, t, TRAILER_SIZE, in->data_bytes - TRAILER_SIZE)) {
		close(fd);
		xfmt(why, wn, "volume %s: trailer unreadable", ADDON_VOL);
		return E_INCOMPLETE;
	}
	in->size = le32(t + 28);
	in->mlen = le32(t + 24);
	mo = le32(t + 20);
	if (memcmp(t, TRAILER_MAGIC, 16) || le32(t + 16) != 1 || ubi_crc(t, 60) != le32(t + 60) ||
	    in->mlen == 0 || in->mlen > MAX_MANIFEST || mo != meta_off(in->size) ||
	    le32(t + 32) != in->data_bytes || vol_total(in->size, in->mlen) != in->data_bytes) {
		close(fd);
		xfmt(why, wn, "volume %s: no valid trailer", ADDON_VOL);
		return E_INCOMPLETE;
	}
	in->manifest = malloc(in->mlen + 1);
	if (!in->manifest)
		die("out of memory");
	if (pread_full(fd, in->manifest, in->mlen, mo) || pread_full(fd, in->sig, 64, mo + in->mlen) ||
	    pread_full(fd, sb, sizeof(sb), 0)) {
		close(fd);
		xfmt(why, wn, "volume %s: unreadable", ADDON_VOL);
		return E_INCOMPLETE;
	}
	in->manifest[in->mlen] = 0;
	if (manifest_check(in->manifest, in->mlen, in->sig, &in->mf, why, wn)) {
		close(fd);
		return E_REFUSED;
	}
	if (in->mf.size != in->size) {
		close(fd);
		xfmt(why, wn, "volume %s: payload size differs from its manifest", ADDON_VOL);
		return E_INCOMPLETE;
	}
	if (squashfs_check(sb, in->size, why, wn)) {
		close(fd);
		return E_REFUSED;
	}
	if (full) {
		crypto_sha512_ctx c;
		unsigned char *b = malloc(65536), h[64];
		unsigned long left = in->size, o = 0;

		if (!b)
			die("out of memory");
		crypto_sha512_init(&c);
		while (left) {
			size_t m = left < 65536 ? left : 65536;

			if (pread_full(fd, b, m, o)) {
				close(fd);
				xfmt(why, wn, "volume %s: payload unreadable at %lu", ADDON_VOL, o);
				return E_INCOMPLETE;
			}
			crypto_sha512_update(&c, b, m);
			left -= m;
			o += m;
		}
		crypto_sha512_final(&c, h);
		free(b);
		if (memcmp(h, in->mf.sha512, 64)) {
			close(fd);
			xfmt(why, wn, "volume %s: payload SHA-512 differs from its manifest", ADDON_VOL);
			return E_INCOMPLETE;
		}
	}
	close(fd);
	return E_OK;
}

static void print_manifest(const char *what, const struct manifest *mf, uint64_t size)
{
	say("%s: version %s, build %s, payload %s bytes, %u files, kernel %s", what, u64s(mf->version),
	    mf->build[0] ? mf->build : "-", u64s(size), mf->nfiles, mf->kernel_id);
}

/* ---- commands ------------------------------------------------------------------------- */

static int addon_mtd_or_none(void)
{
	int m = mtd_by_name(ADDON_MTD);

	if (m < 0) {
		say("no %s partition (the NAND driver did not split rootfs, or an older kernel)", ADDON_MTD);
		exit(E_NONE);
	}
	return m;
}

static int cmd_verify(const char *path)
{
	struct pkg k;
	char why[400];

	if (pkg_open(&k, path, 1, why, sizeof(why))) {
		say("refused: %s", why);
		return E_REFUSED;
	}
	print_manifest("package ok", &k.mf, k.mf.size);
	say("volume would hold %lu bytes (limit %lu)", vol_total(k.mf.size, k.mlen), MAX_PAYLOAD);
	return E_OK;
}

static int cmd_status(void)
{
	struct part p;
	struct installed in;
	char why[400];
	unsigned int erased, bad;
	int m = addon_mtd_or_none(), u, cls, rc;

	part_open(&p, m);
	say("partition mtd%d %s: %u blocks, %s, addon_write %s", m, ADDON_MTD, p.blocks,
	    mtd_writeable(m) ? "WRITEABLE" : "read-only", mtd_writeable(m) ? "on" : "off");
	u = ubi_on_mtd(m);
	if (u < 0) {
		cls = classify(&p, &erased, &bad);
		say("contents: %s (%u erased, %u bad blocks); not attached", cname(cls), erased, bad);
		return cls == C_FOREIGN ? E_FOREIGN : E_OK;
	}
	say("attached as ubi%d (%s)", u, sys_ul("%s/class/ubi/ubi%d/ro_mode", u, 0) == 1 ? "read-only" : "read-write");
	rc = installed_read(u, &in, 0, why, sizeof(why));
	if (rc)
		say("installed: none usable: %s", why);
	else
		print_manifest("installed", &in.mf, in.size);
	return rc == E_REFUSED || rc == E_INCOMPLETE ? rc : E_OK;
}

static int cmd_check(int block, int full)
{
	struct installed in;
	char why[400], path[256];
	int m, u, rc, attached = 0;

	if (load_pubkey(why, sizeof(why))) {
		say("not used: %s", why);
		return E_NONE;
	}
	m = addon_mtd_or_none();
	u = ubi_on_mtd(m);
	if (u >= 0 && sys_ul("%s/class/ubi/ubi%d/ro_mode", u, 0) != 1)
		die_code(E_REFUSED, "ubi%d (on mtd%d) is attached read-write: the boot check uses read-only attachments only", u, m);
	if (u < 0) {
		if (mtd_writeable(m))
			die_code(E_REFUSED, "addon_write is on: the boot check attaches read-only only");
		if (!any_ec(m)) {
			say("not used: %s is empty", ADDON_MTD);
			return E_NONE;
		}
		attach(m);
		u = ubinum;
		attached = 1;
		if (sys_ul("%s/class/ubi/ubi%d/ro_mode", u, 0) != 1) {
			detach_dev(u);
			die("ubi%d is not read-only: refused", u);
		}
	}
	rc = installed_read(u, &in, full, why, sizeof(why));
	if (rc) {
		say("not used: %s", why);
		if (attached)
			detach_dev(u);
		return rc;
	}
	print_manifest("addon ok", &in.mf, in.size);
	if (block) {
		struct p2000_ubi_blkcreate_req r;
		int fd;

		xfmt(path, sizeof(path), "%s/ubiblock%d_%d", devdir, u, in.vol);
		if (!exists(path)) {
			char vp[128];

			xfmt(vp, sizeof(vp), "%s/ubi%d_%d", devdir, u, in.vol);
			memset(&r, 0, sizeof(r));
			fd = open(vp, O_RDONLY);
			if (fd < 0 || ioctl(fd, UBI_IOCVOLCRBLK_, &r) < 0) {
				say("not used: creating the ubiblock of %s failed: %s", vp, strerror(errno));
				if (fd >= 0)
					close(fd);
				if (attached)
					detach_dev(u);
				return E_ERR;
			}
			close(fd);
			wait_path(path);
		}
		say("result ok version=%s block=%s", u64s(in.mf.version), path);
	} else {
		say("result ok version=%s", u64s(in.mf.version));
	}
	return E_OK;
}

static int cmd_detach(void)
{
	int m = addon_mtd_or_none(), rc = release_mtd(m);

	if (rc)
		say("busy: the addon is mounted (nothing detached)");
	else
		say("detached (nothing attached to mtd%d any more)", m);
	return rc;
}

static int cmd_attach_ro(const char *name)
{
	int m = mtd_by_name(name), u;

	if (m < 0) {
		say("no MTD partition %s", name);
		return E_NONE;
	}
	u = ubi_on_mtd(m);
	if (u >= 0) {
		if (sys_ul("%s/class/ubi/ubi%d/ro_mode", u, 0) != 1)
			die_code(E_REFUSED, "mtd%d %s is attached read-write as ubi%d", m, name, u);
		say("mtd%d %s already attached read-only as ubi%d", m, name, u);
		return E_OK;
	}
	if (mtd_writeable(m))
		die_code(E_REFUSED, "mtd%d %s is writeable: attach-ro refused", m, name);
	attach(m);
	if (sys_ul("%s/class/ubi/ubi%d/ro_mode", ubinum, 0) != 1) {
		detach_dev(ubinum);
		die("ubi%d is not read-only: detached", ubinum);
	}
	say("mtd%d %s attached read-only as ubi%d", m, name, ubinum);
	return E_OK;
}

static int cmd_clear(int want_switch)
{
	struct part p;
	unsigned int erased, bad, b, n = 0;
	int m = addon_mtd_or_none(), cls, fd;
	char path[256];

	if (release_mtd(m))
		die_code(E_BUSY, "the addon is in use (mounted): boot with p2000-addon.off on the stick first");
	part_open(&p, m);
	cls = classify(&p, &erased, &bad);
	say("contents: %s (%u erased, %u bad blocks)", cname(cls), erased, bad);
	if (cls == C_EMPTY) {
		say("nothing to clear");
		return E_OK;
	}
	if (cls == C_FOREIGN)
		die_code(E_FOREIGN, "mtd%d holds data that is not ours: nothing erased", m);
	switch_on(m, want_switch);
	xfmt(path, sizeof(path), "%s/mtd%d", devdir, m);
	fd = open(path, O_RDWR);
	if (fd < 0)
		die("%s: %s", path, strerror(errno));
	for (b = 0; b < p.blocks; b++) {
		struct erase_info_user e = { .start = b * p.info.erasesize, .length = p.info.erasesize };

		if (block_bad(&p, b))
			continue;
		if (ioctl(fd, MEMERASE, &e))
			die("erasing block %u: %s", b, strerror(errno));
		n++;
	}
	close(fd);
	cleanup();
	cls = classify(&p, &erased, &bad);
	say("cleared: %u blocks erased; contents now %s", n, cname(cls));
	return cls == C_EMPTY ? E_OK : E_ERR;
}

static int cmd_install(const char *pkgpath, int want_switch)
{
	struct pkg k;
	struct installed in;
	struct part p;
	char why[400], path[256];
	unsigned char *buf, t[TRAILER_SIZE];
	unsigned int erased, bad;
	unsigned long total, left, o, written = 0, cut = (unsigned long)-1, avail, lebsz, maxb;
	int m, u, v, nvol, cls, fd, rc;
	const char *cuts = getenv("P2000_OTA_CUT");

	if (pkg_open(&k, pkgpath, 1, why, sizeof(why))) {
		say("refused: %s", why);
		return E_REFUSED;
	}
	print_manifest("package ok", &k.mf, k.mf.size);
	total = vol_total(k.mf.size, k.mlen);
	m = addon_mtd_or_none();
	u = ubi_on_mtd(m);
	if (u >= 0) {
		v = find_vol(u, ADDON_VOL, &nvol);
		xfmt(path, sizeof(path), "%s/ubiblock%d_%d", devdir, u, v);
		if (v >= 0 && exists(path) && is_mounted(path))
			die_code(E_BUSY, "the addon is in use (mounted): boot with p2000-addon.off on the stick, or install from the stick at boot");
	}
	if (release_mtd(m))
		die_code(E_BUSY, "the addon is in use (mounted)");
	/* only an empty partition, an interrupted format or ours is written (a read-only scan first) */
	part_open(&p, m);
	cls = classify(&p, &erased, &bad);
	close(p.fd);
	free(p.buf);
	say("partition mtd%d: %s (%u erased, %u bad blocks)", m, cname(cls), erased, bad);
	if (cls == C_FOREIGN)
		die_code(E_FOREIGN, "mtd%d holds data that is not ours: nothing written (p2000-ota clear refuses it too)", m);
	/* what is installed now: the downgrade rule, and nothing to do for the same package */
	if (cls == C_OURS) {
		attach(m);
		u = ubinum;
		rc = installed_read(u, &in, 0, why, sizeof(why));
		if (rc == E_OK) {
			print_manifest("installed", &in.mf, in.size);
			if (in.mlen == k.mlen && !memcmp(in.manifest, k.manifest, k.mlen) && !memcmp(in.sig, k.sig, 64)) {
				rc = installed_read(u, &in, 1, why, sizeof(why));
				if (rc == E_OK) {
					detach_dev(u);
					say("already installed (same signed manifest, payload verified): nothing written");
					return E_OK;
				}
				say("the same package is installed but damaged (%s): writing it again", why);
			} else if (!k.mf.allow_downgrade && k.mf.version <= in.mf.version) {
				detach_dev(u);
				say("refused: version %s is not newer than the installed %s (the manifest does not allow a downgrade)",
				    u64s(k.mf.version), u64s(in.mf.version));
				return E_REFUSED;
			}
		} else {
			say("installed: none usable (%s)", why);
		}
		if (detach_dev(u))
			die("detaching ubi%d: %s", u, strerror(errno));
	}
	switch_on(m, want_switch);
	if (cls == C_BLANK) {
		/* EC headers only: erase them so that UBI formats a clean device */
		unsigned int b;

		xfmt(path, sizeof(path), "%s/mtd%d", devdir, m);
		fd = open(path, O_RDWR);
		part_open(&p, m);
		for (b = 0; fd >= 0 && b < p.blocks; b++) {
			struct erase_info_user e = { .start = b * p.info.erasesize, .length = p.info.erasesize };

			if (block_bad(&p, b) || pread_full(p.fd, p.buf, 2048, b * p.info.erasesize) || all_ff(p.buf, 2048))
				continue;
			if (ioctl(fd, MEMERASE, &e))
				die("erasing block %u: %s", b, strerror(errno));
		}
		if (fd >= 0)
			close(fd);
	}
	attach(m);
	attached_rw = ubinum;
	u = ubinum;
	if (getenv("P2000_OTA_POWERCUT")) {
		char mn[16] = "", mx[16] = "";
		const char *pc = getenv("P2000_OTA_POWERCUT"), *sp = strchr(pc, ' ');

		if (sp && (size_t)(sp - pc) < sizeof(mn)) {
			memcpy(mn, pc, sp - pc);
			xfmt(mx, sizeof(mx), "%s", sp + 1);
		}
		xfmt(path, sizeof(path), "%s/kernel/debug/ubi/ubi%d/tst_emulate_power_cut_min", sysdir, u);
		if (write_file(path, mn))
			die("test hook: %s: %s", path, strerror(errno));
		xfmt(path, sizeof(path), "%s/kernel/debug/ubi/ubi%d/tst_emulate_power_cut_max", sysdir, u);
		write_file(path, mx);
		xfmt(path, sizeof(path), "%s/kernel/debug/ubi/ubi%d/tst_emulate_power_cut", sysdir, u);
		write_file(path, "3");
		say("test hook: UBI power cut emulation after %s..%s writes", mn, mx);
	}
	if (sys_ul("%s/class/ubi/ubi%d/ro_mode", u, 0) == 1)
		die("ubi%d attached read-only although mtd%d is writeable", u, m);
	v = find_vol(u, ADDON_VOL, &nvol);
	if (v < 0) {
		struct p2000_ubi_mkvol_req mk;

		if (nvol)
			die("ubi%d has %d volumes but none called %s", u, nvol, ADDON_VOL);
		avail = sys_ul("%s/class/ubi/ubi%d/avail_eraseblocks", u, 0);
		lebsz = sys_ul("%s/class/ubi/ubi%d/eraseblock_size", u, 0);
		if (avail == (unsigned long)-1 || lebsz == (unsigned long)-1 || !avail)
			die("ubi%d: no LEBs available", u);
		memset(&mk, 0, sizeof(mk));
		mk.vol_id = UBI_VOL_NUM_AUTO_;
		mk.alignment = 1;
		mk.bytes = (int64_t)avail * lebsz;
		mk.vol_type = UBI_STATIC_VOLUME_;
		mk.flags = UBI_VOL_SKIP_CRC_CHECK_FLG_;
		mk.name_len = strlen(ADDON_VOL);
		memcpy(mk.name, ADDON_VOL, mk.name_len);
		xfmt(path, sizeof(path), "%s/ubi%d", devdir, u);
		fd = open(path, O_RDONLY);
		if (fd < 0 || ioctl(fd, UBI_IOCMKVOL_, &mk) < 0)
			die("creating the static volume %s on ubi%d: %s", ADDON_VOL, u, strerror(errno));
		close(fd);
		v = find_vol(u, ADDON_VOL, &nvol);
		if (v < 0)
			die("volume %s not visible after creation", ADDON_VOL);
		say("created the static volume %s: %lu LEBs of %lu bytes", ADDON_VOL, avail, lebsz);
	}
	maxb = sys_ul("%s/class/ubi/ubi%d_%d/reserved_ebs", u, v) * sys_ul("%s/class/ubi/ubi%d_%d/usable_eb_size", u, v);
	if (total > maxb)
		die_code(E_REFUSED, "the package needs %lu bytes, the volume holds %lu", total, maxb);
	/* the update: UBI sets the update marker now and clears it after the last byte */
	xfmt(path, sizeof(path), "%s/ubi%d_%d", devdir, u, v);
	fd = open(path, O_RDWR);
	if (fd < 0)
		die("%s: %s", path, strerror(errno));
	{
		int64_t bytes = total;

		if (ioctl(fd, UBI_IOCVOLUP_, &bytes) < 0)
			die("starting the volume update: %s", strerror(errno));
	}
	if (cuts)
		cut = strtoul(cuts, NULL, 0);
	buf = malloc(65536);
	if (!buf)
		die("out of memory");
#define PUT(ptr, len) do { size_t l_ = (len); const unsigned char *s_ = (ptr); \
		if (written + l_ > cut) l_ = cut - written; \
		if (l_ && write_full(fd, s_, l_)) die("writing the volume at %lu: %s", written, strerror(errno)); \
		written += l_; \
		if (written >= cut) { close(fd); say("test hook: update stopped after %lu of %lu bytes", written, total); \
			cleanup(); exit(E_INCOMPLETE); } } while (0)
	left = k.payload_len;
	o = k.payload_off;
	while (left) {
		size_t n = left < 65536 ? left : 65536;

		if (pread_full(k.fd, buf, n, o))
			die("reading the package");
		PUT(buf, n);
		left -= n;
		o += n;
	}
	memset(buf, 0, 4096);
	PUT(buf, meta_off(k.mf.size) - k.mf.size);
	PUT(k.manifest, k.mlen);
	PUT(k.sig, 64);
	make_trailer(t, k.mf.size, k.mlen);
	PUT(t, TRAILER_SIZE);
#undef PUT
	if (close(fd))
		die("finishing the volume update: %s", strerror(errno));
	free(buf);
	say("volume written: %lu bytes", written);
	/* read back: the whole payload's SHA-512, the manifest, the signature */
	rc = installed_read(u, &in, 1, why, sizeof(why));
	if (rc != E_OK || in.mlen != k.mlen || memcmp(in.manifest, k.manifest, k.mlen) || memcmp(in.sig, k.sig, 64)) {
		int64_t zero = 0;

		say("READ-BACK FAILED (%s): emptying the volume", rc ? why : "manifest differs");
		fd = open(path, O_RDWR);
		if (fd < 0 || ioctl(fd, UBI_IOCVOLUP_, &zero) < 0)
			say("emptying failed too: %s (the boot check refuses it: no valid trailer)", strerror(errno));
		if (fd >= 0)
			close(fd);
		die("install failed");
	}
	say("read back: payload SHA-512, manifest and signature equal");
	cleanup();	/* detach, then addon_write off */
	print_manifest("installed", &k.mf, k.mf.size);
	return E_OK;
}

int main(int argc, char **argv)
{
	int i = 1, sw = 0, block = 0, full = 0;
	const char *cmd;

#ifndef P2000_NOLIBC
	setvbuf(stdout, NULL, _IOLBF, 0);
#endif
	crc_init();
	if (getenv("P2000_OTA_SYS"))
		sysdir = getenv("P2000_OTA_SYS");
	if (getenv("P2000_OTA_DEV"))
		devdir = getenv("P2000_OTA_DEV");
	if (getenv("P2000_OTA_SWITCH"))
		switch_path = getenv("P2000_OTA_SWITCH");
	if (getenv("P2000_OTA_KERNEL_ID"))
		kid_path = getenv("P2000_OTA_KERNEL_ID");
	if (getenv("P2000_OTA_MTD"))
		ADDON_MTD = getenv("P2000_OTA_MTD");
	while (i + 1 < argc && argv[i][0] == '-' && argv[i][1] == '-') {
		if (!strcmp(argv[i], "--root"))
			rootdir = argv[i + 1];
		else if (!strcmp(argv[i], "--ubi"))
			ubinum = atoi(argv[i + 1]);
		else
			break;
		i += 2;
	}
	if (i >= argc)
		goto usage;
	cmd = argv[i++];
	for (; i < argc && argv[i][0] == '-' && argv[i][1] == '-'; i++) {
		if (!strcmp(argv[i], "--switch"))
			sw = 1;
		else if (!strcmp(argv[i], "--block"))
			block = 1;
		else if (!strcmp(argv[i], "--full"))
			full = 1;
		else
			goto usage;
	}
	if (ubinum < 0 || ubinum > 31)
		goto usage;
	if (!strcmp(cmd, "selftest") && i == argc) {
		int bad = selftest();

		say("Ed25519 RFC 8032 vectors: %s", bad ? "FAILED" : "ok");
		return bad ? E_ERR : E_OK;
	}
	if (!strcmp(cmd, "status") && i == argc)
		return cmd_status();
	if (!strcmp(cmd, "verify") && i + 1 == argc)
		return cmd_verify(argv[i]);
	if (!strcmp(cmd, "install") && i + 1 == argc)
		return cmd_install(argv[i], sw);
	if (!strcmp(cmd, "clear") && i == argc)
		return cmd_clear(sw);
	if (!strcmp(cmd, "check") && i == argc)
		return cmd_check(block, full);
	if (!strcmp(cmd, "detach") && i == argc)
		return cmd_detach();
	if (!strcmp(cmd, "attach-ro") && i + 1 == argc)
		return cmd_attach_ro(argv[i]);
	if (!strcmp(cmd, "detach-ubi") && i == argc) {
		if (detach_dev(ubinum))
			die("detach ubi%d: %s", ubinum, strerror(errno));
		say("ubi%d detached", ubinum);
		return E_OK;
	}
usage:
	fprintf(stderr, "usage: p2000-ota [--root DIR] [--ubi N] status | verify PKG | install [--switch] PKG | "
		"clear [--switch] | check [--block] [--full] | detach | attach-ro NAME | detach-ubi | selftest\n");
	return E_USAGE;
}
