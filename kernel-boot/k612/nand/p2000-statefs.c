// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Yoni Gozman
/*
 * p2000-statefs: the OpenP2000 state partition in NAND (research/persistent-state.md).
 * Static ARM binary in the install-nand initramfs (/bin/p2000-statefs).
 *
 *   p2000-statefs check NAME
 *       Read-only. Classifies the MTD partition NAME (by /proc/mtd name) and
 *       prints one line "state: CLASS ...". Exit status:
 *         0 ours        a UBI layout volume whose only volume is NAME's volume
 *                       (VOLNAME, default "p2000-state")
 *         3 empty       every good block reads erased (all pages, data and OOB)
 *         4 blank-ubi   no layout volume, only blocks that are erased or carry
 *                       a UBI erase-counter header and nothing else (an
 *                       interrupted first format: no data can be in it)
 *         6 ours-novol  a UBI layout volume with no volume (first format done,
 *                       volume not yet created)
 *         5 foreign     anything else: NOTHING may be written
 *         1 error
 *   p2000-statefs up NAME UBINUM VOLNAME
 *       check, then: foreign -> refused (exit 5, nothing written); blank-ubi ->
 *       its header-only blocks are erased (then it must check empty); attach
 *       through /dev/ubi_ctrl as ubiUBINUM (UBI formats an empty partition
 *       itself), create the dynamic volume VOLNAME over all available LEBs if
 *       the device has no volume. Prints "state: up ubiN:VOLNAME (new|kept) ...".
 *   p2000-statefs detach UBINUM
 *   p2000-statefs wipe NAME
 *       Erase every good block of NAME, only if it checks ours, ours-novol or
 *       blank-ubi (never foreign) and is not attached: forgets the flash
 *       state (paired phones and all); the next start creates it anew.
 *   p2000-statefs blocktest NAME BLOCK
 *       On-unit rehearsal of the write path (section 7, step 3): only if the
 *       whole partition checks empty and BLOCK is good. Erases BLOCK, programs
 *       its 64 pages with a fixed pattern (ECC), reads them back and compares,
 *       prints the ECC counters and the raw OOB of page 0 (hex), erases BLOCK
 *       again and checks that the partition is empty once more.
 *
 * Only these MTD/UBI operations are used: read, MEMGETINFO, MEMGETBADBLOCK,
 * ECCGETSTATS, MEMREADOOB (all on /dev/mtdNro), MEMERASE and write (only on
 * /dev/mtdN of NAME, only for blank-ubi, wipe and blocktest), UBI_IOCATT/UBI_IOCDET
 * (/dev/ubi_ctrl) and UBI_IOCMKVOL (/dev/ubiN). The NAND driver itself
 * refuses any program or erase outside p2000-state.
 *
 * Test hooks (environment): P2000_STATEFS_VID (VID header offset for
 * UBI_IOCATT, default 0 = the driver's; nandsim needs 2048),
 * P2000_STATEFS_NOMKVOL (up attaches but creates no volume: the state of a
 * power cut between the first format and the volume's creation),
 * P2000_STATEFS_SYS (default /sys), P2000_STATEFS_DEV (default /dev).
 */
#ifndef P2000_NOLIBC
/* host build (tests); the unit's binary is built with the kernel's nolibc (-DP2000_NOLIBC) */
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

/* include/uapi/mtd/ubi-user.h of 6.12, defined here so that older toolchain headers do not matter */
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
#define UBI_IOCATT_ _IOW('o', 64, struct p2000_ubi_attach_req)
#define UBI_IOCDET_ _IOW('o', 65, int32_t)
#define UBI_IOCMKVOL_ _IOW('o', 0, struct p2000_ubi_mkvol_req)
#define UBI_VOL_NUM_AUTO_ (-1)
#define UBI_DYNAMIC_VOLUME_ 3

#define EC_MAGIC 0x55424923u		/* "UBI#" */
#define VID_MAGIC 0x55424921u		/* "UBI!" */
#define LAYOUT_VOL_ID 0x7fffefffu
#define VTBL_REC 172
#define VTBL_RECS 128
#define MAX_BEB_PER1024 2		/* 2 PEBs reserved for bad blocks (25-PEB partition) */

enum { C_OURS = 0, C_ERROR = 1, C_EMPTY = 3, C_BLANK = 4, C_FOREIGN = 5, C_NOVOL = 6 };
static const char *cname(int c)
{
	switch (c) {
	case C_OURS: return "ours";
	case C_EMPTY: return "empty";
	case C_BLANK: return "blank-ubi";
	case C_NOVOL: return "ours-novol";
	case C_FOREIGN: return "foreign";
	default: return "error";
	}
}

static const char *sysdir = "/sys", *devdir = "/dev";

static void die(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	fputs("state: error: ", stdout);
	vfprintf(stdout, fmt, ap);
	fputc('\n', stdout);
	va_end(ap);
	exit(C_ERROR);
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
/* Linux crc32_le(UBI_CRC32_INIT = ~0, ...), no final inversion: as UBI computes it. */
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
	while (r > 0 && (buf[r - 1] == '\n' || buf[r - 1] == ' '))
		buf[--r] = 0;
	return 0;
}

/* The MTD number of the partition called name (not the ro alias). */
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

static unsigned long sys_ul(const char *fmt, int n)
{
	char path[256], buf[64];

	xfmt(path, sizeof(path), fmt, sysdir, n);
	if (read_file(path, buf, sizeof(buf)))
		return (unsigned long)-1;
	return strtoul(buf, NULL, 0);
}

static unsigned long sys_path_ul(const char *path)
{
	char buf[64];

	if (read_file(path, buf, sizeof(buf)))
		return (unsigned long)-1;
	return strtoul(buf, NULL, 0);
}

struct part {
	int num;
	int fd;			/* /dev/mtdNro */
	struct mtd_info_user info;
	unsigned int blocks, pages_per_block;
	unsigned char *buf;	/* one block */
};

static void part_open(struct part *p, const char *name)
{
	char path[256];

	p->num = mtd_by_name(name);
	if (p->num < 0)
		die("no MTD partition %s", name);
	xfmt(path, sizeof(path), "%s/mtd%dro", devdir, p->num);
	p->fd = open(path, O_RDONLY);
	if (p->fd < 0)
		die("%s: %s", path, strerror(errno));
	if (ioctl(p->fd, MEMGETINFO, &p->info))
		die("MEMGETINFO: %s", strerror(errno));
	if (p->info.type != MTD_NANDFLASH && p->info.type != MTD_MLCNANDFLASH)
		die("mtd%d is not NAND", p->num);
	if (p->info.writesize != 2048 || p->info.erasesize != 131072 || p->info.oobsize != 64 ||
	    p->info.size % p->info.erasesize)
		die("mtd%d geometry %u/%u/%u is not 2048/131072/64", p->num, p->info.writesize,
		    p->info.erasesize, p->info.oobsize);
	p->blocks = p->info.size / p->info.erasesize;
	p->pages_per_block = p->info.erasesize / p->info.writesize;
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

/* lseek + read: offsets inside a partition of a few MiB */
static void pread_all(struct part *p, void *buf, size_t n, off_t ofs)
{
	unsigned char *b = buf;
	ssize_t r;

	if (lseek(p->fd, ofs, SEEK_SET) != ofs)
		die("seek mtd%d to %lu: %s", p->num, (unsigned long)ofs, strerror(errno));
	while (n) {
		r = read(p->fd, b, n);
		if (r <= 0)
			die("read mtd%d at %lu: %s", p->num, (unsigned long)ofs, r < 0 ? strerror(errno) : "short");
		b += r;
		n -= r;
	}
}

static int pwrite_all(int fd, const void *buf, size_t n, off_t ofs)
{
	const unsigned char *b = buf;
	ssize_t r;

	if (lseek(fd, ofs, SEEK_SET) != ofs)
		return -1;
	while (n) {
		r = write(fd, b, n);
		if (r <= 0)
			return -1;
		b += r;
		n -= r;
	}
	return 0;
}

static int all_ff(const unsigned char *b, size_t n)
{
	while (n--)
		if (*b++ != 0xff)
			return 0;
	return 1;
}

/* Every page of block b erased: data (ECC read) and OOB (raw). */
static int block_erased(struct part *p, unsigned int b)
{
	unsigned char oob[64];
	struct mtd_oob_buf ob;
	unsigned int i;

	pread_all(p, p->buf, p->info.erasesize, (off_t)b * p->info.erasesize);
	if (!all_ff(p->buf, p->info.erasesize))
		return 0;
	for (i = 0; i < p->pages_per_block; i++) {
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

struct verdict {
	int cls;
	unsigned int bad, erased, ec_only, ubi, nonubi, layout_pebs, seqs;
	uint32_t image_seq;
	char vols[256];		/* names found in the layout volume */
	unsigned int failed;	/* ECC failures while reading */
};

/* Valid vtbl at data_offset of a layout PEB: every record's CRC holds. Collects names. */
static int parse_vtbl(const unsigned char *v, size_t n, char *names, size_t nn, unsigned int *nvol)
{
	unsigned int i, recs = n / VTBL_REC < VTBL_RECS ? n / VTBL_REC : VTBL_RECS;

	*nvol = 0;
	names[0] = 0;
	for (i = 0; i < recs; i++) {
		const unsigned char *r = v + i * VTBL_REC;
		unsigned int nl = r[14] << 8 | r[15];

		if (ubi_crc(r, VTBL_REC - 4) != be32(r + VTBL_REC - 4))
			return 0;
		if (be32(r) == 0)	/* reserved_pebs 0: empty record */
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

static void classify(struct part *p, const char *volname, struct verdict *v)
{
	struct mtd_ecc_stats s0, s1;
	unsigned char *pg = malloc(p->info.writesize * 2), *vt = malloc(VTBL_REC * VTBL_RECS);
	unsigned int b, layout_ok = 0, nvol_seen = 0, blank_only = 1;
	int have_seq = 0;

	if (!pg || !vt)
		die("out of memory");
	memset(v, 0, sizeof(*v));
	if (ioctl(p->fd, ECCGETSTATS, &s0))
		die("ECCGETSTATS: %s", strerror(errno));
	for (b = 0; b < p->blocks; b++) {
		off_t base = (off_t)b * p->info.erasesize;
		uint32_t vid_off, data_off;
		const unsigned char *ec = pg, *vid;

		if (block_bad(p, b)) {
			v->bad++;
			continue;
		}
		pread_all(p, pg, p->info.writesize * 2, base);
		if (all_ff(pg, p->info.writesize)) {
			/* no EC header: erased (checked whole below) or foreign */
			if (block_erased(p, b)) {
				v->erased++;
				continue;
			}
			v->nonubi++;
			continue;
		}
		if (be32(ec) != EC_MAGIC || ec[4] != 1 || ubi_crc(ec, 60) != be32(ec + 60)) {
			v->nonubi++;	/* foreign, or an EC header cut by a power loss: UBI's business only if ours */
			continue;
		}
		if (!have_seq) {
			v->image_seq = be32(ec + 24);
			have_seq = 1;
		} else if (be32(ec + 24) != v->image_seq) {
			v->seqs++;
		}
		vid_off = be32(ec + 16);
		data_off = be32(ec + 20);
		if (vid_off < 64 || vid_off + 64 > p->info.writesize * 2 || data_off < vid_off + 64 ||
		    data_off + VTBL_REC * VTBL_RECS > p->info.erasesize) {
			v->nonubi++;
			continue;
		}
		vid = pg + vid_off;
		if (all_ff(vid, 64)) {
			/* EC header only (a free PEB); the rest of the block must be erased */
			pread_all(p, p->buf, p->info.erasesize, base);
			if (all_ff(p->buf + vid_off, p->info.erasesize - vid_off))
				v->ec_only++;
			else {
				v->ubi++;
				blank_only = 0;
			}
			continue;
		}
		v->ubi++;
		blank_only = 0;
		if (be32(vid) != VID_MAGIC || ubi_crc(vid, 60) != be32(vid + 60))
			continue;
		if (be32(vid + 8) == LAYOUT_VOL_ID) {
			char names[256];
			unsigned int nvol;

			v->layout_pebs++;
			pread_all(p, vt, VTBL_REC * VTBL_RECS, base + data_off);
			if (parse_vtbl(vt, VTBL_REC * VTBL_RECS, names, sizeof(names), &nvol)) {
				if (!layout_ok || nvol > nvol_seen) {
					xfmt(v->vols, sizeof(v->vols), "%s", names);
					nvol_seen = nvol;
				}
				layout_ok = 1;
			}
		}
	}
	if (ioctl(p->fd, ECCGETSTATS, &s1))
		die("ECCGETSTATS: %s", strerror(errno));
	v->failed = s1.failed - s0.failed;

	if (layout_ok) {
		if (nvol_seen == 0)
			v->cls = C_NOVOL;
		else if (nvol_seen == 1 && !strcmp(v->vols, volname))
			v->cls = C_OURS;
		else
			v->cls = C_FOREIGN;
	} else if (v->ubi == 0 && v->nonubi == 0 && v->ec_only == 0 && !v->failed) {
		v->cls = C_EMPTY;
	} else if (blank_only && v->ubi == 0 && v->nonubi == 0 && v->ec_only > 0 && !v->failed) {
		v->cls = C_BLANK;
	} else {
		v->cls = C_FOREIGN;
	}
	free(pg);
	free(vt);
}

static void print_verdict(struct part *p, const char *name, const struct verdict *v)
{
	printf("state: %s mtd%d %s: %u blocks: %u erased, %u UBI, %u UBI header only, %u other, %u bad",
	       cname(v->cls), p->num, name, p->blocks, v->erased, v->ubi, v->ec_only, v->nonubi, v->bad);
	if (v->layout_pebs)
		printf("; layout volume in %u PEBs, volumes [%s]", v->layout_pebs, v->vols);
	if (v->seqs)
		printf("; %u blocks of another UBI image", v->seqs);
	if (v->failed)
		printf("; %u uncorrectable ECC steps", v->failed);
	putchar('\n');
}

static int do_check(const char *name, const char *volname, struct part *p, struct verdict *v)
{
	part_open(p, name);
	classify(p, volname, v);
	print_verdict(p, name, v);
	return v->cls;
}

static int mtd_rw_open(struct part *p)
{
	char path[256];
	unsigned long fl = sys_ul("%s/class/mtd/mtd%d/flags", p->num);
	int fd;

	if (fl == (unsigned long)-1 || !(fl & MTD_WRITEABLE))
		die("mtd%d is not writeable: NAND writing is switched off (init switches it on only with an opt-in: "
		    "/sys/module/ark_nand_ro/parameters/state_write)", p->num);
	xfmt(path, sizeof(path), "%s/mtd%d", devdir, p->num);
	fd = open(path, O_RDWR);
	if (fd < 0)
		die("%s: %s", path, strerror(errno));
	return fd;
}

static int erase_block(int fd, struct part *p, unsigned int b)
{
	struct erase_info_user e = { .start = b * p->info.erasesize, .length = p->info.erasesize };

	return ioctl(fd, MEMERASE, &e);
}

static void wait_path(const char *path)
{
	int i;

	for (i = 0; i < 60 && !exists(path); i++)
		usleep(50000);
}

/* The volume of ubiN called volname: its number, or -1. Counts volumes in *nvol. */
static int find_vol(int ubi, const char *volname, int *nvol)
{
	char path[256], buf[256];
	int i, found = -1;

	*nvol = 0;
	for (i = 0; i < 128; i++) {
		xfmt(path, sizeof(path), "%s/class/ubi/ubi%d_%d/name", sysdir, ubi, i);
		if (read_file(path, buf, sizeof(buf)))
			continue;
		(*nvol)++;
		if (!strcmp(buf, volname))
			found = i;
	}
	return found;
}

static int do_up(const char *name, int ubi, const char *volname)
{
	struct part p;
	struct verdict v;
	char path[256];
	int cls, fd, nvol, vol, created = 0;
	unsigned long mtdn;

	if (strlen(volname) > 127 || !*volname)
		die("bad volume name");
	cls = do_check(name, volname, &p, &v);
	if (cls == C_FOREIGN) {
		printf("state: refused: mtd%d %s holds data that is not ours; nothing written\n", p.num, name);
		return C_FOREIGN;
	}
	xfmt(path, sizeof(path), "%s/class/ubi/ubi%d", sysdir, ubi);
	if (exists(path)) {
		mtdn = sys_ul("%s/class/ubi/ubi%d/mtd_num", ubi);
		if ((int)mtdn != p.num)
			die("ubi%d exists on mtd%lu, not mtd%d", ubi, mtdn, p.num);
	} else {
		if (cls == C_BLANK) {
			unsigned int b;

			fd = mtd_rw_open(&p);
			for (b = 0; b < p.blocks; b++) {
				if (block_bad(&p, b))
					continue;
				pread_all(&p, p.buf, 2048, (off_t)b * p.info.erasesize);
				if (all_ff(p.buf, 2048))
					continue;
				if (erase_block(fd, &p, b))
					die("erasing block %u: %s", b, strerror(errno));
			}
			close(fd);
			classify(&p, volname, &v);
			print_verdict(&p, name, &v);
			if (v.cls != C_EMPTY)
				die("not empty after erasing the header-only blocks");
		} else {
			mtd_rw_open(&p);	/* only the check: writeable at all */
		}
		{
			struct p2000_ubi_attach_req r;
			const char *vid = getenv("P2000_STATEFS_VID");
			int cfd;

			memset(&r, 0, sizeof(r));
			r.ubi_num = ubi;
			r.mtd_num = p.num;
			r.vid_hdr_offset = vid ? atoi(vid) : 0;
			r.max_beb_per1024 = MAX_BEB_PER1024;
			r.disable_fm = 1;
			xfmt(path, sizeof(path), "%s/ubi_ctrl", devdir);
			cfd = open(path, O_RDONLY);
			if (cfd < 0)
				die("%s: %s", path, strerror(errno));
			if (ioctl(cfd, UBI_IOCATT_, &r) < 0)
				die("UBI attach of mtd%d failed: %s (dmesg says why)", p.num, strerror(errno));
			close(cfd);
		}
	}
	xfmt(path, sizeof(path), "%s/ubi%d", devdir, ubi);
	wait_path(path);
	vol = find_vol(ubi, volname, &nvol);
	if (vol < 0 && getenv("P2000_STATEFS_NOMKVOL")) {
		printf("state: ubi%d attached, volume not created (test hook P2000_STATEFS_NOMKVOL)\n", ubi);
		return 0;
	}
	if (vol < 0) {
		struct p2000_ubi_mkvol_req m;
		unsigned long avail = sys_ul("%s/class/ubi/ubi%d/avail_eraseblocks", ubi);
		unsigned long lebsz = sys_ul("%s/class/ubi/ubi%d/eraseblock_size", ubi);

		if (nvol)
			die("ubi%d has %d volumes but none called %s", ubi, nvol, volname);
		if (avail == (unsigned long)-1 || lebsz == (unsigned long)-1 || avail < 17)
			die("ubi%d: %lu LEBs available, UBIFS needs at least 17", ubi, avail);
		memset(&m, 0, sizeof(m));
		m.vol_id = UBI_VOL_NUM_AUTO_;
		m.alignment = 1;
		m.bytes = (int64_t)avail * lebsz;
		m.vol_type = UBI_DYNAMIC_VOLUME_;
		m.name_len = strlen(volname);
		memcpy(m.name, volname, m.name_len);
		fd = open(path, O_RDONLY);
		if (fd < 0)
			die("%s: %s", path, strerror(errno));
		if (ioctl(fd, UBI_IOCMKVOL_, &m) < 0)
			die("creating volume %s on ubi%d: %s", volname, ubi, strerror(errno));
		close(fd);
		vol = find_vol(ubi, volname, &nvol);
		if (vol < 0)
			die("volume %s not visible after creation", volname);
		created = 1;
	}
	xfmt(path, sizeof(path), "%s/class/ubi/ubi%d_%d/reserved_ebs", sysdir, ubi, vol);
	printf("state: up ubi%d:%s (%s), volume %d, %lu LEBs of %lu bytes, %lu bad PEBs, %lu reserved for bad\n",
	       ubi, volname, created ? "new" : "kept", vol,
	       sys_path_ul(path), sys_ul("%s/class/ubi/ubi%d/eraseblock_size", ubi),
	       sys_ul("%s/class/ubi/ubi%d/bad_peb_count", ubi), sys_ul("%s/class/ubi/ubi%d/reserved_for_bad", ubi));
	return 0;
}

static int do_detach(int ubi)
{
	char path[256];
	int32_t n = ubi;
	int fd;

	xfmt(path, sizeof(path), "%s/ubi_ctrl", devdir);
	fd = open(path, O_RDONLY);
	if (fd < 0 || ioctl(fd, UBI_IOCDET_, &n) < 0)
		die("detach ubi%d: %s", ubi, strerror(errno));
	close(fd);
	printf("state: ubi%d detached\n", ubi);
	return 0;
}

static int do_wipe(const char *name)
{
	struct part p;
	struct verdict v;
	char path[256];
	unsigned int b, n = 0;
	int cls, fd, i;

	cls = do_check(name, "p2000-state", &p, &v);
	if (cls == C_EMPTY) {
		printf("state: nothing to wipe\n");
		return 0;
	}
	if (cls != C_OURS && cls != C_NOVOL && cls != C_BLANK) {
		printf("state: wipe refused: mtd%d %s is not ours\n", p.num, name);
		return C_FOREIGN;
	}
	for (i = 0; i < 32; i++) {
		xfmt(path, sizeof(path), "%s/class/ubi/ubi%d/mtd_num", sysdir, i);
		if (sys_path_ul(path) == (unsigned long)p.num)
			die("mtd%d is attached as ubi%d: detach it first", p.num, i);
	}
	fd = mtd_rw_open(&p);
	for (b = 0; b < p.blocks; b++) {
		if (block_bad(&p, b))
			continue;
		if (erase_block(fd, &p, b))
			die("erasing block %u: %s", b, strerror(errno));
		n++;
	}
	close(fd);
	classify(&p, "p2000-state", &v);
	print_verdict(&p, name, &v);
	printf("state: wiped %u blocks\n", n);
	return v.cls == C_EMPTY ? 0 : C_ERROR;
}

static void pattern(unsigned char *buf, size_t n, unsigned int page)
{
	uint32_t x = 0x9e3779b9u * (page + 1);
	size_t i;

	for (i = 0; i < n; i++) {
		x ^= x << 13;
		x ^= x >> 17;
		x ^= x << 5;
		buf[i] = x;
	}
}

static int do_blocktest(const char *name, unsigned int b)
{
	struct part p;
	struct verdict v;
	struct mtd_ecc_stats s0, s1;
	unsigned char *want, oob[64];
	struct mtd_oob_buf ob;
	unsigned int i, diff = 0;
	int fd;

	if (do_check(name, "p2000-state", &p, &v) != C_EMPTY) {
		printf("state: blocktest refused: the partition is not empty\n");
		return C_FOREIGN;
	}
	if (b >= p.blocks || block_bad(&p, b))
		die("block %u is not a good block of mtd%d", b, p.num);
	want = malloc(p.info.erasesize);
	if (!want)
		die("out of memory");
	for (i = 0; i < p.pages_per_block; i++)
		pattern(want + i * p.info.writesize, p.info.writesize, i);
	fd = mtd_rw_open(&p);
	if (ioctl(p.fd, ECCGETSTATS, &s0))
		die("ECCGETSTATS: %s", strerror(errno));
	if (erase_block(fd, &p, b))
		die("erase block %u: %s", b, strerror(errno));
	if (pwrite_all(fd, want, p.info.erasesize, (off_t)b * p.info.erasesize))
		die("program block %u: %s", b, strerror(errno));
	pread_all(&p, p.buf, p.info.erasesize, (off_t)b * p.info.erasesize);
	for (i = 0; i < p.info.erasesize; i++)
		diff += p.buf[i] != want[i];
	if (ioctl(p.fd, ECCGETSTATS, &s1))
		die("ECCGETSTATS: %s", strerror(errno));
	memset(&ob, 0, sizeof(ob));
	ob.start = b * p.info.erasesize;
	ob.length = sizeof(oob);
	ob.ptr = oob;
	if (ioctl(p.fd, MEMREADOOB, &ob))
		die("MEMREADOOB: %s", strerror(errno));
	printf("state: blocktest block %u: 64 pages programmed, read back %s (%u bytes differ); ECC corrected +%u failed +%u\n",
	       b, diff ? "DIFFERENT" : "equal", diff, s1.corrected - s0.corrected, s1.failed - s0.failed);
	printf("state: blocktest OOB of page 0:");
	for (i = 0; i < sizeof(oob); i++) {
		if (!(i % 16))
			putchar(' ');
		putchar("0123456789abcdef"[oob[i] >> 4]);
		putchar("0123456789abcdef"[oob[i] & 15]);
	}
	putchar('\n');
	if (erase_block(fd, &p, b))
		die("erase block %u again: %s", b, strerror(errno));
	close(fd);
	classify(&p, "p2000-state", &v);
	print_verdict(&p, name, &v);
	return diff || s1.failed != s0.failed || v.cls != C_EMPTY ? C_ERROR : 0;
}

int main(int argc, char **argv)
{
	struct part p;
	struct verdict v;

#ifndef P2000_NOLIBC
	setvbuf(stdout, NULL, _IOLBF, 0);
#endif
	crc_init();
	if (getenv("P2000_STATEFS_SYS"))
		sysdir = getenv("P2000_STATEFS_SYS");
	if (getenv("P2000_STATEFS_DEV"))
		devdir = getenv("P2000_STATEFS_DEV");
	if (argc >= 3 && argc <= 4 && !strcmp(argv[1], "check"))
		return do_check(argv[2], argc == 4 ? argv[3] : "p2000-state", &p, &v);
	if (argc == 5 && !strcmp(argv[1], "up"))
		return do_up(argv[2], atoi(argv[3]), argv[4]);
	if (argc == 3 && !strcmp(argv[1], "detach"))
		return do_detach(atoi(argv[2]));
	if (argc == 3 && !strcmp(argv[1], "wipe"))
		return do_wipe(argv[2]);
	if (argc == 4 && !strcmp(argv[1], "blocktest"))
		return do_blocktest(argv[2], strtoul(argv[3], NULL, 0));
	fprintf(stderr, "usage: p2000-statefs check NAME [VOLNAME] | up NAME UBINUM VOLNAME | detach UBINUM | wipe NAME | blocktest NAME BLOCK\n");
	return 2;
}
