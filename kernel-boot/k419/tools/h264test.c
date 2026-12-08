/*
 * p2000-h264test: decode an H.264 Annex-B elementary stream with the stock
 * Hantro decoder library (libmfc.so, H264Dec API 1.1) on the hx170 hardware
 * decoder under the 4.19 diagnostic image, and show every decoded picture on
 * an ARK1668 video layer by passing its physical address to ARKFB_SET_FB_ADDR
 * (no copy).
 *
 *   p2000-h264test STREAM.h264 [fps] [/dev/fbN|crc|none] [libmfc.so]
 *       defaults: 30, /dev/fb4 (video layer 2), /tmp/h264/usr/lib/libmfc.so
 *
 * Without a video layer (the Linux 6.12 spike has no ARK LCD driver yet),
 * "crc" decodes as fast as it can and prints a CRC-32 of every picture's NV12
 * data (read through /dev/mem) as "crc N XXXXXXXX", to compare with a software
 * decode of the same clip; "none" only decodes, for timing.
 *
 * Built against the unit's own glibc 2.27 and run through its loader, e.g.
 *   /tmp/h264/lib/ld-linux-armhf.so.3 --library-path /tmp/h264/lib:/tmp/h264/usr/lib \
 *       /tmp/h264/p2000-h264test /tmp/h264/clip.h264
 * libmfc.so expects /tmp/dev/hx170 and /tmp/dev/memalloc.
 *
 * The H264DecPicture layout is not taken on trust: the first picture's raw
 * words are printed, width/height are checked against H264DecGetInfo, and
 * the physical address is accepted only if it lies in the CMA pool.
 *
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman
 */
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/time.h>
#include <unistd.h>

typedef void *H264DecInst;
typedef struct { const uint8_t *pStream; uint32_t streamBusAddress, dataLen, picId; } H264DecInput;
typedef struct { const uint8_t *pStrmCurrPos; uint32_t strmCurrBusAddress, dataLeft; uint32_t pad[32]; } H264DecOutput;
typedef struct { uint32_t w[64]; } H264DecPicture;	/* layout checked at run time */
typedef struct { uint32_t w[64]; } H264DecInfo;		/* picWidth, picHeight first */

enum { DEC_OK = 0, DEC_STRM_PROCESSED = 1, DEC_PIC_RDY = 2, DEC_PIC_DECODED = 3,
       DEC_HDRS_RDY = 4, DEC_ADVANCED_TOOLS = 5 };

typedef struct { unsigned busAddress; unsigned size; } MemallocParams;
#define MEMALLOC_IOCXGETBUFFER  _IOWR('k', 1, MemallocParams *)

struct ark_fb_init_display {
	unsigned int x, y, right_margin, bottom_margin, screen_width, screen_height;
	unsigned int format, _reserved0, _reserved1, param4, param5;
	unsigned int win_width, win_height, hal_field_1b0, hal_field_1a0;
};
struct ark_fb_set_video_addr { unsigned int y_addr, cb_addr, cr_addr, param5; };
#define ARKFB_SHOW_WINDOW_REAL    _IO('O', 43)
#define ARKFB_HIDE_WINDOW_REAL    _IO('O', 44)
#define ARKFB_SET_FB_ADDR         _IOW('O', 42, struct ark_fb_set_video_addr)
#define ARKFB_INIT_VIDEO_DISPLAY  _IOW('O', 55, struct ark_fb_init_display)
#define ARKFB_GET_LAYER_ID        _IOR('O', 57, int)

#define CMA_START 0x04000000u	/* 4.19 diagnostic image: cma 64 MiB at 0x04000000 */
#define CMA_END   0x08000000u

static volatile sig_atomic_t stop;
static void on_signal(int s) { (void)s; stop = 1; }

static uint32_t crc_table[256];

static uint32_t crc32_buf(uint32_t crc, const volatile uint8_t *p, size_t n)
{
	unsigned i, k;

	if (!crc_table[1])
		for (i = 0; i < 256; i++) {
			uint32_t c = i;

			for (k = 0; k < 8; k++)
				c = c & 1 ? 0xedb88320u ^ (c >> 1) : c >> 1;
			crc_table[i] = c;
		}
	crc = ~crc;
	while (n--)
		crc = crc_table[(crc ^ *p++) & 0xff] ^ (crc >> 8);
	return ~crc;
}

/* CRC-32 of one NV12 picture at a physical address, read through /dev/mem. */
static int picture_crc(int memfd, uint32_t bus, unsigned w, unsigned h, uint32_t *crc)
{
	size_t len = (size_t)w * h * 3 / 2, delta = bus & 4095u;
	size_t maplen = (len + delta + 4095) & ~(size_t)4095;
	uint8_t *m = mmap(NULL, maplen, PROT_READ, MAP_SHARED, memfd, bus - delta);

	if (m == MAP_FAILED)
		return -1;
	*crc = crc32_buf(0, m + delta, len);
	munmap(m, maplen);
	return 0;
}

static double now(void)
{
	struct timeval tv;

	gettimeofday(&tv, NULL);
	return tv.tv_sec + tv.tv_usec / 1e6;
}

int main(int argc, char **argv)
{
	const char *path = argc > 1 ? argv[1] : NULL;
	int fps = argc > 2 ? atoi(argv[2]) : 30;
	const char *fbdev = argc > 3 ? argv[3] : "/dev/fb4";
	const char *libpath = argc > 4 ? argv[4] : "/tmp/h264/usr/lib/libmfc.so";
	int (*Init)(H264DecInst *, uint32_t, uint32_t, uint32_t);
	int (*Decode)(H264DecInst, H264DecInput *, H264DecOutput *);
	int (*Next)(H264DecInst, H264DecPicture *, uint32_t);
	int (*GetInfo)(H264DecInst, H264DecInfo *);
	void (*Release)(H264DecInst);
	H264DecInst dec = NULL;
	H264DecInput in;
	H264DecOutput out;
	H264DecPicture pic;
	H264DecInfo info;
	MemallocParams strm;
	struct ark_fb_init_display init;
	struct ark_fb_set_video_addr va;
	off_t ssize;
	uint8_t *sv;
	void *lib;
	int sfd, mfd, fb = -1, ret, layer = -1, shown = 0, i, busw = -1, memfd = -1;
	int mode_crc = !strcmp(fbdev, "crc"), mode_none = !strcmp(fbdev, "none");
	int nodisplay = mode_crc || mode_none;
	uint32_t crc;
	unsigned width = 0, height = 0, pics = 0, errs = 0;
	double t0, next_t;

	if (!path || fps <= 0) {
		fprintf(stderr, "usage: p2000-h264test STREAM.h264 [fps] [/dev/fbN|crc|none] [libmfc.so]\n");
		return 2;
	}
	signal(SIGINT, on_signal);
	signal(SIGTERM, on_signal);

	lib = dlopen(libpath, RTLD_NOW);
	if (!lib) { fprintf(stderr, "dlopen %s: %s\n", libpath, dlerror()); return 1; }
	Init = dlsym(lib, "H264DecInit");
	Decode = dlsym(lib, "H264DecDecode");
	Next = dlsym(lib, "H264DecNextPicture");
	GetInfo = dlsym(lib, "H264DecGetInfo");
	Release = dlsym(lib, "H264DecRelease");
	if (!Init || !Decode || !Next || !GetInfo || !Release) { fprintf(stderr, "dlsym: %s\n", dlerror()); return 1; }

	/* The stream goes into a physically contiguous buffer: the decoder reads it by DMA. */
	sfd = open(path, O_RDONLY);
	/* lseek, not fstat: glibc 2.27 provides fstat only through libc_nonshared.a. */
	if (sfd < 0 || (ssize = lseek(sfd, 0, SEEK_END)) <= 0 || lseek(sfd, 0, SEEK_SET)) { perror(path); return 1; }
	mfd = open("/tmp/dev/memalloc", O_RDWR | O_SYNC);
	if (mfd < 0) { perror("/tmp/dev/memalloc"); return 1; }
	strm.busAddress = 0;
	strm.size = (ssize + 4095) & ~4095u;
	if (ioctl(mfd, MEMALLOC_IOCXGETBUFFER, &strm) || !strm.busAddress) { perror("memalloc stream"); return 1; }
	sv = mmap(NULL, strm.size, PROT_READ | PROT_WRITE, MAP_SHARED, mfd, strm.busAddress);
	if (sv == MAP_FAILED) { perror("mmap stream"); return 1; }
	if (read(sfd, sv, ssize) != ssize) { perror("read stream"); return 1; }
	close(sfd);
	printf("stream %s: %ld bytes at bus 0x%08x\n", path, (long)ssize, strm.busAddress);

	ret = Init(&dec, 0, 0, 0);
	printf("H264DecInit -> %d, instance %p\n", ret, dec);
	if (ret != DEC_OK) return 1;

	memset(&in, 0, sizeof in);
	in.pStream = sv;
	in.streamBusAddress = strm.busAddress;
	in.dataLen = ssize;
	t0 = now();
	next_t = t0;

	while (in.dataLen > 0 && !stop) {
		memset(&out, 0, sizeof out);
		ret = Decode(dec, &in, &out);
		if (ret == DEC_HDRS_RDY || ret == DEC_ADVANCED_TOOLS) {
			memset(&info, 0, sizeof info);
			if (GetInfo(dec, &info) == DEC_OK) {
				width = info.w[0];
				height = info.w[1];
				printf("headers: %ux%u (GetInfo words: %08x %08x %08x %08x %08x %08x %08x %08x)\n",
				       width, height, info.w[0], info.w[1], info.w[2], info.w[3],
				       info.w[4], info.w[5], info.w[6], info.w[7]);
			}
		} else if (ret < 0) {
			errs++;
			if (errs <= 10)
				printf("H264DecDecode -> %d at offset %u\n", ret,
				       (unsigned)(ssize - in.dataLen));
			if (errs > 200) { printf("too many decode errors; stopping\n"); break; }
		}
		if (ret == DEC_PIC_DECODED || ret == DEC_PIC_RDY || ret == DEC_STRM_PROCESSED) {
			memset(&pic, 0, sizeof pic);
			while (!stop && Next(dec, &pic, 0) == DEC_PIC_RDY) {
				if (busw < 0) {
					printf("first picture words:");
					for (i = 0; i < 16; i++)
						printf(" %08x", pic.w[i]);
					printf("\n");
					for (i = 0; i < 16; i++)
						if (pic.w[i] >= CMA_START && pic.w[i] < CMA_END && !(pic.w[i] & 0xff)) {
							busw = i;
							break;
						}
					if (busw < 0 || !width || !height || pic.w[0] != width || pic.w[1] != height) {
						fprintf(stderr, "picture layout not as expected (bus word %d, %ux%u vs %ux%u); stopping\n",
							busw, pic.w[0], pic.w[1], width, height);
						stop = 1;
						break;
					}
					printf("using word %d as the picture's bus address (0x%08x)\n", busw, pic.w[busw]);
					if (nodisplay) {
						if (mode_crc && (memfd = open("/dev/mem", O_RDONLY | O_SYNC)) < 0) {
							perror("/dev/mem");
							stop = 1;
							break;
						}
						t0 = now();	/* time decoding only, from the first picture */
						printf("decode-only mode (%s)\n", fbdev);
						goto picture;
					}
					fb = open(fbdev, O_RDWR);
					if (fb < 0 || ioctl(fb, ARKFB_GET_LAYER_ID, &layer) || layer < 3) {
						fprintf(stderr, "%s is not a video layer\n", fbdev);
						stop = 1;
						break;
					}
					memset(&init, 0, sizeof init);
					init.screen_width = width;
					init.screen_height = height;
					init.format = 0x11;	/* Y_UV420 semi-planar (NV12) */
					init.win_width = width;
					init.win_height = height;
					if (ioctl(fb, ARKFB_INIT_VIDEO_DISPLAY, &init)) { perror("ARKFB_INIT_VIDEO_DISPLAY"); stop = 1; break; }
				}
picture:
				if (nodisplay) {
					if (mode_crc) {
						if (picture_crc(memfd, pic.w[busw], width, height, &crc)) {
							perror("mmap picture");
							stop = 1;
							break;
						}
						printf("crc %u %08x\n", pics, crc);
					}
					pics++;
					continue;
				}
				memset(&va, 0, sizeof va);
				va.y_addr = pic.w[busw];
				va.cb_addr = pic.w[busw] + width * height;
				ioctl(fb, ARKFB_SET_FB_ADDR, &va);
				if (!shown) {
					usleep(40000);
					ioctl(fb, ARKFB_SHOW_WINDOW_REAL);
					shown = 1;
				}
				pics++;
				next_t += 1.0 / fps;
				if (next_t > now())
					usleep((useconds_t)((next_t - now()) * 1e6));
			}
		}
		if (out.dataLeft > in.dataLen)
			break;
		in.pStream = out.pStrmCurrPos;
		in.streamBusAddress = out.strmCurrBusAddress;
		in.dataLen = out.dataLeft;
	}
	if (!stop && nodisplay && busw >= 0)
		while (Next(dec, &pic, 1) == DEC_PIC_RDY) {
			if (mode_crc) {
				if (picture_crc(memfd, pic.w[busw], width, height, &crc))
					break;
				printf("crc %u %08x\n", pics, crc);
			}
			pics++;
		}
	if (!stop && !nodisplay)
		while (Next(dec, &pic, 1) == DEC_PIC_RDY && fb >= 0 && busw >= 0) {
			va.y_addr = pic.w[busw];
			va.cb_addr = pic.w[busw] + width * height;
			ioctl(fb, ARKFB_SET_FB_ADDR, &va);
			pics++;
			usleep(1000000 / fps);
		}

	if (memfd >= 0)
		close(memfd);
	printf("decoded and %s %u pictures in %.1f s (%.1f fps), %u decode errors\n",
	       mode_crc ? "checksummed" : mode_none ? "dropped" : "shown", pics, now() - t0, pics / (now() - t0 + 1e-9), errs);
	if (fb >= 0) {
		sleep(1);
		ioctl(fb, ARKFB_HIDE_WINDOW_REAL);
		usleep(100000);	/* the layer stops reading before the decoder frees its pictures */
		close(fb);
	}
	Release(dec);
	munmap(sv, strm.size);
	close(mfd);
	return 0;
}
