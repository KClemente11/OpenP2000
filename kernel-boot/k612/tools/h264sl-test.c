// SPDX-License-Identifier: GPL-2.0
// Copyright (C) 2026 Yoni Gozman
/*
 * h264sl-test - drive a V4L2 stateless H.264 decoder (mainline hantro) through
 * the request API directly, without GStreamer, and print a CRC-32 of every
 * decoded picture in the format of clip.crc ("crc N XXXXXXXX").
 *
 *   h264sl-test [options] IN.h264 > OUT.crc
 *     -v DEV     video device (default /dev/video0)
 *     -m DEV     media device (default /dev/media0)
 *     -q N       requests in flight (default 1: the next picture is queued
 *                only after the previous one has been dequeued; 2 is what
 *                GStreamer's v4l2slh264dec does)
 *     -s US      sleep US microseconds before queueing each picture
 *     -n N       stop after N pictures
 *     -c N       capture buffers (default 10)
 *     -o FILE    also write every picture (W*H*3/2 bytes, NV12) to FILE
 *     -t         log the DPB passed for every picture on stderr
 *     -p         parse only: no device, print what would be queued (with -t)
 *     --show FB  instead of printing CRCs, show every picture on the ARK video
 *                layer FB (e.g. /dev/fb4) without a copy: each capture buffer
 *                is exported once (VIDIOC_EXPBUF) and handed to the LCD driver
 *                with ARKFB_SET_FB_DMABUF (k612 patch 0010)
 *     --fps N    presentation rate for --show (default 30)
 *     --print-ioctls  print the ARK ioctl numbers this tool uses and exit
 *
 * --show: picture i is shown at t0 + i/fps (t0 = when the first one is set).
 * A capture buffer goes back to the decoder only when it is not queued, not
 * in the DPB and the driver reports that the layer no longer reads it
 * (done_seq). A shown picture is often still a reference picture; that is
 * fine, since the display only reads it, and the count is printed. The
 * decoder runs ahead of the display by the request depth (-q).
 * Scope: what an x264/CarPlay-style stream needs and nothing more. Progressive
 * frames, I and P slices (B slices are refused), CAVLC or CABAC, POC types 0
 * and 2, sliding-window reference marking (MMCO and long-term references are
 * refused), no scaling matrices, no weighted prediction, one or more slices
 * per picture. Output order is decoding order, which equals display order for
 * such streams.
 *
 * Writes only stdout, stderr and the -o file. Build: static armhf, see
 * kernel-boot/k612/research/hantro-mainline-pframe-errors.md.
 */
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <poll.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <linux/media.h>
#include <linux/videodev2.h>

static void die(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	fputs("h264sl-test: ", stderr);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	fputc('\n', stderr);
	exit(1);
}

static void xioctl(int fd, unsigned long req, void *arg, const char *what)
{
	while (ioctl(fd, req, arg) < 0) {
		if (errno != EINTR)
			die("%s: %s", what, strerror(errno));
	}
}

/* ---- bit reader over an RBSP (emulation prevention removed) ---- */
struct bits { const uint8_t *b; size_t n, p; };

static unsigned u(struct bits *r, int n)
{
	unsigned v = 0;

	while (n--) {
		if (r->p >= r->n * 8)
			die("bitstream truncated");
		v = (v << 1) | ((r->b[r->p >> 3] >> (7 - (r->p & 7))) & 1);
		r->p++;
	}
	return v;
}

static unsigned ue(struct bits *r)
{
	int z = 0;

	while (!u(r, 1))
		if (++z > 31)
			die("bad Exp-Golomb code");
	return ((1u << z) - 1) + u(r, z);
}

static int se(struct bits *r)
{
	unsigned k = ue(r);

	return (k & 1) ? (int)((k + 1) / 2) : -(int)(k / 2);
}

static int more_rbsp(const struct bits *r)
{
	size_t last = r->n * 8;

	while (last > 0 && !((r->b[(last - 1) >> 3] >> (7 - ((last - 1) & 7))) & 1))
		last--;
	return r->p < last - 1;	/* the last 1 is the stop bit */
}

static size_t unescape(const uint8_t *in, size_t n, uint8_t *out)
{
	size_t i, o = 0;
	int z = 0;

	for (i = 0; i < n; i++) {
		if (z >= 2 && in[i] == 3) {
			z = 0;
			continue;
		}
		out[o++] = in[i];
		z = in[i] ? 0 : z + 1;
	}
	return o;
}

/* ---- parameter sets and slice headers ---- */
static struct v4l2_ctrl_h264_sps sps;
static struct v4l2_ctrl_h264_pps pps;
static int have_sps, have_pps;

static void parse_sps(struct bits *r)
{
	unsigned prof;

	memset(&sps, 0, sizeof(sps));
	prof = sps.profile_idc = u(r, 8);
	sps.constraint_set_flags = u(r, 8);
	sps.level_idc = u(r, 8);
	sps.seq_parameter_set_id = ue(r);
	sps.chroma_format_idc = 1;
	if (prof == 100 || prof == 110 || prof == 122 || prof == 244 || prof == 44 ||
	    prof == 83 || prof == 86 || prof == 118 || prof == 128 || prof == 138 ||
	    prof == 139 || prof == 134 || prof == 135) {
		sps.chroma_format_idc = ue(r);
		if (sps.chroma_format_idc == 3 && u(r, 1))
			sps.flags |= V4L2_H264_SPS_FLAG_SEPARATE_COLOUR_PLANE;
		sps.bit_depth_luma_minus8 = ue(r);
		sps.bit_depth_chroma_minus8 = ue(r);
		if (u(r, 1))
			sps.flags |= V4L2_H264_SPS_FLAG_QPPRIME_Y_ZERO_TRANSFORM_BYPASS;
		if (u(r, 1))
			die("SPS scaling matrices are not supported");
	}
	sps.log2_max_frame_num_minus4 = ue(r);
	sps.pic_order_cnt_type = ue(r);
	if (sps.pic_order_cnt_type == 0)
		sps.log2_max_pic_order_cnt_lsb_minus4 = ue(r);
	else if (sps.pic_order_cnt_type == 1)
		die("POC type 1 is not supported");
	sps.max_num_ref_frames = ue(r);
	if (u(r, 1))
		sps.flags |= V4L2_H264_SPS_FLAG_GAPS_IN_FRAME_NUM_VALUE_ALLOWED;
	sps.pic_width_in_mbs_minus1 = ue(r);
	sps.pic_height_in_map_units_minus1 = ue(r);
	if (!u(r, 1))
		die("interlaced streams are not supported");
	sps.flags |= V4L2_H264_SPS_FLAG_FRAME_MBS_ONLY;
	if (u(r, 1))
		sps.flags |= V4L2_H264_SPS_FLAG_DIRECT_8X8_INFERENCE;
	have_sps = 1;
}

static void parse_pps(struct bits *r)
{
	memset(&pps, 0, sizeof(pps));
	pps.pic_parameter_set_id = ue(r);
	pps.seq_parameter_set_id = ue(r);
	if (u(r, 1))
		pps.flags |= V4L2_H264_PPS_FLAG_ENTROPY_CODING_MODE;
	if (u(r, 1))
		pps.flags |= V4L2_H264_PPS_FLAG_BOTTOM_FIELD_PIC_ORDER_IN_FRAME_PRESENT;
	if (ue(r))
		die("slice groups are not supported");
	pps.num_ref_idx_l0_default_active_minus1 = ue(r);
	pps.num_ref_idx_l1_default_active_minus1 = ue(r);
	if (u(r, 1))
		die("weighted prediction is not supported");
	pps.weighted_bipred_idc = u(r, 2);
	pps.pic_init_qp_minus26 = se(r);
	pps.pic_init_qs_minus26 = se(r);
	pps.chroma_qp_index_offset = se(r);
	if (u(r, 1))
		pps.flags |= V4L2_H264_PPS_FLAG_DEBLOCKING_FILTER_CONTROL_PRESENT;
	if (u(r, 1))
		pps.flags |= V4L2_H264_PPS_FLAG_CONSTRAINED_INTRA_PRED;
	if (u(r, 1))
		pps.flags |= V4L2_H264_PPS_FLAG_REDUNDANT_PIC_CNT_PRESENT;
	pps.second_chroma_qp_index_offset = pps.chroma_qp_index_offset;
	if (more_rbsp(r)) {
		if (u(r, 1))
			pps.flags |= V4L2_H264_PPS_FLAG_TRANSFORM_8X8_MODE;
		if (u(r, 1))
			die("PPS scaling matrices are not supported");
		pps.second_chroma_qp_index_offset = se(r);
	}
	have_pps = 1;
}

struct slice {
	int idr, nal_ref_idc, first_mb, type;
	unsigned frame_num, idr_pic_id, poc_lsb;
	int delta_bottom;
	unsigned poc_bits, marking_bits;
};

static void parse_slice(struct bits *r, int nal_type, int nal_ref_idc, struct slice *s)
{
	size_t p;

	memset(s, 0, sizeof(*s));
	s->idr = nal_type == 5;
	s->nal_ref_idc = nal_ref_idc;
	s->first_mb = ue(r);
	s->type = ue(r) % 5;
	if (s->type != 0 && s->type != 2)
		die("only I and P slices are supported (slice type %d)", s->type);
	if (ue(r) != pps.pic_parameter_set_id)
		die("more than one PPS is not supported");
	s->frame_num = u(r, sps.log2_max_frame_num_minus4 + 4);
	if (s->idr)
		s->idr_pic_id = ue(r);
	p = r->p;
	if (sps.pic_order_cnt_type == 0) {
		s->poc_lsb = u(r, sps.log2_max_pic_order_cnt_lsb_minus4 + 4);
		if (pps.flags & V4L2_H264_PPS_FLAG_BOTTOM_FIELD_PIC_ORDER_IN_FRAME_PRESENT)
			s->delta_bottom = se(r);
	}
	s->poc_bits = r->p - p;
	if (pps.flags & V4L2_H264_PPS_FLAG_REDUNDANT_PIC_CNT_PRESENT)
		ue(r);
	if (s->type == 0) {
		if (u(r, 1))
			ue(r);	/* num_ref_idx_l0_active_minus1 */
		if (u(r, 1)) {	/* ref_pic_list_modification_flag_l0 */
			unsigned idc;

			while ((idc = ue(r)) != 3) {
				if (idc > 2)
					die("bad list modification");
				ue(r);
			}
		}
	}
	if (nal_ref_idc) {
		p = r->p;
		if (s->idr) {
			u(r, 1);
			if (u(r, 1))
				die("long-term IDR is not supported");
		} else if (u(r, 1)) {
			die("adaptive reference marking (MMCO) is not supported");
		}
		s->marking_bits = r->p - p;
	}
}

/* ---- pictures ---- */
struct pic {
	const uint8_t *data;	/* first slice NAL including its start code */
	size_t len;		/* through the end of its last slice */
	struct slice s;
};

static struct pic *pics;
static int npics;

static void scan(const uint8_t *d, size_t n)
{
	static uint8_t rbsp[4096];
	size_t i = 0;
	int cap = 0;

	while (i + 3 < n) {
		size_t s, e, k;
		int type, ref;
		struct bits r;

		if (!(d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 1)) {
			i++;
			continue;
		}
		s = (i > 0 && d[i - 1] == 0) ? i - 1 : i;
		k = i + 3;
		for (e = k; e + 2 < n && !(d[e] == 0 && d[e + 1] == 0 && d[e + 2] == 1); e++)
			;
		if (e + 2 >= n)
			e = n;
		else if (d[e - 1] == 0)
			e--;
		type = d[k] & 31;
		ref = (d[k] >> 5) & 3;
		r.b = rbsp;
		r.n = unescape(d + k + 1, (e - k - 1) < sizeof(rbsp) ? e - k - 1 : sizeof(rbsp), rbsp);
		r.p = 0;
		if (type == 7) {
			parse_sps(&r);
		} else if (type == 8) {
			if (!have_sps)
				die("PPS before SPS");
			parse_pps(&r);
		} else if (type == 1 || type == 5) {
			struct slice sl;

			if (!have_pps)
				die("slice before PPS");
			parse_slice(&r, type, ref, &sl);
			if (sl.first_mb == 0) {
				if (npics == cap) {
					cap = cap ? cap * 2 : 256;
					pics = realloc(pics, cap * sizeof(*pics));
					if (!pics)
						die("out of memory");
				}
				pics[npics].data = d + s;
				pics[npics].s = sl;
				npics++;
			}
			if (npics)
				pics[npics - 1].len = d + e - pics[npics - 1].data;
		}
		i = e;
	}
}

/* ---- CRC-32 (zlib polynomial), as clip.crc ---- */
static uint32_t crc_tab[256];

static uint32_t crc32_buf(uint32_t c, const uint8_t *p, size_t n)
{
	if (!crc_tab[1]) {
		for (uint32_t i = 0; i < 256; i++) {
			uint32_t v = i;

			for (int k = 0; k < 8; k++)
				v = (v & 1) ? 0xedb88320u ^ (v >> 1) : v >> 1;
			crc_tab[i] = v;
		}
	}
	c = ~c;
	while (n--)
		c = crc_tab[(c ^ *p++) & 0xff] ^ (c >> 8);
	return ~c;
}

/* ---- decoder state ---- */
struct ref { int pic, buf; unsigned frame_num; int poc; };

#define MAX_BUFS 32
struct vbuf { uint8_t *mem; size_t len; int busy; uint32_t seq; };

static int vfd, mfd, depth = 1, ncap = 10, trace, dry;
static unsigned sleep_us;
static struct vbuf outb[MAX_BUFS], capb[MAX_BUFS];
static int nout = 4;
static unsigned cap_bpl, W, H;
static FILE *rawf;
static struct ref dpb[16];
static int ndpb;

/* ---- --show: the ARK LCD driver's video layer (k612 patch 0010) ---- */
struct ark_fb_init_display {
	unsigned int x, y, right_margin, bottom_margin, screen_width, screen_height;
	unsigned int format, _reserved0, _reserved1, param4, param5;
	unsigned int win_width, win_height, hal_field_1b0, hal_field_1a0;
};
struct ark_fb_dmabuf {
	int32_t fd;
	uint32_t y_offset, cb_offset, cr_offset;
	uint32_t seq, done_seq;		/* out */
};
#define ARKFB_WAITFORVSYNC        _IO('O', 38)
#define ARKFB_SHOW_WINDOW_REAL    _IO('O', 43)
#define ARKFB_HIDE_WINDOW_REAL    _IO('O', 44)
#define ARKFB_INIT_VIDEO_DISPLAY  _IOW('O', 55, struct ark_fb_init_display)
#define ARKFB_GET_LAYER_ID        _IOR('O', 57, int)
#define ARKFB_SET_FB_DMABUF       _IOWR('O', 64, struct ark_fb_dmabuf)
#define ARKFB_GET_FB_DMABUF       _IOR('O', 65, struct ark_fb_dmabuf)

static const char *showdev;
static double fps = 30;
static int fbfd = -1, dmafd[MAX_BUFS], nshown, nlate, nwaits, nref_shown;
static unsigned cap_h;
static uint32_t done_seq, last_seq;
static struct timespec show_t0;

static double since(const struct timespec *a)
{
	struct timespec b;

	clock_gettime(CLOCK_MONOTONIC, &b);
	return (b.tv_sec - a->tv_sec) + (b.tv_nsec - a->tv_nsec) / 1e9;
}

static void refresh_done(void)
{
	struct ark_fb_dmabuf q;

	if (fbfd < 0)
		return;
	memset(&q, 0, sizeof(q));
	xioctl(fbfd, ARKFB_GET_FB_DMABUF, &q, "ARKFB_GET_FB_DMABUF");
	done_seq = q.done_seq;
}

/* Still read (or about to be read) by the video layer. */
static int held_by_display(int buf)
{
	return capb[buf].seq && capb[buf].seq > done_seq;
}

static int buf_in_dpb(int buf);

static void show_picture(int buf, int pic)
{
	struct ark_fb_dmabuf d;
	struct timespec at;
	double due;

	if (fbfd < 0) {
		struct ark_fb_init_display init;
		int layer = -1;

		fbfd = open(showdev, O_RDWR);
		if (fbfd < 0)
			die("%s: %s", showdev, strerror(errno));
		if (ioctl(fbfd, ARKFB_GET_LAYER_ID, &layer) || layer < 3)
			die("%s is not an ARK video layer", showdev);
		memset(&init, 0, sizeof(init));
		init.screen_width = init.win_width = W;
		init.screen_height = init.win_height = H;
		init.format = 0x11;	/* Y_UV420 semi-planar (NV12) */
		xioctl(fbfd, ARKFB_INIT_VIDEO_DISPLAY, &init, "ARKFB_INIT_VIDEO_DISPLAY");
	}
	if (nshown) {
		due = pic / fps;
		at = show_t0;
		at.tv_sec += (time_t)due;
		at.tv_nsec += (long)((due - (time_t)due) * 1e9);
		if (at.tv_nsec >= 1000000000L) {
			at.tv_sec++;
			at.tv_nsec -= 1000000000L;
		}
		if (since(&show_t0) > due + 1 / fps)
			nlate++;
		while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &at, NULL) == EINTR)
			;
	}
	memset(&d, 0, sizeof(d));
	d.fd = dmafd[buf];
	d.y_offset = 0;
	d.cb_offset = cap_bpl * cap_h;
	xioctl(fbfd, ARKFB_SET_FB_DMABUF, &d, "ARKFB_SET_FB_DMABUF");
	capb[buf].seq = last_seq = d.seq;
	done_seq = d.done_seq;
	if (buf_in_dpb(buf))
		nref_shown++;
	if (!nshown++) {
		clock_gettime(CLOCK_MONOTONIC, &show_t0);
		/* Let the first address latch before the layer is enabled. */
		ioctl(fbfd, ARKFB_WAITFORVSYNC);
		ioctl(fbfd, ARKFB_WAITFORVSYNC);
		xioctl(fbfd, ARKFB_SHOW_WINDOW_REAL, NULL, "ARKFB_SHOW_WINDOW");
	}
}

static void show_finish(void)
{
	int i;

	if (fbfd < 0)
		return;
	sleep(1);	/* keep the last picture up for a moment */
	xioctl(fbfd, ARKFB_HIDE_WINDOW_REAL, NULL, "ARKFB_HIDE_WINDOW");
	for (i = 0; i < 10 && done_seq < last_seq; i++) {
		ioctl(fbfd, ARKFB_WAITFORVSYNC);
		refresh_done();
	}
	if (done_seq < last_seq)
		fprintf(stderr, "h264sl-test: the layer still holds seq %u..%u after hiding\n", done_seq + 1, last_seq);
	close(fbfd);
	fbfd = -1;
}

struct inflight { int pic, req, out, cap; };
static struct inflight fl[MAX_BUFS];
static int nfl;

static void setup_queue(enum v4l2_buf_type type, struct vbuf *b, int n)
{
	struct v4l2_requestbuffers rb = { .count = n, .type = type, .memory = V4L2_MEMORY_MMAP };
	int i;

	xioctl(vfd, VIDIOC_REQBUFS, &rb, "REQBUFS");
	if ((int)rb.count < n)
		die("driver gave %u buffers, need %d", rb.count, n);
	for (i = 0; i < n; i++) {
		struct v4l2_plane pl[VIDEO_MAX_PLANES];
		struct v4l2_buffer vb = { .index = i, .type = type, .memory = V4L2_MEMORY_MMAP,
					  .m.planes = pl, .length = VIDEO_MAX_PLANES };

		memset(pl, 0, sizeof(pl));
		xioctl(vfd, VIDIOC_QUERYBUF, &vb, "QUERYBUF");
		b[i].len = pl[0].length;
		b[i].mem = mmap(NULL, pl[0].length, PROT_READ | PROT_WRITE, MAP_SHARED,
				vfd, pl[0].m.mem_offset);
		if (b[i].mem == MAP_FAILED)
			die("mmap: %s", strerror(errno));
	}
}

static int buf_in_dpb(int buf)
{
	for (int i = 0; i < ndpb; i++)
		if (dpb[i].buf == buf)
			return 1;
	return 0;
}

static void complete_oldest(void)
{
	struct inflight f = fl[0];
	struct pollfd p = { .fd = f.req, .events = POLLPRI };
	struct v4l2_plane pl[VIDEO_MAX_PLANES];
	struct v4l2_buffer vb;
	uint32_t c;
	unsigned y;
	int r;

	r = poll(&p, 1, 3000);
	if (r <= 0)
		die("picture %d: request did not complete", f.pic);
	memset(&vb, 0, sizeof(vb));
	memset(pl, 0, sizeof(pl));
	vb.type = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE;
	vb.memory = V4L2_MEMORY_MMAP;
	vb.m.planes = pl;
	vb.length = VIDEO_MAX_PLANES;
	xioctl(vfd, VIDIOC_DQBUF, &vb, "DQBUF output");
	outb[vb.index].busy = 0;
	memset(&vb, 0, sizeof(vb));
	memset(pl, 0, sizeof(pl));
	vb.type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
	vb.memory = V4L2_MEMORY_MMAP;
	vb.m.planes = pl;
	vb.length = VIDEO_MAX_PLANES;
	xioctl(vfd, VIDIOC_DQBUF, &vb, "DQBUF capture");
	if ((int)vb.index != f.cap)
		die("picture %d: expected capture buffer %d, got %u", f.pic, f.cap, vb.index);
	if (vb.flags & V4L2_BUF_FLAG_ERROR)
		fprintf(stderr, "picture %d: decoder reported an error\n", f.pic);
	if ((uint64_t)vb.timestamp.tv_sec * 1000000 + vb.timestamp.tv_usec != (uint64_t)f.pic)
		fprintf(stderr, "picture %d: capture timestamp %ld.%06ld\n", f.pic,
			(long)vb.timestamp.tv_sec, (long)vb.timestamp.tv_usec);
	if (showdev) {
		show_picture(f.cap, f.pic);
	} else {
		c = 0;
		for (y = 0; y < H; y++)
			c = crc32_buf(c, capb[f.cap].mem + (size_t)y * cap_bpl, W);
		for (y = 0; y < H / 2; y++)
			c = crc32_buf(c, capb[f.cap].mem + (size_t)cap_bpl * H + (size_t)y * cap_bpl, W);
		printf("crc %d %08x\n", f.pic, c);
		fflush(stdout);
	}
	if (rawf) {
		for (y = 0; y < H; y++)
			fwrite(capb[f.cap].mem + (size_t)y * cap_bpl, 1, W, rawf);
		for (y = 0; y < H / 2; y++)
			fwrite(capb[f.cap].mem + (size_t)cap_bpl * H + (size_t)y * cap_bpl, 1, W, rawf);
	}
	capb[f.cap].busy = 0;
	close(f.req);
	memmove(fl, fl + 1, --nfl * sizeof(fl[0]));
}

static int poc_of(const struct slice *s)
{
	static int prev_msb, prev_lsb, prev_fn, prev_off;
	unsigned max_fn = 1u << (sps.log2_max_frame_num_minus4 + 4);
	int poc;

	if (sps.pic_order_cnt_type == 0) {
		int max_lsb = 1 << (sps.log2_max_pic_order_cnt_lsb_minus4 + 4), msb;
		int lsb = s->poc_lsb;

		if (s->idr)
			prev_msb = prev_lsb = 0;
		if (lsb < prev_lsb && prev_lsb - lsb >= max_lsb / 2)
			msb = prev_msb + max_lsb;
		else if (lsb > prev_lsb && lsb - prev_lsb > max_lsb / 2)
			msb = prev_msb - max_lsb;
		else
			msb = prev_msb;
		poc = msb + lsb;
		if (s->nal_ref_idc) {
			prev_msb = msb;
			prev_lsb = lsb;
		}
		return poc;
	}
	/* type 2 */
	if (s->idr)
		prev_off = 0, prev_fn = 0;
	else if ((int)s->frame_num < prev_fn)
		prev_off += max_fn;
	prev_fn = s->frame_num;
	if (s->idr)
		return 0;
	poc = 2 * (prev_off + (int)s->frame_num);
	return s->nal_ref_idc ? poc : poc - 1;
}

static void decode(int i)
{
	const struct pic *pc = &pics[i];
	const struct slice *s = &pc->s;
	struct v4l2_ctrl_h264_decode_params dp;
	struct v4l2_ext_control ctrl[3];
	struct v4l2_ext_controls ec;
	struct v4l2_plane pl[VIDEO_MAX_PLANES];
	struct v4l2_buffer vb;
	unsigned max_fn = 1u << (sps.log2_max_frame_num_minus4 + 4);
	int ob, cb, req, k, poc;

	while (nfl >= depth)
		complete_oldest();
	for (ob = 0; ob < nout && outb[ob].busy; ob++)
		;
	for (k = 0;; k++) {
		for (cb = 0; cb < ncap && (capb[cb].busy || buf_in_dpb(cb) || held_by_display(cb)); cb++)
			;
		if (cb < ncap || !showdev || k > 60)
			break;
		/* --show: every free buffer is still on the display; finish a
		 * picture in flight, or wait for a frame interrupt. */
		nwaits++;
		if (nfl)
			complete_oldest();
		else
			ioctl(fbfd, ARKFB_WAITFORVSYNC);
		refresh_done();
	}
	if (ob == nout || cb == ncap)
		die("picture %d: no free buffer (use more -c)", i);
	if (!dry && pc->len > outb[ob].len)
		die("picture %d: %zu bytes do not fit the %zu-byte bitstream buffer", i, pc->len, outb[ob].len);
	if (sleep_us && !dry)
		usleep(sleep_us);

	poc = poc_of(s);
	if (s->idr)
		ndpb = 0;
	memset(&dp, 0, sizeof(dp));
	for (k = 0; k < ndpb; k++) {
		struct v4l2_h264_dpb_entry *e = &dp.dpb[k];
		int fnw = dpb[k].frame_num > s->frame_num ? (int)dpb[k].frame_num - (int)max_fn
							   : (int)dpb[k].frame_num;

		e->reference_ts = (uint64_t)dpb[k].pic * 1000;
		e->pic_num = fnw;
		e->frame_num = dpb[k].frame_num;
		e->fields = V4L2_H264_FRAME_REF;
		e->top_field_order_cnt = e->bottom_field_order_cnt = dpb[k].poc;
		e->flags = V4L2_H264_DPB_ENTRY_FLAG_VALID | V4L2_H264_DPB_ENTRY_FLAG_ACTIVE;
	}
	dp.nal_ref_idc = s->nal_ref_idc;
	dp.frame_num = s->frame_num;
	dp.top_field_order_cnt = poc;
	dp.bottom_field_order_cnt = poc + (sps.pic_order_cnt_type == 0 ? s->delta_bottom : 0);
	dp.idr_pic_id = s->idr_pic_id;
	dp.pic_order_cnt_lsb = s->poc_lsb;
	dp.delta_pic_order_cnt_bottom = s->delta_bottom;
	dp.dec_ref_pic_marking_bit_size = s->marking_bits;
	dp.pic_order_cnt_bit_size = s->poc_bits;
	if (s->idr)
		dp.flags |= V4L2_H264_DECODE_PARAM_FLAG_IDR_PIC;
	if (s->type == 0)
		dp.flags |= V4L2_H264_DECODE_PARAM_FLAG_PFRAME;
	if (trace) {
		fprintf(stderr, "pic %d %s frame_num %u poc %d buf %d dpb", i,
			s->idr ? "IDR" : s->type == 0 ? "P" : "I", s->frame_num, poc, cb);
		for (k = 0; k < ndpb; k++)
			fprintf(stderr, " [pic %d buf %d fn %u]", dpb[k].pic, dpb[k].buf, dpb[k].frame_num);
		fputc('\n', stderr);
	}
	if (dry) {
		req = -1;
		goto mark;
	}

	xioctl(mfd, MEDIA_IOC_REQUEST_ALLOC, &req, "MEDIA_IOC_REQUEST_ALLOC");
	memset(ctrl, 0, sizeof(ctrl));
	ctrl[0].id = V4L2_CID_STATELESS_H264_SPS;
	ctrl[0].size = sizeof(sps);
	ctrl[0].ptr = &sps;
	ctrl[1].id = V4L2_CID_STATELESS_H264_PPS;
	ctrl[1].size = sizeof(pps);
	ctrl[1].ptr = &pps;
	ctrl[2].id = V4L2_CID_STATELESS_H264_DECODE_PARAMS;
	ctrl[2].size = sizeof(dp);
	ctrl[2].ptr = &dp;
	memset(&ec, 0, sizeof(ec));
	ec.which = V4L2_CTRL_WHICH_REQUEST_VAL;
	ec.request_fd = req;
	ec.count = 3;
	ec.controls = ctrl;
	xioctl(vfd, VIDIOC_S_EXT_CTRLS, &ec, "S_EXT_CTRLS (request)");

	memset(&vb, 0, sizeof(vb));
	memset(pl, 0, sizeof(pl));
	vb.index = cb;
	vb.type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
	vb.memory = V4L2_MEMORY_MMAP;
	vb.m.planes = pl;
	vb.length = 1;
	xioctl(vfd, VIDIOC_QBUF, &vb, "QBUF capture");

	memcpy(outb[ob].mem, pc->data, pc->len);
	memset(&vb, 0, sizeof(vb));
	memset(pl, 0, sizeof(pl));
	pl[0].bytesused = pc->len;
	vb.index = ob;
	vb.type = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE;
	vb.memory = V4L2_MEMORY_MMAP;
	vb.m.planes = pl;
	vb.length = 1;
	vb.flags = V4L2_BUF_FLAG_REQUEST_FD;
	vb.request_fd = req;
	vb.timestamp.tv_sec = i / 1000000;
	vb.timestamp.tv_usec = i % 1000000;
	xioctl(vfd, VIDIOC_QBUF, &vb, "QBUF output");
	xioctl(req, MEDIA_REQUEST_IOC_QUEUE, NULL, "MEDIA_REQUEST_IOC_QUEUE");

	outb[ob].busy = capb[cb].busy = 1;
	fl[nfl++] = (struct inflight){ .pic = i, .req = req, .out = ob, .cap = cb };

mark:
	/* Sliding-window marking after the picture. */
	if (s->nal_ref_idc) {
		if (ndpb && ndpb >= (sps.max_num_ref_frames ? sps.max_num_ref_frames : 1)) {
			int old = 0;

			for (k = 1; k < ndpb; k++) {
				int a = dpb[k].frame_num > s->frame_num ? (int)dpb[k].frame_num - (int)max_fn : (int)dpb[k].frame_num;
				int b = dpb[old].frame_num > s->frame_num ? (int)dpb[old].frame_num - (int)max_fn : (int)dpb[old].frame_num;

				if (a < b)
					old = k;
			}
			memmove(dpb + old, dpb + old + 1, (--ndpb - old) * sizeof(dpb[0]));
		}
		dpb[ndpb++] = (struct ref){ .pic = i, .buf = cb, .frame_num = s->frame_num, .poc = poc };
	}
}

int main(int argc, char **argv)
{
	const char *vdev = "/dev/video0", *mdev = "/dev/media0", *raw = NULL;
	struct v4l2_format f;
	struct v4l2_ext_control ctrl;
	struct v4l2_ext_controls ec;
	struct timespec t0, t1;
	int opt, n = -1, type, i, fd;
	struct stat st;
	uint8_t *d;

	static const struct option lopts[] = {
		{ "show", required_argument, NULL, 'S' },
		{ "fps", required_argument, NULL, 'F' },
		{ "print-ioctls", no_argument, NULL, 'I' },
		{ NULL, 0, NULL, 0 }
	};

	while ((opt = getopt_long(argc, argv, "v:m:q:s:n:c:o:tp", lopts, NULL)) != -1) {
		switch (opt) {
		case 'S': showdev = optarg; break;
		case 'F': fps = strtod(optarg, NULL); break;
		case 'I':
			printf("ARKFB_SET_FB_DMABUF %#lx\nARKFB_GET_FB_DMABUF %#lx\nsizeof %zu\n",
			       (unsigned long)ARKFB_SET_FB_DMABUF, (unsigned long)ARKFB_GET_FB_DMABUF,
			       sizeof(struct ark_fb_dmabuf));
			return 0;
		case 'v': vdev = optarg; break;
		case 'm': mdev = optarg; break;
		case 'q': depth = atoi(optarg); break;
		case 's': sleep_us = strtoul(optarg, NULL, 0); break;
		case 'n': n = atoi(optarg); break;
		case 'c': ncap = atoi(optarg); break;
		case 'o': raw = optarg; break;
		case 't': trace = 1; break;
		case 'p': dry = 1; break;
		default: die("usage: h264sl-test [-v dev] [-m dev] [-q depth] [-s us] [-n N] [-c N] [-o raw] [-t] [--show FB [--fps N]] IN.h264");
		}
	}
	if (optind != argc - 1 || depth < 1 || ncap < 2 || ncap > MAX_BUFS || depth > nout || !(fps > 0 && fps <= 120))
		die("usage: h264sl-test [-v dev] [-m dev] [-q depth 1..4] [-s us] [-n N] [-c 2..32] [-o raw] [-t] IN.h264");
	fd = open(argv[optind], O_RDONLY);
	if (fd < 0 || fstat(fd, &st) < 0)
		die("%s: %s", argv[optind], strerror(errno));
	d = mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
	if (d == MAP_FAILED)
		die("mmap input: %s", strerror(errno));
	scan(d, st.st_size);
	if (!npics)
		die("no pictures found");
	if (n < 0 || n > npics)
		n = npics;
	W = (sps.pic_width_in_mbs_minus1 + 1) * 16;
	H = (sps.pic_height_in_map_units_minus1 + 1) * 16;
	fprintf(stderr, "%d pictures, %ux%u, profile %u, %u reference frames, POC type %u; depth %d, %d capture buffers\n",
		npics, W, H, sps.profile_idc, sps.max_num_ref_frames, sps.pic_order_cnt_type, depth, ncap);
	if (dry) {
		for (i = 0; i < n; i++)
			decode(i);
		return 0;
	}
	if (raw && !(rawf = fopen(raw, "wb")))
		die("%s: %s", raw, strerror(errno));

	vfd = open(vdev, O_RDWR);
	if (vfd < 0)
		die("%s: %s", vdev, strerror(errno));
	mfd = open(mdev, O_RDWR);
	if (mfd < 0)
		die("%s: %s", mdev, strerror(errno));

	memset(&f, 0, sizeof(f));
	f.type = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE;
	f.fmt.pix_mp.pixelformat = V4L2_PIX_FMT_H264_SLICE;
	f.fmt.pix_mp.width = W;
	f.fmt.pix_mp.height = H;
	f.fmt.pix_mp.num_planes = 1;
	xioctl(vfd, VIDIOC_S_FMT, &f, "S_FMT output");

	memset(&ctrl, 0, sizeof(ctrl));
	ctrl.id = V4L2_CID_STATELESS_H264_SPS;
	ctrl.size = sizeof(sps);
	ctrl.ptr = &sps;
	memset(&ec, 0, sizeof(ec));
	ec.which = V4L2_CTRL_WHICH_CUR_VAL;
	ec.count = 1;
	ec.controls = &ctrl;
	xioctl(vfd, VIDIOC_S_EXT_CTRLS, &ec, "S_EXT_CTRLS (SPS)");

	memset(&f, 0, sizeof(f));
	f.type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
	xioctl(vfd, VIDIOC_G_FMT, &f, "G_FMT capture");
	if (f.fmt.pix_mp.pixelformat != V4L2_PIX_FMT_NV12)
		die("capture format is not NV12");
	cap_bpl = f.fmt.pix_mp.plane_fmt[0].bytesperline;
	cap_h = f.fmt.pix_mp.height;
	if (showdev && cap_bpl != W)
		die("--show: the layer has no stride setting, but lines are %u bytes for width %u", cap_bpl, W);
	if (f.fmt.pix_mp.num_planes != 1 || cap_bpl < W || f.fmt.pix_mp.height < H)
		die("unexpected capture layout (%u planes, %u bytes per line, height %u)",
		    f.fmt.pix_mp.num_planes, cap_bpl, f.fmt.pix_mp.height);

	setup_queue(V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE, outb, nout);
	setup_queue(V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE, capb, ncap);
	for (i = 0; showdev && i < ncap; i++) {
		struct v4l2_exportbuffer eb = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE, .index = i,
						.plane = 0, .flags = O_RDONLY | O_CLOEXEC };

		xioctl(vfd, VIDIOC_EXPBUF, &eb, "VIDIOC_EXPBUF");
		dmafd[i] = eb.fd;
	}
	type = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE;
	xioctl(vfd, VIDIOC_STREAMON, &type, "STREAMON output");
	type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
	xioctl(vfd, VIDIOC_STREAMON, &type, "STREAMON capture");

	clock_gettime(CLOCK_MONOTONIC, &t0);
	for (i = 0; i < n; i++)
		decode(i);
	while (nfl)
		complete_oldest();
	clock_gettime(CLOCK_MONOTONIC, &t1);
	fprintf(stderr, "%d pictures in %.3f s\n", n,
		(t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) / 1e9);
	if (showdev) {
		fprintf(stderr, "shown %d pictures on %s in %.3f s (%.1f fps, target %.1f); %d late by more than a frame, "
			"%d waits for a buffer still on the display, %d shown while still a reference picture\n",
			nshown, showdev, since(&show_t0), nshown / (since(&show_t0) + 1e-9), fps, nlate, nwaits, nref_shown);
		show_finish();
		for (i = 0; i < ncap; i++)
			close(dmafd[i]);
	}
	if (rawf)
		fclose(rawf);
	type = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE;
	ioctl(vfd, VIDIOC_STREAMOFF, &type);
	type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
	ioctl(vfd, VIDIOC_STREAMOFF, &type);
	return 0;
}
