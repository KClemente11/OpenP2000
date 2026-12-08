# AAC decoder: slim FFmpeg + gst-libav (`avdec_aac`)

Offline work, nothing run on the unit. Question: replace `faad` (about 15 % of the core while music plays,
`livi-audio-cpu.md` section 3) with an FFmpeg AAC decoder without the tens of MB of Debian's `gstreamer1.0-libav`.
Evidence tags: [M] measured here, [E] estimate, [U] unverified on the unit.

## What was built

`rootfs/ffmpeg-slim/build.sh` (Docker, armhf trixie under qemu, about 5 minutes) builds:

| part | version | sha256 of the source tarball |
| --- | --- | --- |
| FFmpeg | 7.1.1 | `733984395e0dbbe5c046abda2dc49a5544e7e0e1e2366bba849222ae9e3a03b1` (computed on the first download from ffmpeg.org; FFmpeg publishes no checksum file, only a PGP signature that was not checked) |
| gst-libav | 1.26.2 (same as the image's GStreamer 1.26.2, built against trixie's 1.26.2 headers) | `2eceba9cae4c495bb4ea134c27f010356036f1fa1972db5f54833f5f6c9f8db0` (equals the value GStreamer publishes next to it) |

FFmpeg configure: `--disable-everything --disable-programs --disable-doc --disable-network --disable-autodetect
--disable-debug --disable-static --enable-shared --enable-pic --disable-swresample --disable-swscale
--disable-avdevice --disable-postproc --enable-decoder=aac,aac_fixed --enable-parser=aac --arch=arm
--cpu=cortex-a5 --enable-neon --enable-vfp --enable-thumb`, `-mcpu=cortex-a5 -mfpu=neon-vfpv4 -mfloat-abi=hard -O3`.
Result [M]: `Tag_FP_arch: VFPv4`, `Tag_Advanced_SIMD_arch: NEONv1 with Fused-MAC`, `HAVE_NEON 1`; only
`CONFIG_AAC_DECODER` and `CONFIG_AAC_FIXED_DECODER` are on.

All four FFmpeg libraries are needed: gst-libav's meson build requires libavcodec, libavutil, libavformat and
libavfilter (it links `libavfilter.so.10`, `libavformat.so.61`, `libavcodec.so.61`, `libavutil.so.59`). With
everything disabled the last two are small and only satisfy the linker. `libswresample` is not needed and not built.
No other new dependency (they need only libc, libm and each other; the plugin needs GStreamer's base libraries,
already in the image).

Stripped sizes [M] (bytes):

| file | size |
| --- | --- |
| `libavcodec.so.61.19.101` | 526,964 |
| `libavutil.so.59.39.100` | 592,088 |
| `libavformat.so.61.7.100` | 198,876 |
| `libavfilter.so.10.4.100` | 132,904 |
| `gstreamer-1.0/libgstlibav.so` | 266,384 |
| total payload | about 1.72 MB (tar 1,730,560) |

Image: `p2000-root.sqsh` 78,426,112 bytes before (the previous local build, not rebuilt without the overlay) to 79,142,912 bytes with the
overlay, +0.7 MB compressed. The plugin registers `avdec_aac`, `avdec_aac_fixed` and, because gst-libav always
registers them, `avdeinterlace` and `avvideocompare` (video elements that are never used; no codec, demuxer
or muxer other than AAC exists). Chosen not to patch gst-libav to drop them.

Reproduce: `sh rootfs/ffmpeg-slim/build.sh` writes `kernel-boot/build/k612/ffmpeg-slim/ffmpeg-slim.tar`
(+ `SOURCES.sha256`, `MANIFEST.txt`, `configure-license.txt`, `build.log`). The tar is not bit-reproducible
(timestamps from the build); the sources and the configure line are pinned. Last tar sha256:
`71bd6c34b101405f0e394426fc0038941bd26cb654170f4b22e8760207399d22`.

## Image integration

`rootfs/build.sh` installs the tar before `trim.sh` and appends `libav` to `GST_KEEP_PLUGINS` when the tar exists
(`AAC_FFMPEG=auto`, the default; `AAC_FFMPEG=0` leaves it out, `=1` requires it; `FFMPEG_SLIM_TAR=` overrides the
path). `trim.sh` needed no change: it keeps the four libraries because the kept plugin lists them. The image also
gets `/etc/ffmpeg-slim.info` (versions, sources, licence). `check-inside.sh` has a new section that checks
`gst-inspect-1.0 avdec_aac` and `avdec_aac_fixed`, that nothing else registers, that `libavcodec` is slim, and decodes
`rootfs/ffmpeg-slim/aac-sample.aac` (2 s, host-encoded) through `faad`, `avdec_aac` and `avdec_aac_fixed` and as
raw AAC with `codec_data`. The generic "no avdec" check now allows `avdec_aac*`. Result [M]: `check-image.sh`
reports FAILED CHECKS 0 on the rebuilt image, sha256
`0ef8756f6a2b91f390c59c587cdcfa551bb443abc0eaa9cc4de946ff47ac5c85`.

The launcher is unchanged: `faad` stays the default until the switch below is made.

## Measurement (qemu-user, relative only)

`rootfs/ffmpeg-slim/measure.sh clip.aac`: 300 s of synthetic music-like audio (chords, noise hits, bass drum; 48 kHz
stereo) encoded with FFmpeg's `aac` encoder, AAC-LC 256 kbit/s ADTS; pipeline `filesrc ! aacparse ! DEC ! fakesink`
in an armhf trixie container with GStreamer 1.26.2. User CPU seconds, identical in two runs [M]:

| decoder | user s | vs faad | with `audioconvert` to S16LE | vs faad |
| --- | --- | --- | --- | --- |
| `faad` | 7.94 to 8.01 | 1.0 | 7.94 to 7.99 | 1.0 |
| `avdec_aac` (float, NEON) | 2.59 to 2.60 | 3.1x less | 3.68 to 3.69 | 2.2x less |
| `avdec_aac_fixed` | 1.91 | 4.2x less | 2.41 to 2.42 | 3.3x less |

These are emulated seconds, only the ratios mean anything, and qemu is a poor model of the Cortex-A5 for NEON
code, so the order of `avdec_aac` and `avdec_aac_fixed` may differ on hardware: `livi-audio-cpu.md` counted
instructions (faad 33.6 M/s, avdec_aac 7.9 M/s, fixed about 15 M/s), which favours the float NEON decoder, while this
run's time favours the fixed one. [U] decide on the unit with `perf`/`top -H` on the music thread. `avdec_aac`
emits planar F32, so LIVI's sink caps matter: `LIVI_AUDIO_SINK_CAPS=audio/x-raw` avoids the S16 conversion (the
second column is the cost if it stays).
The fixed decoder emits S32.

Correctness [M], decoded S16LE against `faad`, 300 s clip: sample length differs by exactly one AAC frame
(1024 frames, 21 ms: `faad` drops the first frame, the FFmpeg decoder emits it). Aligned by that frame:
with PNS (perceptual noise substitution, the encoder's default) 31.5 dB SNR, max error 27,069 LSB, but only in
seconds that contain PNS bands: the standard does not fix the noise generator, so decoders differ there by design.
With `-aac_pns 0` (60 s clip): max error 1 LSB, rms 0.65 LSB, SNR 78.7 dB, which is normal decoder tolerance.
`avdec_aac` against `avdec_aac_fixed`: max 3 LSB, SNR 75 dB. Whether the phone's encoder uses PNS is unknown; an audible difference is not expected, but a phone stream was
not compared [U].

## Licences

FFmpeg configured without `--enable-gpl`, `--enable-version3` and `--enable-nonfree`; configure prints
`License: LGPL version 2.1 or later` (also in `config.h` as `FFMPEG_LICENSE`, saved as `configure-license.txt` and
in the image as `/etc/ffmpeg-slim.info`). The AAC decoders are LGPL. gst-libav is LGPL-2.0-or-later. LGPL-2.1-or-later
libraries may be loaded by a GPL-3.0 program (`livi-gst-host`) and may be redistributed with it; the source
tarballs and configure line are recorded for the offer of the corresponding source. Not legal advice, but nothing
here is GPL-only or non-free, unlike the rejected `fdkaacdec`.

## Enable on the unit

After flashing the stick root with this image, in `/etc/openp2000/carplay.env` set
`LIVI_AUDIO_AAC_DECODER=avdec_aac` (needs `audio-0002-aac-decoder-element.patch` in the binaries, see
`livi-audio-cpu.md`); `avdec_aac_fixed` is the alternative to try. Remove the line to return to `faad`.

## Open risks

- Registry scan: under qemu the first scan was the same with and without the plugin (about 1.6 s in both, noise
  level) [M]; on the unit the plugin plus four libraries are 1.7 MB more to read from a slow stick on the first
  scan, and about 12 ms more under emulation to build a pipeline with `avdec_aac` [M]. [U] real cost on the unit.
- Dynamic linking at the first AAC stream: Debian's full libav needed 215 M linker instructions; this set is
  far smaller but unmeasured on the unit [U].
- `avdec_aac` input caps: it needs `codec_data` for raw AAC, which `aacparse` provides after `rtpmp4gdepay`
  (the check decodes raw AAC with codec_data) [M]; the real RTP chain is not run here [U].
- Output is F32 planar (`avdec_aac`) or S32 (`avdec_aac_fixed`), `faad` gives S16. Anything in LIVI that assumes
  S16 after the decoder must go through `audioconvert` (the pipeline has it).
- Latency and ordering: one frame (21 ms) more output at stream start than `faad`; `avdec_aac` has 1024 samples of
  priming delay too, so a start/stop or seek sequence may differ slightly from `faad` [U].
- The registered `avdeinterlace` and `avvideocompare` elements are harmless but visible in `gst-inspect-1.0`.
- FFmpeg 7.1.1 is not the latest 7.1 point release; bump `FFMPEG_VER`/`FFMPEG_SHA` in `ffmpeg-slim/build.sh` for
  security fixes (AAC decoder CVEs exist in older FFmpeg: the stream comes from a phone over USB).
