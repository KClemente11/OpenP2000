/*
 * p2000-videotest: show NV12 colour bars on an ARK1668 LCD video layer under
 * the 4.19 diagnostic image, without the hardware decoder.
 *
 *   p2000-videotest [seconds] [/dev/fbN]     (defaults: 30, /dev/fb3)
 *
 * It allocates two physically contiguous NV12 frames from /dev/memalloc
 * (CMA), fills them with eight vertical colour bars (the second one shifted
 * by half a bar), configures the video layer as the stock libarkcmn does
 * (ARKFB_INIT_VIDEO_DISPLAY, format 0x11 = Y_UV420/NV12), queues frames with
 * ARKFB_SET_FB_ADDR (applied at the next vsync) and shows the layer. It
 * alternates the two frames once a second, so a working flip is visible,
 * then hides the layer before its buffers are freed. SIGINT/SIGTERM end it
 * early, also hiding the layer first.
 *
 * Only the LCD controller's video layer is touched; nothing persistent.
 *
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#define W 1280
#define H 480
#define FRAME (W * H * 3 / 2)

typedef struct { unsigned busAddress; unsigned size; } MemallocParams;
#define MEMALLOC_IOCXGETBUFFER  _IOWR('k', 1, MemallocParams *)

struct ark_fb_init_display {
	unsigned int x, y, right_margin, bottom_margin;
	unsigned int screen_width, screen_height;
	unsigned int format, _reserved0, _reserved1;
	unsigned int param4, param5;
	unsigned int win_width, win_height;
	unsigned int hal_field_1b0, hal_field_1a0;
};
struct ark_fb_set_video_addr { unsigned int y_addr, cb_addr, cr_addr, param5; };

#define ARKFB_SHOW_WINDOW_REAL    _IO('O', 43)
#define ARKFB_HIDE_WINDOW_REAL    _IO('O', 44)
#define ARKFB_SET_FB_ADDR         _IOW('O', 42, struct ark_fb_set_video_addr)
#define ARKFB_INIT_VIDEO_DISPLAY  _IOW('O', 55, struct ark_fb_init_display)
#define ARKFB_GET_LAYER_ID        _IOR('O', 57, int)
#define FORMAT_Y_UV420 0x11

static volatile sig_atomic_t stop;
static void on_signal(int sig) { (void)sig; stop = 1; }

/* BT.601 limited-range Y, Cb, Cr of the classic bars. */
static const unsigned char bars[8][3] = {
	{235, 128, 128}, /* white   */
	{210,  16, 146}, /* yellow  */
	{170, 166,  16}, /* cyan    */
	{145,  54,  34}, /* green   */
	{106, 202, 222}, /* magenta */
	{ 81,  90, 240}, /* red     */
	{ 41, 240, 110}, /* blue    */
	{ 16, 128, 128}, /* black   */
};

static void fill(unsigned char *f, int shift)
{
	unsigned char *uv = f + W * H;
	int x, y, b;

	for (y = 0; y < H; y++)
		for (x = 0; x < W; x++) {
			b = ((x + shift) * 8 / W) % 8;
			f[y * W + x] = bars[b][0];
		}
	for (y = 0; y < H / 2; y++)
		for (x = 0; x < W; x += 2) {
			b = ((x + shift) * 8 / W) % 8;
			uv[y * W + x] = bars[b][1];
			uv[y * W + x + 1] = bars[b][2];
		}
	/* A 4-pixel white border shows the layer's exact placement. */
	for (y = 0; y < H; y++)
		for (x = 0; x < W; x++)
			if (x < 4 || y < 4 || x >= W - 4 || y >= H - 4)
				f[y * W + x] = 235;
}

int main(int argc, char **argv)
{
	int seconds = argc > 1 ? atoi(argv[1]) : 30;
	const char *fbdev = argc > 2 ? argv[2] : "/dev/fb3";
	MemallocParams buf[2];
	unsigned char *va[2];
	struct ark_fb_init_display init;
	struct ark_fb_set_video_addr addr;
	int mfd, fb, layer = -1, i, t;

	signal(SIGINT, on_signal);
	signal(SIGTERM, on_signal);
	mfd = open("/dev/memalloc", O_RDWR | O_SYNC);
	if (mfd < 0) { perror("/dev/memalloc"); return 1; }
	for (i = 0; i < 2; i++) {
		buf[i].busAddress = 0;
		buf[i].size = FRAME;
		if (ioctl(mfd, MEMALLOC_IOCXGETBUFFER, &buf[i]) || !buf[i].busAddress) {
			perror("MEMALLOC_IOCXGETBUFFER");
			return 1;
		}
		va[i] = mmap(NULL, FRAME, PROT_READ | PROT_WRITE, MAP_SHARED, mfd, buf[i].busAddress);
		if (va[i] == MAP_FAILED) { perror("mmap memalloc"); return 1; }
		fill(va[i], i ? W / 16 : 0);
		msync(va[i], FRAME, MS_SYNC);
		printf("frame %d at 0x%08x (%u bytes)\n", i, buf[i].busAddress, buf[i].size);
	}

	fb = open(fbdev, O_RDWR);
	if (fb < 0) { perror(fbdev); return 1; }
	if (ioctl(fb, ARKFB_GET_LAYER_ID, &layer)) { perror("ARKFB_GET_LAYER_ID"); return 1; }
	printf("%s is layer %d (3 = video layer 1, 4 = video layer 2)\n", fbdev, layer);
	if (layer < 3) { fprintf(stderr, "not a video layer; refusing\n"); return 1; }

	memset(&init, 0, sizeof init);
	init.screen_width = W;
	init.screen_height = H;
	init.format = FORMAT_Y_UV420;
	init.win_width = W;
	init.win_height = H;
	if (ioctl(fb, ARKFB_INIT_VIDEO_DISPLAY, &init)) { perror("ARKFB_INIT_VIDEO_DISPLAY"); return 1; }

	memset(&addr, 0, sizeof addr);
	addr.y_addr = buf[0].busAddress;
	addr.cb_addr = buf[0].busAddress + W * H;
	if (ioctl(fb, ARKFB_SET_FB_ADDR, &addr)) { perror("ARKFB_SET_FB_ADDR"); return 1; }
	usleep(50000);
	if (ioctl(fb, ARKFB_SHOW_WINDOW_REAL)) { perror("ARKFB_SHOW_WINDOW_REAL"); return 1; }
	printf("video layer shown for %d s, flipping frames once a second\n", seconds);
	fflush(stdout);

	for (t = 1; t <= seconds && !stop; t++) {
		sleep(1);
		i = t & 1;
		addr.y_addr = buf[i].busAddress;
		addr.cb_addr = buf[i].busAddress + W * H;
		if (ioctl(fb, ARKFB_SET_FB_ADDR, &addr))
			perror("ARKFB_SET_FB_ADDR");
	}

	if (ioctl(fb, ARKFB_HIDE_WINDOW_REAL))
		perror("ARKFB_HIDE_WINDOW_REAL");
	usleep(100000);		/* let the controller stop reading before the buffers go */
	printf("video layer hidden\n");
	close(fb);
	close(mfd);		/* memalloc frees both frames */
	return 0;
}
