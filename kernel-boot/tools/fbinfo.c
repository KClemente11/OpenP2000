/*
 * Print the physical layout of /dev/fb0..fb4 (read-only ioctls), for kboot's
 * on-screen progress markers. Static ARM binary; no libraries on the unit.
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman
 */
#include <fcntl.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <linux/fb.h>

int main(void)
{
	for (int i = 0; i < 5; i++) {
		char path[16];
		struct fb_fix_screeninfo fix;
		struct fb_var_screeninfo var;
		int fd;

		snprintf(path, sizeof(path), "/dev/fb%d", i);
		fd = open(path, O_RDONLY);
		if (fd < 0) {
			printf("fb%d open-failed\n", i);
			continue;
		}
		if (ioctl(fd, FBIOGET_FSCREENINFO, &fix) || ioctl(fd, FBIOGET_VSCREENINFO, &var)) {
			printf("fb%d ioctl-failed\n", i);
			close(fd);
			continue;
		}
		printf("fb%d id=%.16s smem_start=0x%08lx smem_len=%u line_length=%u "
		       "res=%ux%u virt=%ux%u offset=%u,%u bpp=%u red=%u/%u green=%u/%u blue=%u/%u\n",
		       i, fix.id, fix.smem_start, fix.smem_len, fix.line_length,
		       var.xres, var.yres, var.xres_virtual, var.yres_virtual,
		       var.xoffset, var.yoffset, var.bits_per_pixel,
		       var.red.offset, var.red.length, var.green.offset, var.green.length,
		       var.blue.offset, var.blue.length);
		close(fd);
	}
	return 0;
}
