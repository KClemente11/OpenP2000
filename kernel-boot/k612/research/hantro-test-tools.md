# Hantro mainline decode test tools

Tooling for step "CRC against the vendor-interface reference" in
`hantro-mainline.md` section 6. Reference: `kernel-boot/build/k419/h264/clip.h264`
(300 frames, 1280x480, Baseline, no B-frames) and `clip.crc`
(`crc N XXXXXXXX`, zlib CRC-32 of each tightly packed NV12 picture).

## Tools

- `kernel-boot/k612/tools/nv12crc.c`: libc-only C. Reads raw NV12 from stdin
  (default 1280 480; `nv12crc W H`), handles short pipe reads, prints
  `crc N XXXXXXXX` per complete frame on stdout and a summary
  (frames, bytes, trailing partial bytes) on stderr. `--stride S
  --sliceheight H2` reads padded buffers (frame = S*H2*3/2, chroma at S*H2)
  and crops to W x H before hashing. Build, static ARM:
  `docker run --rm -v $PWD/kernel-boot:/w p2000-k419:0.3 arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror /w/k612/tools/nv12crc.c -o /w/build/k612/tools/nv12crc`
  (output 460 KB, ELF 32-bit ARM EABI5, static, not stripped).
- `kernel-boot/k612/tools/hantro-decode-test.sh IN.h264 OUT.crc [nv12crc]`: POSIX
  sh, run inside the stick root. Finds the `hantro-vpu` video node by driver
  name (`v4l2-ctl --info`) and the media node via sysfs, prints
  `--all`, `--list-formats-out`, `--list-formats`, checks for an `S264`
  output format and for `gst-inspect-1.0 v4l2slh264dec`, then runs

      gst-launch-1.0 -q filesrc location=IN ! h264parse ! v4l2slh264dec ! videoconvert \
        ! video/x-raw,format=NV12,width=1280,height=480 ! fdsink fd=3   3> FIFO

  with `nv12crc < FIFO > OUT.crc`. Prints frame count and wall time. It
  never loads modules and writes only OUT and `/tmp/hantro-*`.
  Overrides: `W H STRIDE SLICE DRIVER GST_EXTRA`.

Why this pipeline: plain `video/x-raw` caps (no `memory:DMABuf`) force system
memory so fdsink can map buffers. fdsink writes raw buffer memory, and
videoconvert/videoscale/videocrop are passthrough for identical caps, so no
element reliably repacks; padding would survive. The script therefore checks
`bytes == frames*W*H*3/2` and warns otherwise, and nv12crc's stride options
are the fix. The frame data uses fd 3 and `-q`, so gst text cannot enter it.

## Commands on the unit (each needs its own go-ahead)

Copy `hantro-decode-test.sh`, `nv12crc` and `clip.h264` to the stick (or /tmp
in the root), with hantro-vpu already loaded by the existing procedure:

    p2000-root sh /tmp/hantro-decode-test.sh /tmp/clip.h264 /tmp/hantro.crc /tmp/nv12crc
    p2000-root cat /tmp/hantro.crc > hantro.crc   # or read it out via ssh
    diff hantro.crc kernel-boot/build/k419/h264/clip.crc && echo MATCH

First-frame check, faster: `head -3`, and `cmp` the first differing line.

## Verified on the Mac

- nv12crc (native build, -Wall -Wextra -Werror) fed by
  `ffmpeg -i clip.h264 -f rawvideo -pix_fmt nv12 -`: all 300 lines identical
  to clip.crc (`diff` clean, 276480000 bytes, no partial).
- Stride mode: the same decode padded to 1536x512 (`-vf pad=1536:512:0:0`)
  and read with `--stride 1536 --sliceheight 512`: 300/300 identical.
- Static ARM cross-build with the container above, -Werror clean.
- In a linux/arm/v7 trixie container with the stick's GStreamer packages
  plus `gstreamer1.0-libav` (container only): the pipeline with `avdec_h264`
  standing in for `v4l2slh264dec` parses and negotiates, and the fd 3 / FIFO path
  into the static ARM nv12crc (under qemu emulation) gave 300 frames,
  276480000 bytes, identical to clip.crc. Only the decoder element differs
  from the unit; `gst-inspect-1.0 v4l2slh264dec` correctly reports missing
  there (no media node). hantro-decode-test.sh itself was syntax-checked
  (`sh -n`) but not run end to end.

## Not verifiable without the hardware

Device discovery against the real driver, what formats it advertises, whether
the v4l2codecs element registers, its real output caps and buffer stride,
request-API behaviour, speed, and whether CRCs match.

## Failure modes

| Symptom | Meaning |
|---|---|
| `no /dev/video* with driver 'hantro-vpu'` | module not loaded, or probe failed (dmesg: clock, IRQ, reg range). |
| video node but no media node | driver built without media controller support; stateless decode cannot work. |
| no `S264` in `--list-formats-out` | variant lacks the H.264 coded format. |
| `no v4l2slh264dec` | registry built before the media node existed, missing libgudev, or plugins-bad absent. Delete `~/.cache/gstreamer-1.0` and retry. |
| gst-launch not-negotiated / "no suitable" | CAPTURE format not NV12 or size outside advertised limits (FMT_FHD assumption); read `v4l2-ctl --list-formats` and try `GST_EXTRA=--gst-debug=v4l2codecs:5`. |
| gst-launch hangs / timeout | IRQ not delivered, clock stuck; check `/proc/interrupts` and dmesg. |
| frames = 0 | output not NV12 or not 1280x480. |
| WARNING bytes != frames*921600 | padded or cropped buffers; rerun with `STRIDE=` `SLICE=`. Then, if CRCs match, the decode is right and only the layout differed. |
| right frame count, all CRCs wrong, first frame wrong | with padding fixed, genuinely wrong pixels or tiled/ref-frame problem; dump frame 0 raw (`gst ... ! filesink`) and view with ffplay `-f rawvideo -pixel_format nv12`. Uniform gray/green means no write-back. |
| first frames right, drift later | reference handling (DPB, vendor read-before-write, risk 3). |
| CRC varies between runs | stale hardware state or cache coherency on capture buffers. |

## Stick root packages

Nothing extra is required by these tools: `v4l-utils`, `gstreamer1.0-tools`,
plugins-base/good/bad, and libgudev are already in `rootfs/build.sh`. Optional:
`media-ctl` is part of v4l-utils (only used as a fallback for finding the media
node). No python, no `gstreamer1.0-libav`.
