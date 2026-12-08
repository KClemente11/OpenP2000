# Call echo cancellation, noise suppression and gain for OpenP2000 CarPlay

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Date 2026-11-23. Offline research only: nothing here touched the unit, no image or config was changed, no build
was run. Labels: **[V]** verified in this session (file read, package queried in an armhf `debian:trixie-slim`
container with `apt-cache`/`dpkg-deb -c`, or the squashfs listed read-only), **[S]** read in upstream source
fetched from freedesktop.org (URL and tag given), **[I]** inference, **[U]** unverified, needs the unit.

## 1. Question

OpenP2000 (LIVI fork) sends the microphone through `pulsesrc ! audioconvert ! audioresample ! opusenc ! rtpopuspay`
(`native/crates/livi-audio/src/player/uplink.rs`) and plays every stream through `pulsesink` after converting to
S16LE 48 kHz stereo (`player.rs`, `pipeline_desc`). There is no echo cancellation, noise suppression or gain control. The stock
firmware path had them (`audio/aec3/`: WebRTC M131 AEC3, NS High, optional AGC2; the user reports a real call on
the unit under Linux 3.4 with NS and auto gain on). How do we give OpenP2000 calls the same processing?

## 2. Verified facts

### 2.1 The stick root already contains everything option (a) needs

- **[V]** `kernel-boot/build/k612/rootfs/p2000-root.sqsh` (78,422,016 B, listed with `unsquashfs -ll` in the
  `p2000-k419:0.3` container, read-only mount) contains
  `usr/lib/arm-linux-gnueabihf/pipewire-0.3/libpipewire-module-echo-cancel.so` (67,444 B),
  `usr/lib/arm-linux-gnueabihf/spa-0.2/aec/libspa-aec-webrtc.so` (67,208 B) and `libspa-aec-null.so`,
  `usr/lib/arm-linux-gnueabihf/libwebrtc-audio-processing-1.so.3` (722,392 B), the `libabsl_*` libraries it needs,
  and `usr/bin/pw-cli`, `usr/bin/pactl`.
- **[V]** `kernel-boot/build/k612/rootfs/packages.txt`: `libspa-0.2-modules 1.4.2-1`,
  `libpipewire-0.3-modules 1.4.2-1`, `libwebrtc-audio-processing-1-3 1.3-3+b1`, `libabsl20240722 20240722.0-4`,
  `pipewire-pulse 1.4.2-1`, `pipewire-bin 1.4.2-1`, `pulseaudio-utils 17.0+dfsg1-2+b1`.
  `trim.sh` treats every file in the PipeWire/SPA plugin directories as a root, so these were not pruned.
- **[V]** trixie (apt, armhf): `libwebrtc-audio-processing-1-3` candidate `1.3-3+b1` (Installed-Size 727 KB, 314,772 B
  deb). **There is no `libwebrtc-audio-processing-2` in trixie** (`apt-cache search webrtc-audio` lists only
  `-1-3`, `-dev`, and `libwebrtc-audio-coding-1-3`). `libspa-0.2-modules 1.4.2-1` depends on
  `libwebrtc-audio-processing-1-3 (>= 1.3)`.
- **[V]** Bytes added to the image for option (a): **0** (config files only, a few hundred bytes).
- **[V]** `gstreamer1.0-plugins-bad 1.26.2-3+deb13u3` ships `libgstwebrtcdsp.so` (67,204 B; elements `webrtcdsp`
  and `webrtcechoprobe`) and depends on the same `libwebrtc-audio-processing-1-3`. It is installed but **removed
  by the trim**: `webrtcdsp` is not in `GST_KEEP_PLUGINS` (`kernel-boot/k612/rootfs/build.sh`).

### 2.2 What the PipeWire plugin exposes (PipeWire 1.4.2 source, built as `HAVE_WEBRTC1`)

Source: `spa/plugins/aec/aec-webrtc.cpp` and `src/modules/module-echo-cancel.c` at tag 1.4.2 [S]. The installed
`libspa-aec-webrtc.so` contains exactly the strings `webrtc.high_pass_filter`, `webrtc.noise_suppression`,
`webrtc.voice_detection`, `webrtc.transient_suppression`, `webrtc.gain_control` [V, `strings`], i.e. the
`HAVE_WEBRTC1` branch.

| Item | What the plugin does [S] | Proven profile (`audio/aec3/adapter.cc`, `README.md`) |
| --- | --- | --- |
| Echo canceller | `echo_canceller.enabled = true`, otherwise the library's default AEC3 config, not mobile mode, no knobs | default AEC3, preset "normal" (scale 1.0, `echo_config`) |
| Noise suppression | `webrtc.noise_suppression` bool (default true), level **fixed `kHigh`** | NS High (18 dB) |
| High-pass | `webrtc.high_pass_filter` bool (default true) | stock HPF kept |
| Gain | `webrtc.gain_control` bool (default **false**): true enables AGC1 `kAdaptiveDigital` **and** AGC2 with its defaults (adaptive off, fixed 0 dB, limiter) | AGC2 adaptive: 5 dB headroom, 12 dB max gain, 3 dB/s, -50 dBFS noise ceiling |
| Extras | `voice_detection` (default true), `transient_suppression` (default true) | not used |
| Stream delay | `set_stream_delay_ms((blocks-1)*10)` per call; no drift compensation | native delay unavailable, none injected |

- **[V/S]** The proven AGC2 settings cannot be expressed through this plugin, and not even in the library: the 1.3
  `AudioProcessing::Config::GainController2` has `initial_saturation_margin_db`/`extra_saturation_margin_db`
  (v1.3 `audio_processing.h`), whereas `adapter.cc` uses `adaptive_digital.headroom_db`/`max_gain_db`/
  `initial_gain_db` (M131 schema). The nearest available thing in (a) is the AGC1 digital gain, which is not the
  same algorithm.
- **[V/S]** Library version: Debian ships freedesktop `webrtc-audio-processing` **1.3**, the pinned build is **2.1**
  (WebRTC M131, `audio/aec3/source.json`). I diffed `echo_canceller3_config.h` between tags v1.3 and v2.1: 2.1 only
  **adds** fields (pre-echo detection, `coarse_reset_hangover_blocks`, `use_conservative_tail_frequency_response`,
  `nearend_len`, LF/HF suppressor band parameters, `multi_channel` stereo detection, ...); the fields common to both
  have the same default values. So (a) is the same AEC3 family and settings, an older revision without the
  M131 additions. NS: both have the 6/12/18/21 dB levels; `kHigh` = 18 dB in both.
- **[S]** `webrtcdsp` (gst-plugins-bad 1.26.2) properties: `echo-cancel`, `echo-suppression-level`,
  `noise-suppression`, `noise-suppression-level` (up to high), `gain-control` (AGC1), `experimental-agc`,
  `extended-filter`, `delay-agnostic`, `high-pass-filter`, `voice-detection`, `probe`, `extra-delay-ms`. Rates
  48000/32000/16000/8000, mono or more. Same library, so no AGC2 either. The probe (`webrtcechoprobe`) must be in
  the speaker pipeline at the **same rate** as the DSP, and one probe name serves one tap.

### 2.3 How the module is wired [S, module-echo-cancel.c 1.4.2]

- Four streams: capture (from the mic), source (virtual, processed mic output), sink (virtual, reference), playback
  (sink to the speaker). With `monitor.mode = true` there is **no playback stream**: the "sink" stream is an
  autoconnecting capture of a sink's monitor ports (`stream.capture.sink`), so the speaker path is untouched.
- A **single `audio.rate`** (default 48000) applies to all four streams and to the AEC engine (`parse_audio_info`
  runs once on the module props). There is no per-stream rate. `audio.channels`/`audio.position` can differ per
  stream via `capture.props`/`source.props`/`sink.props`.
- The canceller runs only when `capture_ready && sink_ready` (`capture_process`/`process`): the processed mic only
  leaves the source when both a mic block and a reference block exist.
- The plugin advertises `latency = "480/48000"` (10 ms). The module forces `node.latency` of its streams to it, or to
  a multiple if `node.latency` is given (`factor = req_num*480/...`). `aec_blocksize` follows (multiple of 10 ms,
  the plugin rejects anything else).
- `buffer.play_delay` (default 0) delays the reference; `buffer.max_size` 100 ms ring.
- Module can be loaded at run time: `pw-cli load-module libpipewire-module-echo-cancel "{ ... }"`, or via
  `pactl load-module module-echo-cancel ...` through pipewire-pulse (module present, `pulse_module_options`
  list `source_master`, `sink_master`, `rate`, `channels`, `aec_method`, `aec_args`) [S].

### 2.4 OpenP2000 side [V, read]

- `player.rs`: every Player (media, Siri, calls) ends in
  `audioconvert ! audioresample ! audio/x-raw,format=S16LE,rate=48000,channels=2 ! queue ! pulsesink`.
  So the speaker/reference signal on the PipeWire graph is always **48 kHz stereo**, whatever the call stream's
  clock rate (24 kHz / 16 kHz mono Opus for calls/Siri is up-converted inside LIVI).
- `uplink.rs`: `pulsesrc [device] ! audioconvert ! audioresample ! audio/x-raw,rate={16000|24000|48000},
  channels={channels} ! opusenc`. The rate step is LIVI's own `audioresample`, so the source may run at any rate.
- Devices: `audioInputDevice` (config.json key; empty means pulse default source) and `audioOutputDevice`; one
  output device for all kinds (`livi-speech-audio-silent.md`, `livi-realtime-audio-fix.md` section 4). Mic:
  `ark_adc` is 48 kHz stereo with the microphone on the **left channel only**; a mono uplink averages L and R
  (about half amplitude, already noted in `livi-speech-audio-silent.md` section 4).
- PipeWire config on the unit: `kernel-boot/k612/rootfs/files/etc/pipewire/pipewire.conf.d/50-p2000-ark.conf`
  (nodes `ark_dac` driver, `ark_adc`, S16LE 48 kHz, period 1024), WirePlumber with ALSA monitor disabled
  (`50-p2000.conf`). The player sink-input runs at `node.latency 4320/48000` (`livi-realtime-audio-fix.md`).
- Stock AEC3 adapter: mono, 16 kHz, 160-sample frames, cost known to fit (the user's real call) [per task brief].

## 3. Inferences

- **[I]** (a) runs AEC3 + NS at **48 kHz** (the graph rate), not 16 kHz. WebRTC APM splits 48 kHz into three bands
  and runs the extra band-split, NS on three bands and suppression on the upper bands; expect noticeably more CPU
  than the proven mono 16 kHz adapter. Not measurable offline.
- **[I]** With the normal (playback-owning) mode and a stereo sink, AEC3 gets a 2-channel render and 1-channel
  capture (`multi_channel_render = true`): a filter per render channel, roughly doubling the filter cost. 1.3 has no
  stereo-content detection (added in 2.1). A mono sink would downmix the music to mono at the speaker, so it is not
  acceptable. **Monitor mode avoids both**: the reference is a mono mix of the `ark_dac` monitor, and the speaker
  path (LIVI to `ark_dac`) is not touched at all: no added speaker latency, no change to the proven playback fix.
- **[I]** Monitor mode reference is the graph signal at the DAC input; delay between that and the acoustic output
  (ALSA period 1024 = 21 ms plus codec/amp) is not compensated by the module. AEC3's own delay estimator handles
  a constant offset of this size (stock did the same: "no additional assumed delay"), so `buffer.play_delay` stays
  0 unless the test shows echo.
- **[I]** Latency added on the uplink only: one AEC block (20 ms for `node.latency 960/48000`) in the capture
  stream, one staging block through the output ring, so about 20 to 60 ms. No added downlink latency in monitor mode.
- **[I]** The default 10 ms `node.latency` of the plugin would pull the whole `ark_dac` graph to quantum 480
  (100 wakeups/s instead of 47 with period 1024) on a single Cortex-A5 that is also decoding video. Use
  `node.latency = 960/48000` (20 ms, 50 wakeups/s, same order as today) or `1920/48000` for the first test.
  Whether a quantum that is not a multiple of the ALSA period 1024 runs cleanly on this ALSA driver is **[U]**.
- **[I]** `webrtc.gain_control` true is not the proven AGC2; leave it off, matching the README's "first call
  test" profile (`P2000_AEC3_POST=ns`: AEC3 + NS High, gain left to the existing path). Stock gain does not
  exist under OpenP2000, so the near-end level is whatever `ark_adc` delivers (half amplitude with a downmix).
- **[I]** The processed source output is mono, so a quiet microphone can be raised with
  `pactl set-source-volume p2000_mic 150%` (pipewire-pulse allows over 100 %), or a filter-graph builtin gain.

## 4. The options

### (a) PipeWire `echo-cancel` + `libspa-aec-webrtc` (in the image already)

- Library: webrtc-audio-processing **1.3** (older AEC3 revision, same defaults, NS High).
- Exposes: high-pass on/off, NS on/off at fixed High, transient suppression, voice detection, AGC1+AGC2-default
  switch. **No** AEC3 tuning, NS level, or proven AGC2.
- Image: **+0 B**. Code: **0 lines** in LIVI (config.json `audioInputDevice` only; or default-source change).
- Rate: 48 kHz processing; 24 kHz and 16 kHz call/Siri streams are up/down-converted by LIVI's own
  `audioresample` at the edges, so mapping needs nothing (they are 48 kHz stereo on the speaker side, mono at the
  chosen rate on the uplink side).
- Cost: unmeasured; likely higher than the proven 16 kHz path (section 3).
- Reversible at run time (unload the module, point LIVI at `ark_adc` again).

### (b) Proven adapter (or `webrtcdsp`) inside LIVI

- `webrtcdsp`: same 1.3 library, same limits as (a) (no AGC2). Costs: add `webrtcdsp` to `GST_KEEP_PLUGINS` (+~67 KB),
  insert `webrtcechoprobe` into every Player (all go through `queue ! pulsesink` as 48 kHz stereo, so it would need a
  16 kHz mono tee branch per player to match a 16 kHz DSP), a change to the shared fork in two crates. It has no
  advantage over (a) and a higher change cost. **Not recommended.**
- Custom GStreamer element wrapping `audio/aec3/adapter.cc`: gives the exact M131 profile (AEC3 + NS High + AGC2),
  mono 16 kHz, but needs a new cross-built element in the stick-root sysroot (the adapter is currently a preload DSO
  with a static GCC11 runtime for glibc 2.27, not for trixie), a reference tap from `livi-gst-host`'s players to the
  uplink (same process per `livi-gst-host/src/audio.rs`) with timing alignment, and fork changes in two places.
  Highest effort and a rebase burden against upstream LIVI.

### (c) Middle path: a custom SPA AEC plugin with the pinned library (follow-up, only if (a) is insufficient)

PipeWire's plugin interface (`spa_audio_aec`, `library.name = aec/<file>`) lets us ship our own
`libspa-aec-p2000.so` in `spa-0.2/aec/`: it is the same `init2`/`run` contract as `aec-webrtc.cpp` (which already has
an `HAVE_WEBRTC2` branch for 2.x [S]) but the engine would be `audio/aec3/adapter.cc` (AEC3 default config, NS High,
AGC2 with the README settings), fed at 16 kHz mono by a small 48 kHz to 16 kHz decimator and back. This gives
the **exact proven profile and library version** without touching LIVI, in the same module wiring as (a)
(monitor mode, mono reference). Cost: one small build (pinned `source.json` archives, armhf, trixie glibc, no preload
tricks), +1 file in the image. Not designed in detail here; it reuses the existing pinned build and verification flow.

## 5. Recommendation

**Option (a), in PipeWire monitor mode, microphone side only**, as the first thing to measure: it adds no bytes,
no LIVI code, can be loaded and unloaded at run time, uses the same AEC3 family with the same defaults and NS High,
and avoids touching the speaker path. Its known gaps (older library, 48 kHz processing, no proven AGC2) are exactly
what the single-call test measures. If the call test shows CPU or video damage, or residual echo/pumping, go to (c)
(same wiring, proven engine at 16 kHz), not to a LIVI-side element.

## 6. Exact config (text only, not applied)

### 6.1 Run-time test, no image change, no PipeWire restart

Load (inside the stick root, `XDG_RUNTIME_DIR=/run/user/0` as `openp2000-services` sets it):

```
pw-cli load-module libpipewire-module-echo-cancel '{
  library.name  = aec/libspa-aec-webrtc
  monitor.mode  = true
  node.latency  = 960/48000
  audio.rate    = 48000
  audio.channels = 1
  audio.position = [ MONO ]
  aec.args = {
    webrtc.high_pass_filter      = true
    webrtc.noise_suppression     = true
    webrtc.gain_control          = false
    webrtc.voice_detection       = false
    webrtc.transient_suppression = false
  }
  capture.props = { node.name = "p2000_mic_capture"  target.object = "ark_adc"
                    node.description = "Mic (before cancellation)" }
  source.props  = { node.name = "p2000_mic"  node.description = "Mic (echo cancelled)" }
  sink.props    = { node.name = "p2000_mic_reference"  target.object = "ark_dac" }
}'
```

Then make LIVI's uplink use it. LIVI keeps `pulsesink device=ark_dac` (unchanged). For the uplink either set
`"audioInputDevice": "p2000_mic"` in `config.json` and restart the CarPlay services, or, if `audioInputDevice`
is empty, `pactl set-default-source p2000_mic` before the call. No LIVI code change. Unload: `pw-cli ls Module`,
note the id of `libpipewire-module-echo-cancel`, `pw-cli destroy <id>`, and set `audioInputDevice` back to
`ark_adc`.

`audio.position = [ MONO ]` makes the capture and the reference mono mixes; the downmix of the left-only mic
halves the level (see 3). If the mic comes out too quiet, use the source volume, or try
`capture.props = { ... audio.position = [ FL ] }` and compare peaks [U].

### 6.2 If it works: persistent form (do not apply before the test)

`kernel-boot/k612/rootfs/files/etc/pipewire/pipewire.conf.d/60-p2000-echo-cancel.conf`:

```
context.modules = [
  { name = libpipewire-module-echo-cancel
    args = { ...the same args as above... } }
]
```

and `"audioInputDevice": "p2000_mic"` in `/etc/openp2000` LIVI config (or `default.configured.audio.source` in a
WirePlumber `wireplumber.settings`/`pipewire-pulse` default). No package change (`PKGS`, `GST_KEEP_PLUGINS`,
`trim.sh` untouched); size delta below 1 KB. A switch file (module present in `pipewire.conf.d` or not) is the
persistent on/off; for a trial the `pw-cli` load above is the switch.

## 7. On-unit test procedure for one call

Ask the user first (`confirm-before-unit-actions`): loading a module is a change on the unit. One phone, one call.
Run it from the proven state (CarPlay session up, video running).

Baseline first (same call, same volume, EC not loaded), then repeat with it loaded. Record for each:

1. **CPU**: `top -H -b -d 1 -n 40` during the call for `pipewire`, `pipewire-pulse`, `livi-gst-host`, `livi-core`
   (per thread: the `pipewire` data loop and `livi-gst-host`), and the system idle line.
   Also `pw-top -b -n 3` for the ERR column (xruns), the echo-cancel node entries and node latency.
2. **Video**: decoded pictures per second over 5 s (the `carplay-status-612` step: `vdec` interrupt delta),
   and visible stutter in the CarPlay screen.
3. **UDP loss**: `Udp: RcvbufErrors` in `/proc/net/snmp` and `Udp6RcvbufErrors` in `/proc/net/snmp6`, before and
   after (delta per 60 s), plus the `drops` column of `/proc/net/udp6`.
4. **Far end**: the person on the call is asked: (a) do you hear yourself (echo) at the usual speaker volume,
   (b) clipped or "underwater" speech when both talk (double talk), (c) pumping of background/road noise,
   (d) is my voice quieter than before. Also a plain talk test with the speaker volume at 50 % and 80 %.
5. **Mic continuity**: with the speaker idle (nothing playing) the mic still delivers (process() needs a reference
   block); check Siri listening start and the first words of a call.
6. **Mic level**: `parec -d p2000_mic --format=s16le --rate=16000 --channels=1 /tmp/m.raw` 5 s speaking, compare the
   peak to `ark_adc`.
7. Echo-path delay: if echo persists, retry once with `buffer.play_delay = 960/48000` (20 ms) in the module args.

Go / no-go (proposed, tune after the baseline): `pipewire` + `livi-gst-host` extra CPU under about a quarter of the
core, video rate within 1 frame/s of baseline, RcvbufErrors delta not above baseline, no xruns in `pw-top`, no echo
reported at the far end.

**Fallback**: unload the module (`pw-cli destroy <id>`), `audioInputDevice` back to `ark_adc`; the speaker side was
never changed. If CPU or loss is the problem, retry with `node.latency = 1920/48000`; if still worse, stop (a) and
proceed to (c) (16 kHz proven engine inside the same wiring). If echo remains but CPU is fine, evaluate (c) for
the M131 AEC3 additions and AGC2.

## 8. Unverified

- Real CPU and latency of AEC3 + NS at 48 kHz mono/mono on the A5, and its effect on video frame rate and UDP loss.
- Whether quantum 960 or 1920 against ALSA period 1024 runs without xruns on `ark_dac`.
- Whether monitor mode links to `ark_dac`'s monitor ports with WirePlumber's ALSA monitor disabled (`target.object`
  handling), and whether the module cycles when the DAC is idle.
- Mono downmix level of the left-only microphone (FL-only capture alternative).
- Echo path delay vs AEC3's estimator without an injected delay; residual echo with this speaker/mic geometry.
- Whether library 1.3 sounds the same as M131 AEC3 + NS (same defaults, older code; no listening comparison done).
- Detailed design, size and CPU of option (c).
