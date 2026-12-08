// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Yoni Gozman
/*
 * nv12crc - per-frame zlib CRC-32 of raw NV12 read from stdin.
 *
 * Output (stdout), one line per complete frame:   crc N XXXXXXXX
 * N counts from 0; XXXXXXXX is the lowercase hex CRC-32 (zlib polynomial)
 * of width*height luma bytes followed by width*(height/2) interleaved CbCr
 * bytes, with no padding. Summary goes to stderr.
 *
 * usage: nv12crc [W H] [--stride S] [--sliceheight H2] [--trailer N]
 *   W H            visible size, default 1280 480
 *   --stride S     bytes per input row, default W
 *   --sliceheight  rows in the luma plane of the input buffer, default H
 *   --trailer N    bytes after each picture to skip, default 0. The mainline
 *                  hantro driver's H.264 capture buffers carry the decoder's
 *                  motion-vector storage after the NV12 data (64 bytes per
 *                  macroblock + 32: 153632 bytes at 1280x480).
 * Input frame size is S*H2*3/2; the chroma plane starts at S*H2. Rows are
 * cropped to W x H before hashing, so padded decoder buffers hash like the
 * tightly packed reference.
 *
 * Build: cc -O2 -Wall -Wextra -Werror nv12crc.c -o nv12crc   (add -static)
 */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static uint32_t table[256];

static void init_table(void)
{
	for (uint32_t i = 0; i < 256; i++) {
		uint32_t c = i;
		for (int k = 0; k < 8; k++)
			c = (c & 1) ? 0xedb88320u ^ (c >> 1) : c >> 1;
		table[i] = c;
	}
}

static uint32_t crc_update(uint32_t crc, const unsigned char *p, size_t n)
{
	crc = ~crc;
	while (n--)
		crc = table[(crc ^ *p++) & 0xff] ^ (crc >> 8);
	return ~crc;
}

/* Read exactly n bytes unless EOF; returns bytes read, -1 on error. */
static ssize_t read_full(int fd, unsigned char *buf, size_t n)
{
	size_t got = 0;

	while (got < n) {
		ssize_t r = read(fd, buf + got, n - got);
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return -1;
		}
		if (r == 0)
			break;
		got += (size_t)r;
	}
	return (ssize_t)got;
}

static int parse_uint(const char *s, unsigned long *out)
{
	char *end;
	unsigned long v;

	errno = 0;
	v = strtoul(s, &end, 10);
	if (errno || end == s || *end || v == 0 || v > 16384)
		return -1;
	*out = v;
	return 0;
}

int main(int argc, char **argv)
{
	unsigned long w = 1280, h = 480, stride = 0, slice = 0, trailer = 0;
	unsigned long *pos[2] = { &w, &h };
	int npos = 0;

	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--stride") && i + 1 < argc) {
			if (parse_uint(argv[++i], &stride))
				goto usage;
		} else if (!strcmp(argv[i], "--sliceheight") && i + 1 < argc) {
			if (parse_uint(argv[++i], &slice))
				goto usage;
		} else if (!strcmp(argv[i], "--trailer") && i + 1 < argc) {
			char *end;

			/* A byte count, not a dimension: parse_uint's 16384 limit does not apply. */
			errno = 0;
			trailer = strtoul(argv[++i], &end, 10);
			if (errno || end == argv[i] || *end || trailer > (64UL << 20))
				goto usage;
		} else if (npos < 2 && argv[i][0] != '-') {
			if (parse_uint(argv[i], pos[npos++]))
				goto usage;
		} else {
			goto usage;
		}
	}
	if (npos == 1)
		goto usage;
	if (!stride)
		stride = w;
	if (!slice)
		slice = h;
	if (stride < w || slice < h || (h & 1)) {
		fprintf(stderr, "nv12crc: need stride >= width, sliceheight >= height, even height\n");
		return 2;
	}

	size_t fsize = (size_t)stride * slice * 3 / 2 + trailer;
	unsigned char *buf = malloc(fsize);
	if (!buf) {
		fprintf(stderr, "nv12crc: out of memory\n");
		return 2;
	}
	init_table();

	unsigned long frames = 0;
	unsigned long long bytes = 0;
	size_t partial = 0;

	for (;;) {
		ssize_t n = read_full(0, buf, fsize);
		if (n < 0) {
			perror("nv12crc: read");
			return 1;
		}
		bytes += (unsigned long long)n;
		if ((size_t)n < fsize) {
			partial = (size_t)n;
			break;
		}
		uint32_t crc = 0;
		for (unsigned long y = 0; y < h; y++)
			crc = crc_update(crc, buf + y * stride, w);
		for (unsigned long y = 0; y < h / 2; y++)
			crc = crc_update(crc, buf + stride * slice + y * stride, w);
		printf("crc %lu %08x\n", frames, (unsigned)crc);
		frames++;
	}
	fflush(stdout);
	fprintf(stderr, "nv12crc: %lu frames, %llu bytes, frame size %zu, trailing partial %zu bytes%s\n",
		frames, bytes, fsize, partial, partial ? " (WARNING: size mismatch?)" : "");
	free(buf);
	return 0;

usage:
	fprintf(stderr, "usage: nv12crc [W H] [--stride S] [--sliceheight H2] [--trailer N] < raw.nv12\n");
	return 2;
}
