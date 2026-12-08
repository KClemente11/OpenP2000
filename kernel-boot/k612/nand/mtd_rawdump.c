// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Yoni Gozman
/*
 * mtd_rawdump: read-only dump of NAND pages with OOB from the stock Linux
 * 3.4 system of the P2000, for the host-side decoder decode_rawdump.py.
 *
 *   mtd_rawdump /dev/mtdNro [first_page [page_count]] > dump     (on the unit)
 *   ssh unit '/tmp/mtd_rawdump /dev/mtd5ro' > mtd5.rawdump       (streamed)
 *
 * For every page it writes three things: the page as the kernel returns it
 * with ECC (read), the page without ECC (read on a second descriptor in raw
 * mode) and the 64 OOB bytes (MEMREADOOB).
 *
 * System calls on the device, all of them:
 *   open(O_RDONLY)            twice; O_RDWR/O_WRONLY appear nowhere here
 *   fstat, fcntl(F_GETFL)     to prove what was opened
 *   pread                     page data
 *   ioctl MEMGETINFO          _IOR: geometry
 *   ioctl ECCGETLAYOUT        _IOR: the kernel's ECC/OOB layout
 *   ioctl ECCGETSTATS         _IOR: the kernel's ECC counters
 *   ioctl MEMGETBADBLOCK      _IOW of an offset: asks the in-memory bad-block
 *                             table, writes nothing
 *   ioctl MTDFILEMODE         _IO: sets MTD_FILE_MODE_RAW on that one open
 *                             file (kernel memory only: mfi->mode)
 *   ioctl MEMREADOOB          _IOWR: reads OOB bytes
 * None of these programs or erases flash. The ioctls that do (MEMERASE,
 * MEMWRITEOOB, MEMWRITE, MEMSETBADBLOCK, MEMLOCK, MEMUNLOCK, OTPLOCK) are not
 * in this file.
 *
 * It refuses anything but a read-only MTD character node: major 90 and an odd
 * minor (/dev/mtdNro), which the 3.4 kernel itself refuses to open for
 * writing (drivers/mtd/mtdchar.c:93).
 *
 * Build (static, ARM EABI, as kernel-boot/build.sh builds fbinfo):
 *   arm-linux-gnueabi-gcc -static -Os -march=armv7-a -Wall -Wextra -Werror \
 *       -o mtd_rawdump mtd_rawdump.c
 */
#define _GNU_SOURCE
#define _FILE_OFFSET_BITS 64
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

/* include/mtd/mtd-abi.h of Linux 3.4, restated so no kernel headers are needed. */
struct mtd_info_user {
	uint8_t type;
	uint32_t flags;
	uint32_t size;
	uint32_t erasesize;
	uint32_t writesize;
	uint32_t oobsize;
	uint64_t padding;
};

struct mtd_oob_buf {
	uint32_t start;
	uint32_t length;
	unsigned char *ptr;
};

struct nand_oobfree {
	uint32_t offset;
	uint32_t length;
};

struct nand_ecclayout_user {
	uint32_t eccbytes;
	uint32_t eccpos[64];
	uint32_t oobavail;
	struct nand_oobfree oobfree[8];
};

struct mtd_ecc_stats {
	uint32_t corrected;
	uint32_t failed;
	uint32_t badblocks;
	uint32_t bbtblocks;
};

#define MEMGETINFO	_IOR('M', 1, struct mtd_info_user)
#define MEMREADOOB	_IOWR('M', 4, struct mtd_oob_buf)
#define MEMGETBADBLOCK	_IOW('M', 11, long long)
#define ECCGETLAYOUT	_IOR('M', 17, struct nand_ecclayout_user)
#define ECCGETSTATS	_IOR('M', 18, struct mtd_ecc_stats)
#define MTDFILEMODE	_IO('M', 19)
#define MTD_FILE_MODE_RAW 3
#define MTD_CHAR_MAJOR	90
#define MTD_NANDFLASH	4

#define MAX_PAGE	8192
#define MAX_OOB		1024

/* Record flags. */
#define F_BLOCK_BAD	0x01	/* MEMGETBADBLOCK said bad */
#define F_ECC_READ_ERR	0x02	/* read with ECC failed or was short */
#define F_RAW_READ_ERR	0x04	/* raw read failed or was short */
#define F_OOB_READ_ERR	0x08	/* MEMREADOOB failed or was short */
#define F_BADQ_ERR	0x10	/* MEMGETBADBLOCK itself failed */

static void put32(unsigned char *p, uint32_t v)
{
	p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24;
}

static int write_all(const void *buf, size_t len)
{
	const unsigned char *p = buf;

	while (len) {
		ssize_t n = write(STDOUT_FILENO, p, len);

		if (n < 0) {
			if (errno == EINTR)
				continue;
			return -1;
		}
		p += n;
		len -= n;
	}
	return 0;
}

static int open_ro(const char *path)
{
	struct stat st;
	int fd, fl;

	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0) {
		fprintf(stderr, "mtd_rawdump: open %s read-only: %s\n", path, strerror(errno));
		return -1;
	}
	if (fstat(fd, &st) || !S_ISCHR(st.st_mode) || major(st.st_rdev) != MTD_CHAR_MAJOR) {
		fprintf(stderr, "mtd_rawdump: %s is not an MTD character device\n", path);
		goto bad;
	}
	if (!(minor(st.st_rdev) & 1)) {
		fprintf(stderr, "mtd_rawdump: %s is a read-write node; use /dev/mtd%uro\n",
			path, minor(st.st_rdev) / 2);
		goto bad;
	}
	fl = fcntl(fd, F_GETFL);
	if (fl < 0 || (fl & O_ACCMODE) != O_RDONLY) {
		fprintf(stderr, "mtd_rawdump: %s is not open read-only\n", path);
		goto bad;
	}
	return fd;
bad:
	close(fd);
	return -1;
}

int main(int argc, char **argv)
{
	static unsigned char rec[16 + 2 * MAX_PAGE + MAX_OOB];
	static unsigned char hdr[512];
	struct nand_ecclayout_user lay;
	struct mtd_ecc_stats es0, es1;
	struct mtd_info_user mi;
	unsigned long first = 0, count, pages, i, errors = 0;
	uint32_t reclen, bad = 0;
	int fd, fdraw, have_lay, have_es;
	long long blk_checked = -1;

	if (argc < 2 || argc > 4) {
		fprintf(stderr, "usage: mtd_rawdump /dev/mtdNro [first_page [page_count]] > dump\n");
		return 2;
	}
	if (isatty(STDOUT_FILENO)) {
		fprintf(stderr, "mtd_rawdump: refusing to write a binary dump to a terminal\n");
		return 2;
	}

	fd = open_ro(argv[1]);
	fdraw = fd < 0 ? -1 : open_ro(argv[1]);
	if (fd < 0 || fdraw < 0)
		return 1;

	memset(&mi, 0, sizeof(mi));
	if (ioctl(fd, MEMGETINFO, &mi)) {
		perror("mtd_rawdump: MEMGETINFO");
		return 1;
	}
	if (mi.type != MTD_NANDFLASH || !mi.writesize || mi.writesize > MAX_PAGE ||
	    !mi.oobsize || mi.oobsize > MAX_OOB || mi.size % mi.writesize) {
		fprintf(stderr, "mtd_rawdump: unexpected geometry: type %u page %u oob %u size %u\n",
			mi.type, mi.writesize, mi.oobsize, mi.size);
		return 1;
	}
	pages = mi.size / mi.writesize;
	if (argc > 2)
		first = strtoul(argv[2], NULL, 0);
	count = pages > first ? pages - first : 0;
	if (argc > 3 && strtoul(argv[3], NULL, 0) < count)
		count = strtoul(argv[3], NULL, 0);
	if (!count) {
		fprintf(stderr, "mtd_rawdump: nothing to dump (device has %lu pages)\n", pages);
		return 1;
	}

	memset(&lay, 0, sizeof(lay));
	have_lay = !ioctl(fd, ECCGETLAYOUT, &lay);
	memset(&es0, 0, sizeof(es0));
	have_es = !ioctl(fd, ECCGETSTATS, &es0);

	if (ioctl(fdraw, MTDFILEMODE, MTD_FILE_MODE_RAW)) {
		perror("mtd_rawdump: MTDFILEMODE raw");
		return 1;
	}

	reclen = 16 + 2 * mi.writesize + mi.oobsize;
	memcpy(hdr, "ARKRAW1", 8);
	put32(hdr + 8, sizeof(hdr));
	put32(hdr + 12, 1);			/* format version */
	put32(hdr + 16, mi.writesize);
	put32(hdr + 20, mi.oobsize);
	put32(hdr + 24, mi.erasesize);
	put32(hdr + 28, mi.size);
	put32(hdr + 32, mi.type);
	put32(hdr + 36, mi.flags);
	put32(hdr + 40, first);
	put32(hdr + 44, count);
	put32(hdr + 48, reclen);
	put32(hdr + 52, have_es);
	put32(hdr + 56, es0.corrected);
	put32(hdr + 60, es0.failed);
	put32(hdr + 64, es0.badblocks);
	put32(hdr + 68, es0.bbtblocks);
	put32(hdr + 72, have_lay);
	put32(hdr + 76, lay.eccbytes);
	put32(hdr + 80, lay.oobavail);
	for (i = 0; i < 8; i++) {
		put32(hdr + 84 + 8 * i, lay.oobfree[i].offset);
		put32(hdr + 88 + 8 * i, lay.oobfree[i].length);
	}
	for (i = 0; i < 64; i++)
		hdr[148 + i] = lay.eccpos[i] > 255 ? 255 : lay.eccpos[i];
	strncpy((char *)hdr + 212, argv[1], 63);
	if (write_all(hdr, sizeof(hdr)))
		goto werr;

	for (i = 0; i < count; i++) {
		unsigned long page = first + i;
		off_t off = (off_t)page * mi.writesize;
		long long blk = off - off % mi.erasesize;
		struct mtd_oob_buf ob;
		uint32_t flags = 0;
		ssize_t n;

		if (blk != blk_checked) {
			int r = ioctl(fd, MEMGETBADBLOCK, &blk);

			blk_checked = blk;
			bad = r > 0 ? F_BLOCK_BAD : r < 0 ? F_BADQ_ERR : 0;
		}
		flags |= bad;

		memset(rec, 0, reclen);
		n = pread(fd, rec + 16, mi.writesize, off);
		if (n != (ssize_t)mi.writesize)
			flags |= F_ECC_READ_ERR;
		n = pread(fdraw, rec + 16 + mi.writesize, mi.writesize, off);
		if (n != (ssize_t)mi.writesize)
			flags |= F_RAW_READ_ERR;
		ob.start = off;
		ob.length = mi.oobsize;
		ob.ptr = rec + 16 + 2 * mi.writesize;
		if (ioctl(fd, MEMREADOOB, &ob) || ob.length != mi.oobsize)
			flags |= F_OOB_READ_ERR;
		if (flags & ~(uint32_t)F_BLOCK_BAD)
			errors++;

		memcpy(rec, "PAGE", 4);
		put32(rec + 4, page);
		put32(rec + 8, flags);
		put32(rec + 12, 0);
		if (write_all(rec, reclen))
			goto werr;
	}

	memset(&es1, 0, sizeof(es1));
	if (have_es && ioctl(fd, ECCGETSTATS, &es1))
		have_es = 0;
	memset(rec, 0, 64);
	memcpy(rec, "ARKEND\0", 8);
	put32(rec + 8, count);
	put32(rec + 12, errors);
	put32(rec + 16, have_es);
	put32(rec + 20, es1.corrected);
	put32(rec + 24, es1.failed);
	put32(rec + 28, es1.badblocks);
	put32(rec + 32, es1.bbtblocks);
	if (write_all(rec, 64))
		goto werr;

	fprintf(stderr,
		"mtd_rawdump: %s pages %lu..%lu of %lu, page %u oob %u, %lu pages with a read error; kernel ECC stats corrected %u->%u failed %u->%u\n",
		argv[1], first, first + count - 1, pages, mi.writesize, mi.oobsize, errors,
		es0.corrected, es1.corrected, es0.failed, es1.failed);
	return errors ? 3 : 0;

werr:
	fprintf(stderr, "mtd_rawdump: write to stdout: %s\n", strerror(errno));
	return 1;
}
