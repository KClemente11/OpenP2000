# Trimming the stick root: GStreamer plugin allow-list and library pruning

Build engineering only; nothing here touched the unit. Files: `kernel-boot/k612/rootfs/build.sh`
(allow-list and drop list live here), `trim.sh` (runs in the build container), `check-image.sh`
and `check-inside.sh` (host-side verification of a built image under qemu).

## Result

| | before | after |
|---|---|---|
| `p2000-root.sqsh` | 179,687,424 B (171.4 MiB) | 71,995,392 B (68.7 MiB) |
| sha256 | `81e70229...03b0` | `b8ca026623da11acdf886d8f9a85b3d4a357047398bb405e86aa7e59fd3ec8d6` |
| inodes | 13,617 | 10,524 |
| GStreamer plugin files | 258 | 37 |
| shared libs in `/usr/lib/arm-linux-gnueabihf` (`*.so*` files + symlinks) | 1,017 | 429 |
| files a full registry scan loads (plugins + their `ldd` closure) | 588 files, 178.2 MB | 100 files, 31.8 MB |
| first run `gst-inspect-1.0 --version`, empty registry (qemu armhf, warm page cache) | 1.36-1.46 s | 0.31-0.37 s |
| first run `gst-inspect-1.0 fakesink` (forces the scan) | 1.39-1.41 s | 0.32-0.34 s |

The timings are emulated on a warm cache, so only the ratio (about 4.3x) means anything. On the unit
the scan is bound by reading from the stick, so the better predictor is bytes and files touched:
588 files / 178 MB down to 100 files / 32 MB (5.6x fewer bytes). "Before" for the timings and the scan
set was a fresh install of the identical package list (the old image's own sqsh was only counted:
`unsquashfs -l`); the old image was backed up in the session scratch directory first.
`packages.txt` has the same 427 package names as before.

## Where the elements come from (LIVI source, Linux only)

Source root `<upstream LIVI checkout>/native/crates`. LIVI picks the decoder at
run time from a candidate list by `ElementFactory::find` (best first); there is no ranking beyond that
list, except for the URL player (see Uncertain).

| Element | Plugin file (`libgst<name>.so`) | Where LIVI uses it |
|---|---|---|
| appsrc, appsink | app | livi-video/src/codec.rs:167 (video src); livi-audio/src/player.rs:76; player/uplink.rs:91,98,234 |
| queue, capsfilter | coreelements | codec.rs:170,172; player.rs:79; camera.rs:154 |
| clocksync | coreelements | livi-audio/src/player.rs:77 |
| h264parse | videoparsersbad | codec.rs:20 (`parser_for`), camera.rs:149 |
| v4l2slh264dec | v4l2codecs | codec.rs:82 (first candidate; our hardware path) |
| v4l2h264dec | video4linux2 | codec.rs:83 (stateful candidate), camera.rs:506, livi-video-player/src/lib.rs:86 |
| videoconvert, videoscale | videoconvertscale | codec.rs:152 (`presink`, software decoders only), camera.rs:154 |
| v4l2src (via DeviceMonitor, class `Video/Source`) | video4linux2 | camera.rs:13,195,274 (`create_element` of the found device) |
| jpegdec | jpeg | camera.rs:24 (`JPEG_DECODERS`) |
| videoflip | videofilter | camera.rs:332 |
| pulsesink | pulseaudio | livi-audio/src/player.rs:50; url_player.rs:260 |
| pulsesrc | pulseaudio | player/uplink.rs:81,229 |
| audioconvert, audioresample, volume | audioconvert, audioresample, volume | player.rs:77-78 (`volume name=vol`); uplink.rs:88,96,232 |
| rtpjitterbuffer | rtpmanager | player.rs:35,38 |
| rtpopusdepay, rtpmp4gdepay | rtp | player.rs:35,38 |
| rtpopuspay | rtp | uplink.rs:90 |
| opusdec / opusenc | opus | player.rs:35 / uplink.rs:90 |
| aacparse | audioparsers | player.rs:36,38 |
| faad (AAC-LC and raw AAC/DAB decode) | faad | player.rs:36,38 (Linux path); avdec_aac (player.rs:41) is macOS only |
| playbin3 (autoplugs decodebin3) | playback | livi-video-player/src/url_player.rs:68,409 (CarPlay URL/HLS video) |
| video sink name from `LIVI_GST_SINK`, default `waylandsink` | waylandsink | codec.rs:136, url_player.rs:249 |

The audio chain never uses `audiomixer`/`audiomixmatrix`, AAC encoders, ALAC or `alsasink`/`alsasrc`
(LIVI goes through `pulsesink`/`pulsesrc` and PipeWire's pulse server); the uplink is Opus or raw PCM only
(uplink.rs:87-100). Not used on Linux, so not needed but listed: `vtdec`, `avdec_h264/h265/mjpeg/aac`,
`glimagesink`, `glupload`, `glcolorconvert`, `glshader`, `osxaudiosink/src` (macOS); `v4l2slh265dec`,
`v4l2h265dec`, `vah264dec`, `vah265dec`, `vavp9dec`, `vaav1dec`, `nv*dec`, `vp9dec`, `dav1ddec`,
`openh264dec`, `v4l2slvp9dec` (hardware or codecs we do not have, or non-H.264); `h265parse`, `vp9parse`,
`av1parse` (codec.rs:17-19, other codecs). H.265 candidates are only used if the phone is told HEVC works,
which depends on `probe()` finding a decoder (livi-video-player/src/lib.rs:555-570); with no
H.265 decoder installed it finds none.

## Plugins that stay (37)

Allow-list in `build.sh` (`GST_KEEP_PLUGINS`), with reasons:

- Required by LIVI: `coreelements app videoparsersbad videoconvertscale video4linux2 v4l2codecs jpeg
  videofilter audioconvert audioresample volume pulseaudio rtp rtpmanager opus audioparsers faad playback`.
- Required for the test tools and the user's pipelines (hantro-decode-test.sh: filesrc, h264parse,
  v4l2slh264dec, videoconvert, capsfilter, fdsink): covered by the above plus `typefindfunctions`.
- Margin: `alsa` (alsasink/alsasrc; ALSA path requested), `pipewire` (pipewiresrc/sink and the
  device provider camera.rs's DeviceMonitor would use on PipeWire cameras), `audiomixer
  audiomixmatrix audiorate videorate` (named in the request, trivial), `opusparse` (Opus stream
  parser), `autodetect` (autoaudiosink for gst-launch debugging), `audiotestsrc videotestsrc` (test
  sources for the round-trip checks), `pbtypes` (caps type registration, a few KB),
  `waylandsink kms` (LIVI's default sink is `waylandsink`; `kmssink` is the planned
  direct path in hantro-mainline.md; both need only libwayland-client and libdrm).
- URL/HLS video (`playbin3` needs demuxers and a source): `isomp4 mpegtsdemux adaptivedemux2 soup id3demux`.
  `soup` is the only costly one (libsoup 3, libnghttp2, libpsl, libbrotli-dec, sqlite). Remove these five from
  the list if CarPlay URL playback is not wanted.

Deleted on purpose: everything else, notably `de265` (software H.265), `x265`, `nvcodec`, `va`,
`openh264`, `vpx`, `svtav1`, `aom`, all GL/Vulkan/GTK/X11 sinks, webrtc, srt, rtsp, flite, onnx, etc.
`voaacenc` was dropped as no source line encodes AAC.

## What was removed and how the library pruning works

`trim.sh`, run in the same container right after `apt-get install` (while apt lists still exist):

1. Delete every `libgst*.so` not in the allow-list; fail the build if a listed plugin is missing.
2. Delete `DROP_PATHS` from build.sh: Mesa `dri/` and `gbm/`, `caca/`, `OpenNI2/`, `gtk-3.0/`,
   `gdk-pixbuf-2.0/`, and share data icons, sounds, fonts, X11, gtk-3.0, themes, pixmaps, GConf. Without
   this step the plugin modules inside them count as roots and keep Mesa gallium (25 MB), LLVM (113 MB),
   z3, GTK alive for nothing (this was the first attempt: 127.8 MB image). Their loaders
   (libgbm/libEGL/libGL consumers, GTK, GdkPixbuf, libcaca) have no user left.
3. Install binutils, run `readelf -d` over every ELF file under `/usr /opt /etc` (files with a dynamic
   section only; `readelf` prints "File:" even for `/etc/ld.so.cache`, which names every library, so
   non-ELF files are excluded), purge binutils again.
4. Compute the set of libraries to keep in the multiarch directory:
   - roots: every ELF file that is not a top-level library there (executables and everything in plugin
     directories: gstreamer-1.0, pipewire-0.3, spa-0.2, wireplumber-0.5, alsa-lib, gio, gconv, pulse,
     libv4l, security (PAM), systemd, ossl-modules, sasl2, krb5, engines-3, perl XS...). These
     directories are kept wholesale, nothing in them is pruned;
   - their `DT_NEEDED` closure, with symlink chains resolved (libfoo.so.N -> real file);
   - `ALWAYS_KEEP`: glibc pieces loaded by constructed names (`libnss_*`, `libresolv`, `libgcc_s`,
     `libthread_db`, `libc`, `libm`, `libstdc++`, ...);
   - dlopen: any library whose file name appears as a string literal in a root or in an already-kept
     library, iterated to a fixpoint. This is how `libsoup-3.0.so.0` is found (the gst soup
     plugin dlopens it, no `DT_NEEDED`), and why `libEGL/libGL/libGLX/libGLdispatch`, `libvpx`,
     `libjack`, `libgcrypt`, `libkmod`, `libqrencode`, `libgpm` stay (12 names; build.log lists them).
5. Delete every other `*.so*` in the multiarch directory (588 files and symlinks; list in build.log).
   dpkg's database is untouched: `dpkg-query -W` still reports packages.txt, but dpkg believes files
   exist that do not. The image is a read-only appliance; do not run dpkg/apt on it.

Not touched: `/usr/lib/udev` (hwdb 13 MB), perl (45 MB uncompressed, from an unrelated dependency),
`gconv` (19 MB, glibc), `/usr/lib/systemd`, zoneinfo. These are possible later savings.

## Verification (inside the armhf root, `check-image.sh`; 0 failed checks)

- `gst-inspect-1.0` finds all 57 elements checked (every table row above plus queue2,
  multiqueue, fdsrc, videorate, audiorate, audiomixer, audiomixmatrix, pipewiresrc/sink, opusparse,
  playbin, decodebin3, uridecodebin3, souphttpsrc, hlsdemux2, qtdemux, tsdemux, id3demux, kmssink,
  autoaudiosink, test sources).
- HEVC: `gst-inspect-1.0 | grep -i -E '265|hevc'` is NOT empty, it shows four parser/payload lines
  and no decoder:

      rtp:  rtph265depay: RTP H265 depayloader
      rtp:  rtph265pay: RTP H265 payloader
      typefindfunctions: video/x-h265: h265, x265, 265
      videoparsersbad:  h265parse: H.265 parser

  They live in plugins that must stay (`rtp`, `typefindfunctions`, `videoparsersbad` also holds
  `h264parse`) and cannot be removed without deleting H.264 support. No element decodes H.265: no
  `libde265dec`, `avdec_*`, `x265enc`, `nvh26*`, `vah26*`, `openh264dec` (grep over the element list).
  `v4l2codecs` registers `v4l2slh265dec` only if a `/dev/media*` device offers HEVC; the Hantro G1 does not.
- `gst-inspect-1.0 v4l2codecs` loads the plugin and shows "0 features" in the container (no media device),
  as expected. The hantro-decode-test.sh pipeline `filesrc ! h264parse ! v4l2slh264dec ! videoconvert !
  video/x-raw,format=NV12 ! fdsink fd=3` parses everything up to the decoder and then reports
  `no element "v4l2slh264dec"`, the only missing piece without hardware.
- Software round trips pass: `audiotestsrc ! audioconvert ! audioresample ! opusenc ! opusdec ! fakesink`; the
  LIVI Opus downlink chain (`opusenc ! rtpopuspay ! rtpjitterbuffer ! rtpopusdepay ! opusdec ! audioconvert !
  clocksync ! volume ! audioconvert ! audioresample ! caps ! queue ! fakesink`); and
  `videotestsrc ! videoconvert ! videoscale ! capsfilter ! tee ! queue ! fakesink`.
  The AAC chain (`aacparse ! faad`) and `pulsesink/src` need real data or a server; only element presence was checked.
- Tools run: `bluetoothd --version`, `bluetoothctl --version`, `btmgmt -v` (`btmgmt --help` also exits
  non-zero in the untrimmed image: it wants the mgmt socket), `pipewire`, `pipewire-pulse`, `wireplumber`,
  `pactl`, `v4l2-ctl`, `media-ctl`, `i2cdetect -V`, `dbus-daemon`, `aplay/arecord/amixer`, `udevadm`, `kmod`,
  `ip -V`, `ps`, `strace -V`.
- `ldd` over all 1,409 ELF candidates shows no "not found" except two that are identical in the untrimmed
  image and unrelated to trimming: `systemd/libsystemd-core-257.so` (its private
  `libsystemd-shared-257.so` sits next to it and is found by systemd's own loader) and libcaca's `caca/libgl_plugin.so`
  (libGLU/libglut were never installed; now removed with the caca drop). `check-inside.sh` ignores exactly those two.

## Uncertain

- URL playback: `playbin3` chooses demuxers and decoders by rank. LIVI raises the rank of its picked
  H.264/H.265 decoder (url_player.rs:227-236). The kept set covers MP4, MPEG-TS and HLS over plain
  HTTP and AAC/H.264 content; other containers (Matroska, FLV) and HTTPS (no glib-networking
  installed, as before) will not work. Not tested with a stream.
- AAC-ELD / CarPlay AAC variants: LIVI uses `faad` for all AAC on Linux; I did not test which
  profiles Debian's faad build decodes.
- `alsasink/alsasrc` and `pipewire` plugins are margin only; `pulsesink` needs the PipeWire pulse server at runtime.
- The dlopen string scan is conservative (a name inside any kept file keeps that library) but cannot
  see libraries built from runtime-constructed names beyond the fixed glibc list. The ldd and tool checks
  would not catch a dlopen failure that appears only in a feature path (e.g. a Bluetooth A2DP codec library).
  PipeWire's SPA modules (including `spa-0.2/bluez5`, if present) are roots, so what they link stays.
  `libldacBT_enc` was removed: in this Debian build it is used only by the GStreamer `ldac` plugin
  (no SPA LDAC codec module is installed).
- A registry cache baked into the image would cut the first-run scan further, but must not be created
  in the container: `v4l2codecs` registers its decoders at plugin init from the media devices present, so a
  cache made without hardware would permanently hide `v4l2slh264dec`.
