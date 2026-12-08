# LIVI audio paths: where the CPU goes and how to cut it

Offline work of 2026-11-23. Nothing here was run on the unit. Fork base: `codex/mrlivi-p2000` at `8b98110c`.

Marks: **[M]** measured offline (Debian trixie armhf userland under qemu, see section 7), **[S]** read in source,
**[U]** measured on the unit earlier (`docs/KERNEL_612.md`), **[E]** estimate.

## 1. Summary

| # | Change | Where | Default | Expected saving (percent of the core) [E] |
| --- | --- | --- | --- | --- |
| 1 | `LIVI_AUDIO_SINK_CAPS`, `LIVI_AUDIO_RESAMPLE_QUALITY` | `audio-0001-output-caps-and-resampler-quality.patch` | unchanged pipelines | about 2 while Siri or a call plays; 10 to 15 for a 44.1 kHz or PCM stream (none seen so far) |
| 1b | `resample.quality = 2` for pipewire-pulse streams | image config (text, section 2.4) | 4 | 1 to 1.5 in a call (microphone stream, in `pipewire-pulse`) |
| 2 | `LIVI_AUDIO_AAC_DECODER=avdec_aac` | `audio-0002-aac-decoder-element.patch` + plugin in the image | `faad` | 5 to 9 while music plays |
| 3 | `LIVI_AUDIO_PREWARM_OPUS_RATES=24000,16000` | `audio-0003-prewarm-opus-rates.patch` | 24 kHz only | none; removes the cold start of the call output |
| 4 | helper kills its canceller on every failure | `audio/aec3-spa/call-aec/` | n/a | n/a (stops the 18 to 38 % leak of the failed start) |
| 5a | libopus reads `/proc/cpuinfo` twice per Opus frame | image (rebuild `libopus0`, section 6.1) | n/a | 1 to 2 in a call, mostly system time |
| 5b | `LIVI_UPLINK_OPUS_ARGS="complexity=0 audio-type=restricted-lowdelay"` | launcher (text) | `complexity=2` | about 2.5, and no SILK frames |

The three fork patches apply in order on `8b98110c` (`git apply --check` passed on a fresh clone), are neutral without
their variables, and pass `cargo fmt --check`, `clippy -D warnings` and the tests of `livi-audio` (44) and
`livi-gst-host` (99) in `mrlivi-builder:0.1`.

Launcher line for the P2000 (`rootfs/files/usr/local/sbin/openp2000-carplay`, not edited here), added to the `env` words:

```
LIVI_AUDIO_SINK_CAPS=audio/x-raw LIVI_AUDIO_RESAMPLE_QUALITY=1 LIVI_AUDIO_PREWARM_OPUS_RATES=24000,16000
```

and, once the plugin is in the image, `LIVI_AUDIO_AAC_DECODER=avdec_aac`.

## 2. Resampling

### 2.1 What happens today (the earlier reading was wrong in three places)

- **Music.** Format `0x800000` is `AAC_LC_48K_STEREO` (`livi-cp/src/stack.rs:70`; `0x400000` is 44.1 kHz): AAC-LC,
  48 kHz, stereo [S]. `faad` writes S16LE 48 kHz stereo, which is the output shape, so both `audioconvert`, `volume`
  and `audioresample` are pass-through. **The music path does not resample or convert at all.** All pass-through
  elements together with the queue cost 0.5 M instructions per second against 34 M for `faad` [M]: the 15 % thread
  is the decoder.
- **Siri and call downlink.** LIVI's RTP caps carry no `sprop-stereo` and no `sprop-maxcapturerate`, so
  `rtpopusdepay` declares two channels and `opusdec` decodes at 48 kHz stereo ("Negotiated 2 channels, 48000 Hz" in
  the reproducer's log; confirmed again with `gst-launch -v`) [M]. libopus upsamples inside the decoder;
  `audioresample` is pass-through. **There is no 16 to 48 kHz GStreamer resampling in the call.** The 17 to 22 %
  thread is libopus plus the `/proc/cpuinfo` reads of section 6.1.
- **Microphone.** `pulsesrc ! audioconvert ! audioresample ! audio/x-raw,rate=16000,channels=1` negotiates
  16 kHz mono on `pulsesrc` itself (`pulsesrc0.src: rate=16000, channels=1`) [M]. **pipewire-pulse already does the
  48 kHz stereo to 16 kHz mono conversion**; LIVI's `audioresample` is pass-through. The 14 % thread is `opusenc`.

So the measured `audioresample` costs [U] apply only to streams that are not 48 kHz: AAC at 44.1 kHz and PCM.

### 2.2 Which resampler is cheaper on this CPU

- GStreamer's resampler in Debian armhf is plain C: `libgstaudio-1.0.so.0` is built for VFPv3-D16 and holds no
  NEON load or multiply (`objdump`: 0 `vld1`) [M]. Debian does not pass `-mfpu=neon`, so the NEON inner products are
  compiled out.
- PipeWire 1.4.2 builds `resample-native-neon.c` with `-mfpu=neon` in a separate static library
  (`spa/plugins/audioconvert/meson.build:96`) and picks it at run time (`resample-native.c:94`,
  `SPA_CPU_FLAG_NEON`); `libspa-audioconvert.so` holds the NEON code [S][M]. Quality 4 is 48 taps at cutoff 0.85
  (`window_qualities`), scaled by the rate ratio: 64 taps per output sample for 16 to 48 kHz, 176 for 48 to 16 kHz.
- A playback stream is mixed to the sink's channels before it is resampled, a capture stream is resampled before it
  is mixed (`audioconvert.c:3481`): both resample two channels [S].

Instructions per second of audio, stereo, the file reading subtracted for GStreamer and included for PipeWire
(`spa-resample`, which also converts and writes a file) [M]:

| conversion | GStreamer q4 | GStreamer q1 | PipeWire NEON q4 | PipeWire NEON q2 | PipeWire C q4 |
| --- | --- | --- | --- | --- | --- |
| 16 to 48 kHz | 35.0 M | 16.6 M | 13.5 M | 11.5 M | 36.8 M |
| 44.1 to 48 kHz | 33.9 M | 15.4 M | 14.5 M | 12.6 M (q1) | 37.8 M |
| 48 to 16 kHz | 28.1 M | 9.6 M | 8.4 M | 6.7 M | 30.0 M |

PipeWire's NEON resampler at its default quality costs less than GStreamer's at quality 1, and its figures still
include the file overhead. Where a rate conversion is needed, PipeWire should do it.

For Opus the cheapest place is the decoder itself [M] (libopus and libm only, per second of a 16 kHz mono stream):
48 kHz stereo 15.1 M, 48 kHz mono 12.5 M, 16 kHz mono 9.7 M. Decoding at 16 kHz saves 5.4 M and then needs a
PipeWire 16 to 48 kHz conversion of 11 to 13 M: worse. Decoding at 48 kHz **mono** saves 2.6 M and needs only
PipeWire's channel copy. GStreamer's own mono to stereo conversion costs 8.3 M [M], so mono must reach the server.

### 2.3 Patch 1

- `LIVI_AUDIO_SINK_CAPS` replaces the fixed `audio/x-raw,format=S16LE,rate=48000,channels=2`. With `audio/x-raw`
  every stream reaches `pulsesink` as the decoder made it. For a mono Opus stream the RTP caps then get
  `sprop-stereo=0`, so the decoder writes one channel. Checked [M]: the Siri/call output becomes
  `s16le 1ch 48000Hz` in `pactl`, a 6 s tone is recorded in full (6.01 s) at the same level on both channels;
  AAC 44.1 kHz arrives as `s16le 2ch 44100Hz`; `avdec_aac` arrives as `float32le` (no conversion to S16 at all).
  A value that is not raw audio caps, or that holds `!` or a space, is ignored.
- `LIVI_AUDIO_RESAMPLE_QUALITY` (0 to 10) sets `quality=` on every `audioresample` of the speaker, uplink and
  capture chains. With the sink caps above nothing is resampled in LIVI; the variable is the fallback for hosts
  that keep the fixed shape.

Saving [E]: 2.6 M of 15.1 M decoder instructions and half the samples through queue, sink and pipewire-pulse: about
2 % of the core while Siri or a call plays. Confirm on the unit: the Opus output's streaming thread
(`rtpjitterbuffer*:src` of the realtime pipeline) and `pipewire-pulse`'s `data-loop.0`, before and after;
`pactl list short sink-inputs` must show `1ch` for the stream.

### 2.4 pipewire-pulse quality (text, not applied)

New file `rootfs/files/etc/pipewire/pipewire-pulse.conf.d/50-p2000.conf`:

```
stream.properties = { resample.quality = 2 }
```

Quality 2 keeps 0.75 of the band (6 kHz of the 8 kHz microphone band; quality 1 keeps 5.4 kHz). Microphone stream:
8.4 M to 6.7 M [M], about 1 to 1.5 % of the core [E], in `pipewire-pulse` (`data-loop.0`). Unverified: that a
`conf.d` fragment's `stream.properties` reaches the pulse streams on 1.4.2 (`pw-cli enum-params <node> Props` shows
`resample.quality`).

## 3. Music decode

How LIVI picks: `decoder_chain` (`livi-audio/src/player.rs`) hard-codes `faad` on Linux for `Codec::AacLc`, and for
DAB units everywhere; there is no probe for audio (the codec probe in `livi-gst-host/src/gst.rs` is video only). A
missing element fails the pipeline. Patch 2 adds `LIVI_AUDIO_AAC_DECODER`: the named element is used if it is a
plain name and installed, otherwise the default stays.

AAC-LC 48 kHz stereo 256 kbit/s, decoder libraries only [M] (the figure is the same for noise and for tonal input):

| decoder | package (trixie armhf) | instructions per second | note |
| --- | --- | --- | --- |
| `faad` | `libfaad2` 2.11.2 (in the image) | 33.6 M | float, plain C, no NEON |
| `fdkaacdec` | `gstreamer1.0-fdkaac` 1.20.0 (contrib) + `libfdk-aac2t64` (non-free) | 30.8 M | fixed point, no gain here |
| `avdec_aac_fixed` | `gstreamer1.0-libav` | about 15 M | S32 output, needs a conversion |
| `avdec_aac` | `gstreamer1.0-libav` | 7.9 M | float with NEON, F32 planar output |

`avdec_aac` needs 1.7 M more to interleave, and 6.8 M more if it is converted to S16; with
`LIVI_AUDIO_SINK_CAPS=audio/x-raw` it is not (9.6 M in all against 33.6 M). Saving [E]: the decoder is most of the
15 % thread [U]; a factor of 2 to 4 less gives 5 to 9 % of the core. Thread to watch: `rtpjitterbuffer0:src` of
the music pipeline.

FDK: not in Debian main, its licence is not GPL-compatible (the plugin would load into the GPL-3.0 `livi-gst-host`),
and it is no faster. Rejected.

Image cost of `gstreamer1.0-libav` as packaged: `libgstlibav.so` is 198,592 bytes, but it links `libavcodec`,
`libavformat` and `libavfilter`, whose dependencies are 133 libraries not in the image today: 114.6 MB on disk,
64 MB gzip-compressed [M] (the image is 78 MB). Loading them costs 215 M instructions in the dynamic linker at the
first AAC stream [M], on the order of a second on this CPU, plus the reads from the stick. As packaged it is too
large. Lines that would change for a trial:

- `rootfs/build.sh`: `PKGS` gains `gstreamer1.0-libav`; `GST_KEEP_PLUGINS` gains `libav`.
- `rootfs/trim.sh`: nothing; its library analysis keeps the 133 libraries because the kept plugin needs them.

The route that fits the image [E, not built]: FFmpeg 7.1 built with `--disable-everything --enable-decoder=aac
--enable-parser=aac --enable-shared` (sonames `libavcodec.so.61`, `libavformat.so.61`, `libavfilter.so.10`,
`libavutil.so.59`) installed in place of Debian's four libraries, with Debian's `libgstlibav.so`. A few MB, no
further dependencies. Whether Debian's plugin loads against such a build is unverified.

## 4. Telephony output built ahead (patch 3)

`LIVI_AUDIO_PREWARM_OPUS_RATES` lists the rates built with the first media stream (payload 100, one channel,
latency 80, realtime), default `24000`. The thread builds them one after the other. `prewarm` now does nothing when
the pool holds `WARM_MAX` outputs, so it never stops an output a stream has used; the list is cut to `WARM_MAX`
entries.

Checked [M] with the new `livi-audio/examples/warm_idle` in the armhf image with PipeWire 1.4.2: with
`24000,16000` both outputs are built and parked, and all 13 threads of the process together used 2 to 4 clock ticks
in 8 s (800 ticks), under emulation. In `pw-top` each parked stream stays a running node at 30 to 70 us per cycle.

Unverified: that the phone's telephony stream asks for `audioLatencyMs` 80. The shape is the key; a mismatch shows
as "cold low-latency output (payload .., 16000 Hz, .. ms)" in the log at call start, a match as "warm output reused".

## 5. Helper (`audio/aec3-spa/call-aec/openp2000-call-aec`)

Cause of the leak [S]: `start` counted loop passes (30) instead of time, and a pass with `pactl` takes far longer
than 0.1 s on a busy CPU. LIVI gave up first and killed `start` with SIGKILL (`call_mic.rs`), which no trap can
catch, so the canceller stayed.

- The wait is wall-clock time from `/proc/uptime`. Keep `OPENP2000_CALL_AEC_WAIT_DS` below `LIVI_CALL_MIC_WAIT_MS`.
- Every non-zero return, and SIGTERM/SIGINT/SIGHUP, kill the canceller first.
- A guard process outlives `start`. If `start` disappears without having written the ready file, the guard kills
  the canceller. This covers SIGKILL.
- `stop` returns 0 with nothing running, when repeated, and with a stale pid file; it removes only files that name
  the process it stopped, so a late `stop` of the previous call leaves the next call's canceller alone unless it
  reads the pid file after the new `start` wrote it.

`sh audio/aec3-spa/call-aec/test.sh` [M]: the two earlier runs unchanged, then 26 checks of these paths, 0 failed;
the script now exits 1 if one fails.

## 6. Other costs found

### 6.1 libopus parses `/proc/cpuinfo` twice for every Opus frame

Debian builds libopus 1.5.2 with `--enable-custom-modes` (`debian/rules`). With that option
`opus_custom_mode_create()` starts with `int arch = opus_select_arch();` (`celt/modes.c:236`), and on ARM Linux
`opus_select_arch()` opens and parses `/proc/cpuinfo` every time (`celt/arm/armcpu.c:106`, no cache). GStreamer uses
the multistream API, where every `opus_multistream_decode` and `opus_multistream_encode` calls
`opus_decoder_get_size()` / `opus_encoder_get_size()` twice (`src/opus_multistream_decoder.c:210`,
`src/opus_multistream_encoder.c:866`), each ending in `opus_custom_mode_create(48000, 960)` [S]. In the profile the
hot libc blocks of an Opus decode are `fgets`, `memcmp`, `strstr`, `strchr` [M].

That is 100 open/read/parse/close cycles per second per Opus stream: 200 in a call. Cost on the unit [E]: 1 to 2 %
of the core, mostly system time. Confirm: `strace -f -c -p <livi-gst-host> ` for 10 s in a call shows about 2000
`openat`; threads `audio-source:sr` and the Opus output's `rtpjitterbuffer*:src`.

Fix [not built]: `libopus0` rebuilt from the Debian source without `--enable-custom-modes` and installed in
`rootfs/build.sh` after the package step. Check first that nothing in the image imports `opus_custom_*`
(`nm -D` over the kept libraries).

### 6.2 Microphone encoder

`opusenc` at 16 kHz mono, 48 kbit/s, libopus only [M]: complexity 10 38.3 M, 2 13.1 M, 0 9.9 M. The unit's 36 % and
14 % [U] match the first two. Complexity 0 saves about 2.5 % [E]. `audio-type=voice` costs 39 M at complexity 2:
if the encoder's automatic choice takes SILK for speech frames, the thread triples for them.
`audio-type=restricted-lowdelay` keeps it in CELT (same cost as today in this test). Launcher value:
`"LIVI_UPLINK_OPUS_ARGS=complexity=0 audio-type=restricted-lowdelay"`. Thread: `audio-source:sr`. Unverified: how
the far end judges complexity 0.

### 6.3 Not worth a patch

- Double `audioconvert`, `volume`, `clocksync`, `queue`: 0.5 M together when pass-through [M], below 0.5 %.
- Visualizer probe: one atomic load per buffer while off. The 20 ms timer in `livi-gst-host/src/process.rs` wakes
  the main thread 50 times a second even when off [S]: about 0.1 % [E].
- `rtpjitterbuffer`: 0.6 M for a 50 packet per second stream [M].
- `pulsesrc` delivers 10 ms buffers (100 wake-ups a second for 20 ms Opus frames): below 0.3 % [E].
- A parked output keeps a running node in the graph, so the DAC never suspends while one is parked.
- `output_delay` returned `None` in the reproducer before and after these patches; not looked into.

## 7. Method and limits

- Userland: `debian:trixie-slim` for `linux/arm/v7` with the image's GStreamer, PipeWire and PulseAudio packages
  plus `gstreamer1.0-libav` (and `gstreamer1.0-fdkaac` from contrib/non-free for the comparison). Function checks
  ran in `p2000-rtaudio:1` (the stick root) with null nodes named `ark_dac`/`ark_adc`, quantum 1024.
- Cost: the qemu-arm with TCG plugins of `p2000-aec3-bench:0.2` and `audio/aec3-spa/bench/insn-profile.c`,
  `-cpu cortex-a7`, `gst-launch-1.0` or `spa-resample -c 32` on 30 s files, `GST_REGISTRY_FORK=no`. A preloaded
  library dumped `/proc/self/maps` to split the counts by shared library.
- **Instruction counts are not cycles.** Against the unit's figures one percent of the core is about 1.1 M
  instructions per second for the Opus encoder and about 2.5 M for `faad`. The percentages above are therefore
  ranges, and every one needs the per-thread measurement named with it.
- Under qemu `/proc/cpuinfo` is the build host's, so the Opus totals there are inflated by section 6.1; the Opus
  figures in this note are libopus and libm only.
- The scripts and the two scratch images (`p2000-audio-bench:0.1`, `:0.2`) are in the session scratchpad, not in
  the repository.
