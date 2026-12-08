# LIVI video on the ARK video layer: the `arkfb` sink

Date 2026-11-22. Offline only: nothing here touched the unit, and nothing in
this note describes behaviour on hardware. Fork `.local/mrlivi`, branch
`codex/mrlivi-p2000` at `d98cd39a`; the change is a patch, not a commit
(guarded fork). Paths are relative to the fork's `native/crates/` unless stated.

Labels: **[R]** read in the named source or binary; **[B]** shown by a build,
a test run or an inspected artifact in this session; **[I]** inferred, only
the unit can settle it.

## 0. Summary

| Item | State |
| --- | --- |
| Patch | `scratchpad/mrlivi-sink.patch` against `d98cd39a`, 14 files, +2187/-4; applies with `git apply --index` on a clean checkout, and the result is identical to the build tree [B] |
| Selector | `LIVI_GST_SINK=arkfb` (the existing variable); layer device `LIVI_ARKFB_DEVICE`, default `/dev/fb4` |
| Cargo feature | `arkfb-sink` on `livi-video-player`, forwarded by `livi-gst-host/arkfb-sink`; `build.sh app` turns it on. With the feature off nothing changes: `arkfb` is passed through as an element name as before [B: both feature states build and test] |
| Caps | `video/x-raw(memory:DMABuf),format=DMA_DRM,drm-format=NV12` preferred, `video/x-raw,format=NV12` second; GstVideoMeta proposed in the allocation query (section 3) |
| Timing | `sync=false`, same as every LIVI video sink (`force_sinks_realtime`); pictures go to the layer when they come out of the decoder [R] |
| Tests | 28 new in `openp2000-arkfb`, 6 new + 8 existing in `livi-video-player` (feature on), 2 in the smoke example; existing `livi-video` 48, `livi-gst-host` 99 (feature off and on): all pass on the aarch64 host in `mrlivi-builder:0.1` [B] |
| Build | see section 6 |
| Smoke | `arkfb_smoke /tmp/clip.h264 --fps 30` inside the chroot (section 7) |

## 1. Where it plugs in

- `livi-video-player/src/lib.rs` (shared upstream file, +20 lines, all
  `#[cfg(feature = "arkfb-sink")]` except one helper): the sink variable is
  read through a new `sink_override()`, which with the feature turns `arkfb`
  into `appsink max-buffers=1 drop=true enable-last-sample=false
  emit-signals=false`; `sink_chain` (`livi-video/src/codec.rs:126-139`,
  unchanged) appends `name=sink sync=false` as for any override [R][B: test
  `the_selector_rewrites_only_arkfb`]. `Player::new` calls `arkfb::attach`
  right after the pipeline is parsed; `Player` gets one `arkfb` field
  (declared last, so it drops after the pipeline); `Player::stop` calls
  `ArkFb::stop` after `set_state(Null)`.
- `livi-video-player/src/arkfb.rs` (new): GStreamer glue.
- `openp2000-arkfb` (new crate, libc only, no GStreamer): ABI, caps/layout
  rules, hold queue, display state machine (`Presenter`, generic over a
  `Device` trait), the real `/dev/fbN` device.
- `livi-video-player/examples/arkfb_smoke.rs` (new): video path without a phone.
- `livi-gst-host/Cargo.toml`, `livi-video-player/Cargo.toml`, `Cargo.lock`,
  `platform/p2000/build.sh`: feature wiring.

`livi-gst-host` itself is not edited: it creates planes through
`Player::new(codec, 0, codec_data)` (`livi-gst-host/src/gst.rs:122-125`) [R].
`url_player.rs` (HLS) also reads `LIVI_GST_SINK` and is not covered; HLS is off
in the p2000 profile [R].

## 2. Per-sample path (`arkfb.rs::handle`)

1. Caps of the sample, compared with the last ones. New caps: parsed
   (section 3); accepted → `Presenter::set_geometry` (a different size hides
   the layer, gives every held picture back and re-initialises on the next
   frame); refused → logged once, layer hidden, frames dropped.
2. The buffer must have exactly one memory (both planes in one dmabuf, which
   is what the kernel's contiguity check needs anyway), and that memory must
   be dmabuf: `gst_is_dmabuf_memory` / `gst_dmabuf_memory_get_fd` from
   `libgstallocators-1.0` through FFI, because `gstreamer-allocators` is not in
   the offline crate cache [B: cache listing]. The fd belongs to GStreamer and
   is never closed by the sink.
3. Plane offsets: `GstVideoMeta` `offset[0..1]`/`stride[0..1]`, or the caps'
   default `GstVideoInfo` layout without a meta; each plus the memory's own
   offset (`gst_memory_get_sizes`). Rules (`openp2000-arkfb/src/format.rs`):
   both strides equal the width, else refused with *"plane N stride is S bytes
   for width W; the ARK video layer has no stride setting, refusing"*; chroma
   after luma, no overlap; `cb + w·h/2 <= maxsize` (the hantro trailer after
   the planes is fine); offsets fit 32 bits.
4. `Presenter::present(fd, planes, sample)`: on the first frame of a geometry,
   `ARKFB_INIT_VIDEO_DISPLAY` (format 0x11, `win` = stream size, `x`/`y`
   centred, section 5), then `SET`, two `WAITFORVSYNC`, `SHOW_WINDOW` — the
   `h264sl-test --show` sequence (`tools/h264sl-test.c:440-484`) [R][B: test
   `first_picture_follows_the_c_tool_sequence`]; afterwards one `SET` per
   picture.

## 3. Caps decision

**Chosen:** appsink caps
`video/x-raw(memory:DMABuf),format=DMA_DRM,drm-format=NV12; video/x-raw,format=NV12`,
and the appsink answers the allocation query (`propose_allocation` callback,
GStreamer ≥ 1.24 API, `gstreamer-app 0.25` feature `v1_24`) with
`GstVideoMeta` plus a pool entry of `LIVI_ARKFB_EXTRA_BUFFERS` (default 4)
minimum buffers.

Evidence, from the stick root's own `libgstv4l2codecs.so` (1.26.2) [R: `strings`]:

- Source template: `video/x-raw(memory:DMABuf), format=DMA_DRM, ...;
  video/x-raw, format={ ..., NV12_4L4, NV12, I420 }`. Both forms are offered.
- `"DMABuf caps negotiated without the mandatory support of VideoMeta"`: on
  the DMA_DRM path the decoder requires downstream to accept `GstVideoMeta`.
- `"GstVideoMeta support required, copying frames."` and
  `gst_v4l2_codec_h264_dec_copy_output_buffer`: on the plain path, without a
  VideoMeta in the allocation answer, the decoder copies pictures into new
  (system-memory) buffers whenever the layout differs from the default —
  which would lose the dmabuf.
- `gst_dmabuf_allocator_get_type` is imported: the decoder's buffers are
  dmabuf memories [R]; that they are dmabuf on the plain path too is [I]
  (consistent with v4l2codecs exporting its CAPTURE buffers, not checked in
  source).
- A plain appsink does not propose VideoMeta (basesink's default
  `propose_allocation` answers nothing) [I: from GStreamer's design, not read
  in this tree], hence the callback.

Why DMA_DRM first: with it the decoder can never silently copy (DMA_DRM
memory cannot be repacked into system memory), and `drm-format=NV12` without a
modifier means linear NV12, the only layout the layer reads. Plain NV12 stays
as a fallback in case this decoder/driver pair does not offer DMA_DRM; with the
VideoMeta answer it is still zero-copy, and if a copy ever happens the sink
sees non-dmabuf memory and refuses with a log line instead of showing garbage.
Accepted `drm-format`: `NV12` or `NV12:0x0…0`; any other modifier (e.g.
NV12_4L4 tiled) is refused [B: tests].

What the decoder actually negotiates on the unit is not known offline [I]:
the sink prints it (`[arkfb] stream 1280x480 NV12 (DMA_DRM caps|plain caps)`),
and `livi-video-player` already logs `[gst_video] decoded format=...` from its
decoder probe.

The extra-buffers pool entry assumes v4l2codecs adds downstream's minimum to
its CAPTURE pool size [I]; if it does not, see risk 4.

## 4. Buffer lifetime

Kernel contract (patch 0010) [R]: `SET` returns `seq` for the new buffer and
`done_seq`; the layer no longer reads any buffer with `seq <= done_seq`.
Holding the dmabuf in the kernel does not stop the decoder rewriting it, so the
`GstSample` (which keeps the decoder's buffer out of its pool) must live until
`done_seq >= seq`.

- `HoldQueue<T>` keeps `(seq, sample)`; after each `SET` every entry with
  `seq <= done_seq` is dropped, which returns its buffer to v4l2codecs' pool.
  The entry just queued is never released by the `done_seq` returned with it
  (the kernel reports at most `seq - 1`) [B: tests].
- Steady state: up to three held (pending, scanned, retired), as the kernel
  note predicts [I]; `Stats::max_held` is logged at close.
- Between frames (paused stream, after a flush) a reaper thread asks
  `ARKFB_GET_FB_DMABUF` every 100 ms and releases what is done, so a decoder
  waiting for a buffer is not blocked by pictures the layer already left.
- Stop / EOS / caps change / failure: `SET fd=-1` (hides the layer and drops
  the kernel's references), then up to ten `WAITFORVSYNC` + `GET` until every
  held seq is done, then everything is dropped (logged if the layer still
  claimed some) — the `show_finish` rule of the C tool [B: tests].
- `Player::stop`: pipeline to Null first (no streaming thread can show a new
  picture after the hide), then hide and release; `Player` drop: the same via
  `ArkFb`'s drop, which also closes the fb device (last close hides too) and
  frees the one-owner flag. Releasing samples after Null is memory-safe: vb2
  keeps exported memory alive while a dmabuf reference exists [I].
- One owner per process: a second `Player` while the first holds the layer
  gets a presenter without a device and drops its frames (logged).
- `seq` is a 32-bit counter in the kernel; wrap after 2^32 pictures (~4.5
  years at 30 fps) is not handled on either side.

Failure paths: every device error (`INIT`, `SET`, `SHOW`) is logged once
(`[arkfb] ARKFB_SET_FB_DMABUF: <errno>; hiding the layer and dropping frames
until the stream changes`), the layer is hidden, frames are dropped; new caps
retry once. Open failure / not a video layer: logged, frames dropped. No
`unwrap` on device or GStreamer results in the sample path; the mutex is
poison-tolerant [B: tests for set/init failure, no device, no caps].

## 5. Position and scaling

`ARKFB_INIT_VIDEO_DISPLAY` programs layer position from `init.x`/`init.y`
and source = window = layer size from `win_width`/`win_height`, scaler
bypassed (1:1) [R: Limcet `ark1668_lcdc_funcs.c` at `fee2b89e`, lines
1584-1589, read from the `p2000-k419-src` volume]. So centring a smaller
stream is just `x = (screen_w - w)/2` (rounded down to even, a precaution
[I]), `y = (screen_h - h)/2`; the screen size comes from `FBIOGET_VSCREENINFO`
on the video fb (its `fb_info` is a copy of fb0's [R: dmabuf note §8]), or
(0, 0) if unknown. A stream larger than the screen is refused (the layer does
not scale on this path). CarPlay negotiated at 1280x480 gives (0, 0) [B: tests].
Scaling would need `ARKFB_SET_WINDOW_SCALER`; not used.

## 6. Build [B]

`OPENP2000_SOURCE=<scratch clone> OPENP2000_P2000_REPO=<repo> OPENP2000_STICK_ROOT=kernel-boot/build/k612/rootfs/p2000-root.sqsh sh platform/p2000/build.sh app`
(container `mrlivi-builder:0.1`, offline, `--network none`).

Stick root image sha256 `c1024211…40b9cbb` (the current
`p2000-root.sqsh`); it now contains the real `libgstcontroller-1.0.so.0`, so
`app-sysroot.sh` linked the real library and wrote no `STUBS` file.
Artifacts (copied to `scratchpad/arkfb-artifacts/`; the shared
`.local/mrlivi-build/artifacts/openp2000-app/` was restored to its previous
contents afterwards):

| File | Bytes | sha256 |
| --- | --- | --- |
| `livi-gst-host` (feature `arkfb-sink`) | 986,432 | `d8dd1bfb1dadb9e064444f31e71d204d2622c137ac762034379aa48b427c04f4` |
| `arkfb_smoke` | 527,608 | `da60bf3043d956ceb6342900369735396e317cabfccaec3247a044b519f9e0d3` |
| `livi-core` (unchanged) | 9,335,284 | `44df58eb840f77938665d8147434cd8f15353061e48bedcaf2e3491058ee7ef4` |
| `livi-helperd` (unchanged) | 5,861,656 | `3b4acb1cef2ab253060d38c3bdffdd09d8fd34de914e140c4bb2019ff105fe77` |

`livi-core` and `livi-helperd` match the hashes in `livi-services-build.md`
byte for byte (the build is reproducible). `livi-gst-host` grows from 920,896 bytes
(+65,536).

`readelf -d` NEEDED, checked against the stick root's
`/usr/lib/arm-linux-gnueabihf`, all present:

- `livi-gst-host`: `libgstallocators-1.0.so.0` (**new**), `libgstvideo-1.0.so.0`
  (**new**), `libgstbase`, `libgstreamer`, `libgobject`, `libglib`,
  `libgstcontroller`, `libgstaudio`, `libgstapp`, `libgio`, `libgcc_s`, `libm`, `libc`.
- `arkfb_smoke`: the same without `libgstcontroller`/`libgstaudio`/`libm`.

No library missing from the image. Both: interpreter `/lib/ld-linux-armhf.so.3`,
`Tag_CPU_name 7-A`, VFPv4, hard-float, highest symbol version `GLIBC_2.34`.
The plugins the path needs (`app`, `v4l2codecs`, `videoparsersbad`,
`coreelements`) are in the image.

Under `qemu-arm-static` through the stick root's loader and libraries (host,
not unit): `arkfb_smoke` starts, initialises GStreamer and exits with
`[gst_video] no decoder registered for h264` (no media device on the host,
expected); `livi-gst-host --probe` prints all codecs `false`, as before.

## 7. Smoke command (video path alone, no phone)

`arkfb_smoke` pushes the clip's access units, one per 1/fps, through the same
`Player` CarPlay uses (`appsrc is-live do-timestamp ! h264parse ! queue !
v4l2slh264dec ! queue leaky ! appsink` → layer). It sets `LIVI_GST_SINK=arkfb`
when unset, holds the last picture `--hold-ms` (default 1000) and then stops
the player (hide + release). Inside the chroot:

    LIVI_GST_SINK=arkfb LIVI_ARKFB_DEVICE=/dev/fb4 /tmp/arkfb_smoke /tmp/clip.h264 --fps 30

Expected log lines (from the code, not observed): `[gst_video] window=0x0
codec=h264 decoder=v4l2slh264dec (hw) | ... appsink ... name=sink sync=false`,
`[arkfb] /dev/fb4 is layer 4, screen 1280x480`, `[gst_video] decoded
format=... 1280x480 mem=...`, `[arkfb] stream 1280x480 NV12 (...)`,
`[arkfb] layer 1280x480 at (0, 0)`, `arkfb_smoke: pushed 300 access units in
~10.0 s`, `[arkfb] closed: N shown, M dropped, at most K held by the layer`.
N < 300 is possible by design: the leaky queue drops pictures the sink cannot
take in time.

## 8. On-unit steps, cheapest first

None run. **[S]** = changes unit state (each needs its own go-ahead). Same
preconditions as `unit.sh hantro-show-612`: 6.12 image with patch 0010,
`lcd-612` done, `hantro-612` loaded, stick root mounted, no `openp2000-ui` on fb0.

1. Read-only: `p2000-root ls -l /dev/fb4 /dev/video* /dev/media*` (the
   devices must be visible inside the chroot) and `p2000-root ls
   /usr/lib/arm-linux-gnueabihf/libgstallocators-1.0.so.0`.
2. **[S]** Copy `arkfb_smoke`, `livi-gst-host` and `clip.h264` to
   `/newroot/tmp` (RAM overlay), check sha256 read-back (as `hantro-test-612`
   does), `chmod 755`.
3. Read-only: `p2000-root /tmp/livi-gst-host --probe` → `"h264":{"hw":true,...}`;
   `p2000-root ldd /tmp/arkfb_smoke` resolves everything.
4. **[S]** Decode without display, to separate decoder from layer problems:
   `p2000-root env LIVI_GST_SINK=fakesink /tmp/arkfb_smoke /tmp/clip.h264`
   (no `[arkfb]` lines; `[gst_video] decoded ...` shows the negotiated caps
   for a fakesink, which accepts anything, so it may differ from step 5).
5. **[S]** The smoke command of section 7, with the `dd` loop clearing fb0
   once a second while it runs (as in `hantro-show-612`), `dmesg -n 1` during
   the run. Read the log, `dmesg | grep -iE 'lcdfb|dmabuf|hantro|Oops|WARNING'`,
   `CmaFree` before and after (should return to its start). Look at the
   screen: right colours, no tearing, no stale or flashing pictures, layer
   dark after the run.
6. **[S]** Lifetime stress: `--fps 60`; `LIVI_ARKFB_EXTRA_BUFFERS=0` (expect
   decoder stalls or `waits` to show whether the pool entry matters); `kill -9`
   mid-run (layer must go dark through last close, CMA returned).
7. **[S]** With `GST_DEBUG=v4l2codecs*:5,appsink:5`: confirm DMA_DRM vs
   plain negotiation and the CAPTURE pool size.
8. **[S][OWNER]** Only then CarPlay: `livi-core` with `LIVI_GST_SINK=arkfb`
   (gst-host inherits the environment; `livi-gst-host` from this build).

## 9. Most likely to be wrong on first contact (ranked, [I])

1. **Layer stays dark although frames are "shown"**: OSD1 not transparent
   over the video (console redraws, no `dd` loop), as for the C tool. Compare
   with `unit.sh hantro-show-612` on the same boot.
2. **Not-negotiated / no picture**: v4l2codecs refuses both caps forms for
   this driver (e.g. offers only DMA_DRM with a modifier string the parser
   does not accept, or picks a format other than NV12). The `[arkfb] refusing
   <caps>` line names it; fix the accepted set rather than adding a converter.
3. **"buffer memory is not a dmabuf"**: the decoder copied on the plain path
   because the allocation answer did not reach it (queue between decoder and
   sink, query ordering). Check with `GST_DEBUG=v4l2codecs*:5` for "copying
   frames".
4. **Decoder stalls after a few frames** (`[gst_video]` silent, `shown` small):
   CAPTURE pool too small for DPB + leaky queue (2) + up to 3 display-held;
   the pool entry may not be honoured. Raise `LIVI_ARKFB_EXTRA_BUFFERS`; if
   ignored, the decoder's pool minimum needs another lever.
5. **`SET` returns EINVAL**: a run-time check in patch 0010 (contiguity,
   `dma_to_phys`, size) fails for GStreamer's buffers although it passed for
   h264sl-test's — e.g. a memory offset that is not 0, or a buffer size the
   lower-bound check rejects. Enable the driver's `dev_dbg` as in the dmabuf
   note.
6. **Stride ≠ width refusal**: v4l2codecs/hantro pad lines for some size;
   1280 should not be padded (h264sl-test saw `bytesperline == 1280`).
7. **Pacing**: `sync=false` shows pictures as decoded; with the smoke's
   push-paced input that is ~30 fps, but jitter is not smoothed (by design,
   matching LIVI's low-latency CarPlay path).

## 10. Open questions

- Does v4l2codecs 1.26 add the downstream pool minimum to its CAPTURE
  allocation (section 3)? Not readable offline without the source.
- Whether `drm-format` for hantro NV12 is exactly `NV12` (linear, no suffix).
- Whether `/dev/fb4` and the media nodes are bind-mounted into the chroot by
  `p2000-root` (the decode test used the media nodes, so likely [I]).
- A proper `GstVideoSink` element (`arkvideosink`) could replace the appsink
  later with the same `openp2000-arkfb` core; not needed for the first test.
- The Slint UI must leave a transparent hole over the video on fb0 (dmabuf
  note, "Coexistence"); not part of this change.
