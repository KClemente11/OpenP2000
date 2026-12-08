# Zero-copy display of Hantro pictures: dmabuf import on the ARK video layer

Status: **built and verified offline, never run on the unit.** Labels:
[read] = read in source, [built] = shown by a build or an offline run,
[inferred] = reasoning, not checked.

## What was built

| Piece | File |
| --- | --- |
| Kernel: `ARKFB_SET_FB_DMABUF` / `ARKFB_GET_FB_DMABUF` in the ARK LCD driver | `patches/0010-ark1668-lcdfb-dmabuf-import.patch` (applied by `inner.sh` after `0001`, same `git apply` loop) |
| Kconfig: `FB_ARK1668LCD` selects `DMA_SHARED_BUFFER` (already `=y` through V4L2, so no config change) | `inner.sh` |
| Test tool: `h264sl-test --show /dev/fb4 [--fps 30]` | `tools/h264sl-test.c`, now built by `inner.sh` into `build/k612/tools/h264sl-test` (static armhf, 400 KB) |
| Unit command (definition only, never run): `hantro-show-612` | `kernel-boot/unit.sh` |
| Checks: config, patch present, six symbols, ioctl numbers equal in driver header and tool, tool is static ARM | `verify.sh` (last 9 checks) |

Build result [built]: `verify.txt` ends with `VERIFIED`; `zImage-spike`
sha256 `bf1aeb5fac04fb0e2d431c64372d060a0518d6aa1d5c600f6015fb77fef3eb2d`,
4,255,097 bytes, identical over two consecutive builds (as is
`tools/h264sl-test`, sha256 `a45e7b27…45f8e`). `zImage-spike` grows
by 824 bytes (4,254,273 → 4,255,097; 60,793 bytes over 4 MiB, still far under
kboot's 7 MiB limit). New symbols in `System.map`: `ark1668_dmabuf_{done_seq,
drop,frame,latched,put,shutdown,work}`, `ark1668_lcdfb_{open,release}`. The
driver files compile without new warnings (only the vendor file's existing
"no previous prototype" ones). `h264sl-test -p -t clip.h264` output is
byte-identical to the previous version (CRC/parse path unchanged) [built].

### ABI

```c
struct ark_fb_dmabuf {          /* 24 bytes */
	__s32 fd;               /* dmabuf; -1 = hide layer, drop held buffers */
	__u32 y_offset;
	__u32 cb_offset;        /* 0 = ADDR2 not written */
	__u32 cr_offset;        /* 0 = ADDR3 not written */
	__u32 seq;              /* out: this buffer's sequence number */
	__u32 done_seq;         /* out: layer no longer reads its buffers with seq <= this */
};
#define ARKFB_SET_FB_DMABUF _IOWR('O', 64, struct ark_fb_dmabuf)  /* 0xc0184f40 */
#define ARKFB_GET_FB_DMABUF _IOR('O', 65, struct ark_fb_dmabuf)   /* 0x80184f41 */
```

Video layers only (`fb3`, `fb4`; `-EINVAL` on OSD layers). The layer must
already have a source size (`ARKFB_INIT_VIDEO_DISPLAY`), otherwise `-EINVAL`.

What `SET` does (`ark1668_dmabuf_set`, funcs.c): `dma_buf_get` →
`dma_buf_attach(LCDC device)` → `dma_buf_map_attachment_unlocked(DMA_TO_DEVICE)`;
walks every DMA segment and requires them to be back-to-back (one contiguous
chunk); requires base ≠ 0 (0 means "nothing queued" to the interrupt), end ≤
4 GiB, `dma_to_phys(dev, base) == base` (the controller sees CPU physical
addresses: no IOMMU, no DMA offset), and `pfn_valid` on first and last page
(RAM); requires `y_offset + w·h` and each non-zero `cb/cr_offset + w·h/4` to
fit (a lower bound valid for any layer format). It then queues
`y = base + y_offset`, `cb`, `cr` into `render_addr[layer]`, the same slot
`ARKFB_SET_FB_ADDR` uses, so the existing frame interrupt programs exactly
the registers `ARKFB_SET_FB_ADDR` programs (`ark1668_lcdc_set_video_addr`:
`VIDEO2_ADDR1/2/3` for fb4).

vb2-dma-contig maps importer attachments with `DMA_ATTR_SKIP_CPU_SYNC`
(`videobuf2-dma-contig.c:404-405` [read]), so each `SET` costs no cache
maintenance; it does cost one `kzalloc`, one attachment (which copies the
exporter's sg table) and a one-entry map per frame [inferred: cheap; not
measured].

## Do address writes latch at vsync or immediately?

Line numbers below are in the driver as the image built it **before** 0010
(Limcet `fee2b89e` + k419 0002–0004 + k612 0001; reproduce with the
`git show`/`git apply` lines of `inner.sh`).

1. `ARKFB_SET_FB_ADDR` does **not** write registers: it copies the addresses
   into `sinfo->render_addr[layer]` (`ark1668_lcdc_funcs.c:1715-1769`, copy
   at 1760-1767; the comment there records that an earlier direct write tore
   on hardware) [read].
2. The frame interrupt writes them: `ark1668_lcdfb_interrupt`
   (`ark1668_lcdfb.c:691-721`) on `ARK1668_LCDC_INT_LCD_FRAME` calls
   `ark1668_lcdc_set_video_addr` for every non-zero `render_addr` and clears
   it (703-713), then wakes `vsync_waitq` (715-716), which is what
   `ARKFB_WAITFORVSYNC` waits on (`ark1668_lcdc_wait_for_vsync`,
   funcs.c:1174-1195) [read].
3. Interrupt position: `set_par` writes `CONTROL = (6<<23)|(1<<0)` plus
   `(3<<21)` when VFP ≠ 0, with the vendor comment "set interrupt at the start
   of the front porch" (`ark1668_lcdfb.c:420-444`); VFP is 5 lines in the
   device tree, and only the frame interrupt is enabled (611) [read: code and
   vendor comment; the bit meaning itself is not documented anywhere we have].
4. The video layer's own double-buffer mode is off: `VIDEO2_CTL` bit 20 = 0
   ("double buffer mode disable"), bit 19 = 0 ("use addr group 0")
   (`ark1668_lcdc_funcs.c:253-275`) [read]. So there is no second address
   group that could delay a switch by another frame.
5. Whether `VIDEOx_ADDRn` themselves are shadowed (take effect at the next
   frame start) or act immediately is **not known**: no register manual, and
   no driver code distinguishes the two. `ARKFB_GET_FB_ADDR` reads the
   registers back, which the vendor userspace used as a "did it latch" poll
   (common.h comment at the `ARKFB_SET_FB_ADDR` macro) [read], weak evidence
   for shadowing [inferred].

Finding: in this driver, **the software latch is the frame interrupt**; a
queued address reaches the hardware only in that interrupt, which by the
vendor comment fires at the start of the vertical front porch, i.e. in
blanking. Confidence: high that writes happen only in the interrupt [read];
medium that the interrupt is at the front porch [vendor comment]; unknown
whether the registers are shadowed. The 30 fps tear-free vendor-decoder run on
6.12 through this path (README, "Video layer") is consistent with either.

### Lifetime rule chosen, and why it is safe either way

Each held buffer is `pending` (in `render_addr`, never written), `scan`
(written by the interrupt) or `retired` (replaced/hidden, stamped
`frames + 1`); it is released by a work item once the frame counter has passed
its stamp. `frames` counts frame interrupts.

- Replaced by the interrupt (new address written at interrupt k): released
  after interrupt k+1. Between two frame interrupts lies exactly one frame
  boundary. If the registers act immediately and interrupt k was in blanking,
  the old buffer stopped being read at once; if k was late (> ~0.47 ms, the
  14 blanking lines at 33.7 µs), frame k+1 is torn but finishes before
  interrupt k+1. If the registers are shadowed, frame k+1 may read the old
  buffer entirely, again finishing before interrupt k+1. Released after k+1
  is safe in all of these [inferred from the above, not measured].
- Replaced before any interrupt wrote it: released at once (the hardware never
  saw the address) [read: own code].
- Hide, `fd -1`, last close (process context; position of the write relative
  to the latch point unknown, and whether the enable bit is shadowed is
  unknown too): the layer is disabled, the shown buffer released after the
  **second** following interrupt.
- Driver removal (unreachable in practice: built in, `suppress_bind_attrs`):
  layers hidden, 70 ms (> 4 frames at 60 Hz) with the clock and interrupt
  still running, then everything released.

Release (unmap, detach, `dma_buf_put`) can sleep (dma-resv lock), so it runs
in `dmabuf_work`, never in the interrupt. The interrupt now holds a new
`dmabuf_lock` around its `render_addr` loop; the new ioctl takes the same lock
with interrupts off. (The vendor `sinfo->lock` used by the raw ioctls is never
`spin_lock_init`ed; harmless on this UP non-debug build, left alone.)

**Holding the dmabuf does not stop the decoder rewriting it.** The kernel
reference only keeps the memory allocated. That is why `done_seq` exists:
userspace must not give a buffer back to V4L2 (`QBUF`) until `done_seq` ≥ the
seq it got for that buffer.

Fixed costs: one frame of latency in the release, so up to three capture
buffers can be tied up by the display at once (pending + scan + retired)
[inferred].

## Test tool

`h264sl-test --show /dev/fb4 --fps 30 -q 2 clip.h264`:

- exports every capture buffer once (`VIDIOC_EXPBUF`, `O_RDONLY|O_CLOEXEC`);
- on the first picture: `ARKFB_GET_LAYER_ID` (≥ 3), `ARKFB_INIT_VIDEO_DISPLAY`
  format `0x11`, W×H, like `k419/tools/h264test.c:233-244`; then `SET`, two
  `ARKFB_WAITFORVSYNC`, `ARKFB_SHOW_WINDOW` (h264test waits 40 ms there);
- picture i is set at `t0 + i/fps` (absolute `clock_nanosleep`); Y at 0, CbCr
  at `bytesperline × capture height` (921,600 for the clip); refuses a stride
  ≠ width (the layer has no stride register in this driver);
- a capture buffer is chosen for the next decode only if it is not queued, not
  in the DPB and not held by the display (`seq > done_seq`); if none, it
  completes a picture in flight or waits one vsync and asks `GET` again;
- prints, instead of CRCs: pictures shown, wall time, fps, pictures more than
  a frame late, waits for a display-held buffer, and how many pictures were
  shown while still DPB references (expected: most, with refs 3);
- at the end: 1 s hold, `ARKFB_HIDE_WINDOW` (drops held buffers in the
  kernel), polls `done_seq` for up to 10 vsyncs, closes the dmabufs.

Without `--show` the tool is unchanged (CRC mode).

## Assumptions not proven offline

1. DMA address = physical address for the LCD controller (no `dma-ranges`, no
   IOMMU driver); the patch checks this at run time with `dma_to_phys`.
2. vb2-dma-contig hands the importer a single contiguous segment for a CMA
   buffer; checked at run time (contiguity walk).
3. The frame interrupt fires once per frame in blanking (vendor comment), and
   the video address registers take effect no later than the frame after the
   write. The release rule tolerates either shadowed or immediate registers,
   but not a hidden extra delay of more than one frame.
4. Clearing the enable bit stops the layer reading within two frames.
5. The NV12 offsets of hantro's buffer equal what `ARKFB_INIT_VIDEO_DISPLAY`
   format `0x11` expects (Y stride = width, CbCr at width × height); same
   layout as the vendor path that ran [inferred from hantro-mainline.md §4].
6. No alignment rule for the address registers beyond what page-aligned CMA
   buffers give; not enforced.
7. `pfn_valid` on the CMA range is true (CMA is ordinary RAM with struct
   pages) [inferred].
8. `fb_open`/`fb_release` are called for fb3/fb4 even though those `fb_info`s
   are copies of fb0's (they share `fbops`, so yes [read: probe 1357-1385,
   `fb_chrdev.c` `fb_open`/`fb_release`]).

## On-unit test procedure (cheapest first)

Each step needs its own go-ahead. **[S]** = changes unit state.

0. Offline (done): `sh kernel-boot/k612/build.sh` → `VERIFIED`.
1. **[S]** Jump to this image (`jump-612 --confirm` with `FB=`, `WIFI_COUNTRY=`).
2. **[S]** `unit.sh lcd-612`. Check `dmesg` for no new warnings.
3. **[S]** `unit.sh hantro-612`.
4. Read-only sanity (by hand over SSH): `cat /proc/interrupts | grep -i lcd`
   twice a second apart (~60 per second).
5. **[S]** Regression first: `H264_SHOW=1 unit.sh h264-test-612` needs the
   vendor decoder (rmmod hantro first) — optional; it exercises the raw
   `ARKFB_SET_FB_ADDR` path that now runs under `dmabuf_lock`.
6. **[S]** `unit.sh hantro-show-612`. Expect `shown 300 pictures … (30.0 fps …)`,
   `0 late` or a few, status 0, no "still holds seq" line, no `Oops`/`WARNING`
   in dmesg, `CmaFree` back to its starting value. Look at the screen:
   correct colours, no tearing, no stale/flashing frames.
7. **[S]** Stress the lifetime: `-c 4 -q 2` (forces display-held waits; expect
   `waits > 0` and no corruption), `--fps 60`, then kill the tool mid-run
   (`kill -9`): the layer must go dark (last-close drop) and CMA be returned.
8. **[S]** Hide/show race: run step 6 twice back to back; then once with the
   LIVI UI running instead of the `dd` loop (alpha composition).

## Most likely to be wrong on first contact (ranked)

1. **Layer stays dark** while the tool reports success: OSD1 alpha/colour key
   not transparent (the `dd` loop races the console), or `INIT_VIDEO_DISPLAY`
   before `SHOW` not enough on a fresh boot. Compare with `H264_SHOW=1`.
2. **`SET` returns `-EINVAL`**: one of the run-time checks fails (non-
   contiguous segments, `dma_to_phys` offset, `pfn_valid`). Enable the
   `dev_dbg` lines (`echo 'file ark1668_lcdc_funcs.c +p' >
   /sys/kernel/debug/dynamic_debug/control`) to see which.
3. **Occasional flash of an older or half-decoded picture**: the release is
   one frame too early (registers latch later than assumed) or hantro still
   writes a buffer the tool considers free. Retry with the release stamped two
   frames out to tell the two apart.
4. **Decoder stalls** (`no free buffer`): with refs 3, depth 2 and up to three
   display-held buffers, `-c 10` should suffice; raise `-c`.
5. **Kernel warning in `dma_buf_map_attachment_unlocked`** about the
   reservation lock or direction: vb2's attach/map path called from the fb
   ioctl context; read the backtrace.
6. **Frame pacing drift** (fps < 30, `late` > 0): the single A5 busy; compare
   with `-n` and no `--show`.

## LIVI side (design only, not implemented)

LIVI's pipeline is `appsrc ! parser ! queue ! <decoder> ! queue
max-size-buffers=2 leaky=downstream ! <presink><sink>`, the sink being
`waylandsink` unless `sink_override` names another element
(`livi-video/src/codec.rs:126-139, 165-179`) [read]; for `v4l2slh264dec`
there is no `videoconvert` (`presink`, 141-155) [read].

- **Sink.** Use `sink_override = "appsink"` (prototype) with caps
  `video/x-raw,format=NV12` (and, for GStreamer ≥ 1.24, also accept
  `video/x-raw(memory:DMABuf),format=DMA_DRM,drm-format=NV12` if the decoder
  offers it), `sync=true` so the appsink's clock pacing replaces the tool's
  `clock_nanosleep`, `max-buffers=1 drop=true`. The `leaky=downstream` queue
  stays. A proper `arkvideosink` (`GstVideoSink` subclass in Rust) can come
  later with the same core.
- **fd and offsets.** For each sample: the buffer's first memory;
  `gst_is_dmabuf_memory()` → `gst_dmabuf_memory_get_fd()` (do not close it,
  GStreamer owns it); the memory's offset (`gst_memory_get_sizes`) plus
  `GstVideoMeta` `offset[0]`/`offset[1]` and `stride[0]` (or, without a meta,
  the default `GstVideoInfo` NV12 layout, equal to hantro's for 1280×480).
  Require `stride[0] == width`, else fall back (copy path or refuse). Call
  `ARKFB_SET_FB_DMABUF{fd, y_off, uv_off, 0}`.
- **Lifetime in LIVI.** Keep the `GstSample`/`GstBuffer` together with the
  returned `seq` in a small ring; after each `SET` (and on a timer while
  paused) drop every held buffer whose `seq <= done_seq` — that unref returns
  it to v4l2codecs' pool. Never drop the buffer currently returned as
  newest. v4l2codecs' CAPTURE pool must cover DPB + leaky queue (2) + up to 3
  display-held; check with `GST_DEBUG=v4l2codecs*:6` and raise its minimum if
  it stalls.
- **First frame / stop.** `ARKFB_INIT_VIDEO_DISPLAY` (format `0x11`, stream
  size) on caps negotiation, `SHOW` after the first `SET` and two vsyncs;
  on EOS/stop/caps change: `SET fd=-1` (hides and releases), then drop the
  ring after `done_seq` catches up (or simply after the `fd -1` call returns
  plus two `WAITFORVSYNC`).
- **Coexistence with the Slint UI on fb0.** The video layer sits below OSD1
  (layer priorities kept from the firmware, `MODE_LCD_REG0/1`, README §4).
  Video is visible where OSD1 pixels are transparent: alpha 0 with
  per-pixel alpha, or the colour key (OSD1 colour key = black, YCbCr
  0x10/0x80/0x80, enabled unconditionally in `set_par`,
  `ark1668_lcdfb.c:587-588`) [read]. So the Slint CarPlay screen must paint
  the video rectangle with fully transparent (alpha 0, RGB 0) pixels and keep
  its overlays (status bar, buttons) opaque; true black UI pixels elsewhere
  will also turn into holes while the colour key is on — use near-black
  (e.g. RGB 1,1,1) for black UI. The console must be detached from fb0
  (`livi-612` already unbinds the vtcon) so nothing redraws over the hole; the
  `dd` loop is only for tests. Both processes open different fbs (UI fb0,
  video fb4), so no master/ownership conflict; the video fd must stay open
  while video plays (last close hides the layer).
