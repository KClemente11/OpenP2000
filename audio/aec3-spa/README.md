# AEC3 SPA plugin: the 16 kHz call echo canceller inside PipeWire's echo-cancel module

**Use today.** This directory builds `libspa-aec-p2000.so`, a PipeWire SPA echo-cancel plugin
(WebRTC M131 AEC3, noise suppression, AGC2, high-pass filter, mono 16 kHz), and holds the
per-call helper in `call-aec/`. The OpenP2000 root build (`kernel-boot/k612/rootfs/build.sh`)
installs the plugin, `/etc/openp2000/call-aec.conf` and `/usr/local/sbin/openp2000-call-aec`;
they do nothing until enabled, and `AEC_CALL=0` leaves them out. Design, cost and shipping notes:
`kernel-boot/k612/research/call-echo-cancel.md`, `call-echo-cancel-cost.md` and
`call-echo-cancel-ship.md`.

The rest of this file is the working record of 2026-11-23, when the plugin was written and
measured offline. "Proven" means the engine settings first used in a hook for the vendor
firmware's CarPlay service (`audio/aec3`, removed from this repository with the other
vendor-firmware work). Measurements "under the stock firmware" were taken with that hook on one
unit. The "stick root" is the 6.12 root image of that date, started from a USB stick.

Second pass the same day, after the first run on the unit (53 % of the CPU for the proven
profile, running whenever anything played): the engine moved to `engine.cc`, cheaper profiles
were added and measured (section 5), and the canceller is started and stopped per call
(section 6). Sections 1 to 4 are the first pass, corrected where the second pass found them
wrong (marked). Labels: **[V]** verified by a command run in that
session, **[S]** read in source (PipeWire 1.4.2 from Debian `pipewire_1.4.2.orig.tar.bz2`,
SHA-256 `aa9098001e1bc2f7742140727e19bcd57812b686840923afda2be6c227b88bf0`), **[I]**
inference, **[U]** unverified, needs the unit.

## 1. Choice

| | (c1) SPA plugin in `module-echo-cancel`, 16 kHz | (c2) engine inside `livi-gst-host` |
| --- | --- | --- |
| Engine | M131 AEC3 + NS High + AGC2 + HPF, mono 16 kHz, the proven settings | same |
| Resamplers added by the AEC path | **2** (mic 48->16, reference 48->16), both PipeWire native, quality settable | **0** (mic already goes 48->16/24 in LIVI's `audioresample`; reference tapped at the call rate before the 48 kHz upsample) |
| Resampler removed from today's path | LIVI's mic `audioresample` becomes pass-through if the uplink rate is 16 kHz | none |
| Net new resamplers vs. today | **+1** (reference) | 0 |
| Float copies of the 16 kHz signal | ~7 (rec ring in/out, play ring in/out, play_delayed copy, out ring in/out, source buffer) = ~0.4 MB/s | ~2-3 (tap into a ring, frame accumulator, in-place edit) |
| Extra PipeWire nodes / wakeups | 3 module streams (capture, monitor capture, source) with 50 wakeups/s at a 20 ms quantum | none |
| Where the engine runs | PipeWire data loop (RT class if rtkit/limits grant it, see 3.4) | a LIVI thread (normal scheduling) |
| Code to write | plugin (done below), no LIVI change | GStreamer pad probes + FIFO in two crates of the read-only fork, delay handling, rebase burden |
| Testable offline | yes (done below) | only partly |
| Switch | `pw-cli` load/destroy, a `.conf` file, one config key | LIVI config + rebuild |

**Chosen: (c1).** [V] The cost of the engine itself is the elephant. (Corrected in the second pass: the
87.9 % / 88.8 % "overall CPU" in `docs/evidence/aec3-prototype.json` is the whole system with CarPlay video
running, not the engine; the engine alone measured 5.3 ms per 10 ms frame on the unit under the stock
firmware, 53 % of the CPU, and the same 10.6 ms per 20 ms under 6.12. See
`kernel-boot/k612/research/call-echo-cancel-cost.md` section 1.) Everything c1 adds on top is, by count, two small polyphase resamplers (at quality 0 about
8 taps x 16 000 samples/s = 0.13 MMAC/s each [I]) plus 3 extra stream wakeups per 20 ms and
a few hundred kB/s of copies: low single-digit percent of one core at most [I, unmeasured].
c2 is the theoretical floor (it saves those, plus the PipeWire stream-adapter work), but needs
fork changes, a reference tap with its own delay alignment (the reference taken before
`queue ! pulsesink` leads the acoustic output by the sink buffer, 90 ms at `node.latency
4320/48000`, plus ALSA periods; it would need `p2000.delay_ms`-style injection) and cannot be
built or checked offline. Decision rule for going to c2: if the on-unit test (section 3) shows
the PipeWire data-loop thread using clearly more than the engine cost accounts for
(roughly more than 5 % of a core above the 16 kHz engine's own time), take c2.

What c2 would need, for the record [I]: the uplink pipeline split as
`pulsesrc ! audioconvert ! audioresample ! audio/x-raw,format=S16LE,rate=16000,channels=1 !
audiobuffersplit output-buffer-duration=1/100 ! <identity/pad probe: HPF, AEC3, NS, AGC2 in place> !
opusenc ...`, so the engine always sees 160-sample frames; a `Mutex<ring>` filled by a buffer probe
on the call player's `volume` source pad (mono, call rate, already decoded); a fixed delay to the
reference of (queue + pulsesink buffer + ALSA output period) before `p2000_aec3_render`, or the
`delay_ms` argument of `p2000_aec3_capture`. The engine .so would be the same build with a different
front-end (a GStreamer element or a C ABI called from Rust).

## 2. What is built

Sources (this directory): `aec-p2000.cc` (the SPA plugin shell), `engine.cc`/`engine.h` (the engine:
options, profiles, per-frame processing), `settings-lite.c`, `exports.map`, `Dockerfile`, `build.sh`,
`build-inside.sh`, `smoke.c`, `gen_signals.py`, `analyze.py`, `smoke-test.sh`, `bench/` (cost
measurement, section 5) and `call-aec/` (per-call activation, section 6). The engine is built from the
**same pinned sources** as the removed `audio/aec3` hook (`audio/aec3-spa/source.json`: webrtc-audio-processing 2.1 / M131,
Abseil 20240722.0 and its Meson patch); `audio/aec3-spa/prepare.py` verifies the three SHA-256 values
before extraction. The first version of this plugin compiled that hook's `adapter.cc` itself;
`engine.cc` carries the same configuration code plus the new options, and `smoke-test.sh` checks
that the three proven stage selections still produce **bit-identical output** to that first version
[V]. The WebRTC high-pass filter (`modules/audio_processing/high_pass_filter.h`) is the same family as
the vendor library's HPF that the stock firmware used, not the same binary [I].

Processing per 10 ms frame: reference to the canceller's render side, then microphone -> HPF ->
echo canceller (AEC3, or AECM, or none) -> NS -> gain -> output. After any engine error the plugin
passes the microphone through (no logging or reset in the RT thread). The plugin needs
`audio.rate = 16000` and refuses anything else; it forces mono.

Plugin arguments (`aec.args`), all optional:

| key | values | meaning |
| --- | --- | --- |
| `p2000.profile` | `proven` (default), `fast`, `aecm` | section 5 |
| `p2000.post` | `ns-agc2`, `ns`, `none` | stage selection of the first version: AEC3 + NS + adaptive AGC2, AEC3 + NS, AEC3 only |
| `p2000.hpf` | bool (true) | high-pass filter on the microphone |
| `p2000.echo_preset` | `gentle`, `default`, `strong` | AEC3 suppressor thresholds, as on the stock firmware |
| `p2000.noise_level` | 0..3 (2 = High, 18 dB) | NS level; the cost is the same at every level |
| `p2000.max_gain_db` | 0..12 (12) | adaptive AGC2 limit |
| `p2000.auto_level` | bool (true) | false turns adaptive AGC2 into a 0 dB limiter |
| `p2000.fixed_gain_db` | 0..24 (profiles: 6) | gain of the fixed gain + limiter mode |
| `p2000.delay_ms` | -1..500 (-1) | external delay hint; -1 = the canceller's own estimate |
| `p2000.x.*` | see `engine.cc` (`parse`) | single switches used by the measurements: `aec` (aec3/aecm/off), `ns`, `agc` (off/adaptive/fixed), `ds` (4/8), `num_filters`, `pre_echo`, `ext_delay`, `refined_blocks` (>= 9), `coarse_blocks`, ... They override the profile. |

An unknown value makes `init2` fail (the module does not load), it is not silently replaced.

Build (needs Docker, network only for `docker build` of the builder image; the compile runs with
`--network none`):

```sh
AEC3_ARCHIVES=<dir holding the 3 pinned archives> sh audio/aec3-spa/build.sh test
```

Output in the ignored `audio/aec3-spa/build/` (`.gitignore` here): `libspa-aec-p2000.so`.
Toolchain [V]: Debian trixie `g++-arm-linux-gnueabihf 4:14.2.0-1` (gcc 14.2.0-19), `libc6-dev-armhf-cross 2.41-11cross1`,
`libspa-0.2-dev 1.4.2-1` (the PipeWire version on the unit), Meson 1.6.1 (pip), flags
`-O3 -mcpu=cortex-a5 -mfpu=neon-vfpv4 -mfloat-abi=hard -fno-fast-math -ffp-contract=off`, gc-sections,
version script exporting only `spa_handle_factory_enum`. Since the second pass Meson gets `-Db_ndebug=true`
(drops `-D_GLIBCXX_ASSERTIONS=1`, section 5.4). `AEC3_SPA_FLAVOR=unsafe-math sh build.sh` additionally builds
`libspa-aec-p2000.unsafe-math.so` (section 5.4; for an A/B on the unit, not the default).
The builder image takes its apt packages from a snapshot.debian.org time (`DEBIAN_SNAPSHOT` in the `Dockerfile`); the versions are recorded in `build/toolchain-packages.txt`.

### Binary [V]

- `libspa-aec-p2000.so` stripped: **329,108 bytes**. SHA-256 of this build
  `28d8e65fd892ae7620b81d20eed88f22185eddecc4f0507fa444b70725359b25` (not reproducible; the first
  version, the one loaded on the unit on 2026-11-23, was `ae406ee9...89cc`, 329,112 bytes).
- 2026-12-12: from the committed sources the build gives
  `29c550c29148e86716afb00df9f8b1bf042c67e7e48b75fc3a8e208a424d8cfe`, also 329,108 bytes, the same with the
  earlier builder image and with the snapshot-pinned `Dockerfile` (packages identical). That is the pin in
  `kernel-boot/k612/rootfs/build.sh` now, which `release/build-release.sh` checks. Built, not confirmed on the car.
  `libspa-aec-p2000.unsafe-math.so`: 394,644 bytes, `e3d02576971b39d6503ed59052a436ccb561de7c3e93951c5c883e19405e800c`.
- ELF: ARM EABI5 hard-float, `Tag_CPU_arch v7`, `Tag_FP_arch VFPv4`, `Tag_Advanced_SIMD_arch NEONv1 with Fused-MAC`.
- NEEDED: `libstdc++.so.6`, `libm.so.6`, `libgcc_s.so.1`, `libc.so.6`; SONAME `libspa-aec-p2000.so`.
  Highest versions: `GLIBC_2.38`, `GLIBCXX_3.4.30`, `CXXABI_1.3.15`, `GCC_3.5` (all within trixie's glibc 2.41 / gcc 14 runtime;
  the smoke test loaded it in a trixie armhf userland). Whether the stick root retains `libstdc++6`/`libgcc-s1` after
  its trim is [U] (its packages.txt was not available in this worktree); the 78 MB root includes GStreamer plugins that need them.
- Single export: `spa_handle_factory_enum`. No Abseil/WebRTC shared libraries, no `libwebrtc-audio-processing-1`.
  Compare with the Debian plugin path: 67 KB plugin + 722 KB library + Abseil libs, at library version 1.3.

### Smoke test [V]

`smoke-test.sh` runs the plugin in `debian:trixie-slim` armhf under qemu-user, through the real SPA ABI
(`spa_handle_factory_enum`, `init2`, then `run()` in 320-sample blocks, i.e. `node.latency = 320/16000`).
Signal (`gen_signals.py`, fixed seed): synthetic voiced far-end speech, echo = 70 ms bulk delay + 48 ms
random decaying impulse response + mild `tanh` speaker clipping, a second voice as near-end talker, low-pass cabin
noise at about -42 dBFS. 0-20 s echo only, 20-26 s near-end only, 26-34 s double talk, 34-38 s echo only.

| metric (dB) | `post=none` (AEC3) | `post=ns` | `post=ns-agc2` (= `proven`) | `profile=fast` | `profile=aecm` |
| --- | --- | --- | --- | --- | --- |
| echo-only ERLE, converged (10-20 s, mic/out power) | 9.5 | 26.3 | 26.3 | 20.4 (26.4 before its +6 dB gain) | 15.7 (21.7) |
| echo-only ERLE while converging (2-6 s) | 10.6 | 18.9 | 18.9 | 10.9 (16.9) | 22.4 (28.4) |
| echo-only ERLE 35-38 s | 8.8 | 26.4 | 15.3 | 20.5 (26.5) | 13.2 (19.2) |
| near-end only: talker gain (least squares, after delay alignment) | -1.2 | -1.5 | +5.5 | +4.5 | +4.6 |
| double talk: talker gain | -1.9 | -2.3 | +8.4 | +3.6 | **-7.1** |
| engine delay mic -> out (ms) | 7.9 | 13.9 | 13.9 | 13.9 | 12.9 |

ERLE here is microphone power over output power, so an output gain lowers it by the same number of dB: the
fast profiles apply a constant +6 dB, the value in brackets is the figure before that gain and is the one to
compare with `post=ns`. The three left columns are bit-identical to the first plugin version [V].

Reading: the echo is reduced in all three profiles; the AEC alone gives about 9-11 dB on this deliberately hard,
non-linear synthetic echo (the NS stage also removes stationary cabin noise, so the 26 dB figures are not pure echo
cancellation). The near-end talker is kept (-1 to -2 dB; AGC2 raises the quiet synthetic talker, and in the last
echo-only segment its gain recovers some residual, 15 dB). The engine adds a fixed 8 ms (AEC3 block framing) to 14 ms
(with NS) of algorithmic delay to the uplink on top of the module's ring/quantum delay. This is a synthetic
signal test of execution and behaviour, not speech quality, not CPU: emulated wall time was 7-9 s for 38 s of audio on an
Apple-silicon host and means nothing for the Cortex-A5. Raw results: `build/smoke/result-*.txt`.

## 3. Enabling it on the unit (text only, not applied)

### 3.1 Resampling that PipeWire does with this module [S]

- The graph keeps the two ALSA nodes at 48 kHz (`50-p2000-ark.conf`: `ark_adc` S16LE 2 ch 48 kHz, `ark_dac` 2 ch 48 kHz).
  The module has one `audio.rate` for all four streams (`parse_audio_info` runs once), so `audio.rate = 16000` makes
  every module stream 16 kHz mono.
- Each module stream is a `pw_stream`, whose adapter (`audioconvert`) converts between the graph's 48 kHz
  stereo DSP format and the stream's 16 kHz mono format: **capture stream** (from `ark_adc`): channel mix + 48->16 resample;
  **sink stream in monitor mode** (`monitor.mode=true`, from the `ark_dac` monitor): downmix + 48->16 resample;
  **source stream** (processed mic, 16 kHz mono) feeds pipewire-pulse. No playback stream exists, so there is no 16->48 resampler
  and the speaker path is untouched. The 16 kHz source is consumed by LIVI's `pulsesrc`; if the uplink caps are
  16 kHz mono, LIVI's `audioresample` is pass-through, otherwise it resamples 16 kHz to the call rate
  (24 kHz) as today it resamples 48 kHz to it.
- Resampler: SPA native polyphase (NEON implementation present in 1.4.2: `resample-native-neon.c`).
  Quality property `resample.quality`, **0..14, default 4** (`RESAMPLE_DEFAULT_QUALITY`); table: 0 = 8 taps,
  1 = 16, 2 = 24, 3 = 32, **4 = 48 (default)**, 5 = 64 ... 14 = 1024 taps (`resample-native.c`). Cheapest: `resample.quality = 0`,
  set per stream in `capture.props`, `sink.props` (and `source.props`, which only matters if the consumer's rate differs).
  An 8-tap filter has poor anti-aliasing; speech energy above 5 kHz is low and both the mic and the reference
  take the same filter, so AEC3 adapts to it [I]; if the call sounds harsh, try `resample.quality = 2`.
  Whether the property is honoured on module streams is [S] (`audioconvert.c` reads it from the node properties) but not [V]:
  check on the unit with `pw-cli enum-params <capture node id> Props`.

### 3.2 Switch, off by default

Runtime (no image change, no PipeWire restart): module present = ON, destroyed = OFF. The persistent file below ships as
`.conf.off` (PipeWire reads only `*.conf` in `pipewire.conf.d`), so ON/OFF is a rename.

Install of the plugin for the trial (the stick root is a squashfs [I]; do not modify the image): after the user's go-ahead,
inside the stick root, copy the small `aec` plugin directory to RAM and bind it over the original:

```sh
mkdir -p /run/spa-aec && cp -a /usr/lib/arm-linux-gnueabihf/spa-0.2/aec/. /run/spa-aec/
# libspa-aec-p2000.so uploaded to /run/spa-aec/ (checksum against build/SHA256SUMS first)
mount --bind /run/spa-aec /usr/lib/arm-linux-gnueabihf/spa-0.2/aec
```

**Corrected in the second pass:** use `node.latency = 480/16000`, not `320/16000`, and do not keep the
module loaded (section 6). With `default.clock.min-quantum = 1024` the graph runs at 1024/48000, i.e. 341.3
samples per cycle at 16 kHz, and the module consumes exactly one block per cycle: a 320-sample block falls
behind and drops samples every cycle (1766 ring overruns in about 20 s in the emulated PipeWire test, against
1 with 480) [V, section 6.3].

Load (monitor mode, mic side only, mono 16 kHz; `XDG_RUNTIME_DIR=/run/user/0`):

```sh
pw-cli load-module libpipewire-module-echo-cancel '{
  library.name   = aec/libspa-aec-p2000
  monitor.mode   = true
  node.latency   = 480/16000
  audio.rate     = 16000
  audio.channels = 1
  audio.position = [ MONO ]
  aec.args = { p2000.profile = fast }
  capture.props = { node.name = "p2000_mic_capture" target.object = "ark_adc"
                    resample.quality = 0 }
  source.props  = { node.name = "p2000_mic" node.description = "Mic (AEC3 NS AGC2)"
                    resample.quality = 0 }
  sink.props    = { node.name = "p2000_mic_reference" target.object = "ark_dac"
                    resample.quality = 0 }
}'
```

Then point LIVI's uplink at it: `"audioInputDevice": "p2000_mic"` in the LIVI config (restart the CarPlay services), or
`pactl set-default-source p2000_mic` if `audioInputDevice` is empty (both send Siri through the canceller too; section 6
gives the call-only form). `node.latency 480/16000` is one 30 ms block of 3 engine frames; the graph quantum stays 1024/48000
[V, emulated, section 6.3].
Persistent form (later, only after a good test): `kernel-boot/k612/rootfs/files/etc/pipewire/pipewire.conf.d/60-p2000-aec3-spa.conf.off`
containing `context.modules = [ { name = libpipewire-module-echo-cancel args = { ...same args... } } ]` plus the `.so` in the
image's `spa-0.2/aec/` (trim.sh keeps every file in that directory).

### 3.3 Off

`pw-cli ls Module` -> note the id of `libpipewire-module-echo-cancel` -> `pw-cli destroy <id>`; set `audioInputDevice` back to `ark_adc`
(or `pactl set-default-source ark_adc`); `umount /usr/lib/arm-linux-gnueabihf/spa-0.2/aec`; `rm -rf /run/spa-aec`. The speaker path
was never changed, so nothing else needs undoing.

### 3.4 On-unit test: one call (ask the user first; load of the module and the upload are changes on the unit)

Start from the proven state (CarPlay session up, video running). One phone, one call, same speaker volume, baseline first
then module loaded. First check [U] the scheduling class of the process that will run the engine: `chrt -p $(pidof pipewire)` and
`ps -eLo pid,tid,cls,rtprio,pri,comm | grep -E 'pipewire|data-loop'`. If the data loop is `FF` (SCHED_FIFO), an engine at half of
the CPU can starve video decode: stop the call test if video stalls (step 2) and use the fallbacks.

1. **CPU**: `top -H -b -d 1 -n 40` during the call; record `pipewire` (data-loop thread), `pipewire-pulse`, `livi-gst-host`, `livi-core`
   and the idle line; `pw-top -b -n 3` for ERR (xruns) and node latency. Compare with the baseline call. Engine expectation from the
   stock-firmware benchmark and the first run under 6.12: 53 % of the CPU for `proven` [V], an estimated 21-27 % for `fast` and
   5-19 % for `aecm` [I, section 5]; the module's own overhead is what is left after subtracting that.
2. **Video smoothness**: decoded pictures per second over 5 s (`vdec` interrupt delta of the carplay-status step) and
   visible stutter; the pass line is within 1 frame/s of baseline.
3. **UDP loss**: `Udp: RcvbufErrors` (`/proc/net/snmp`) and the `drops` column of `/proc/net/udp6` before/after 60 s.
4. **Far end hears**: ask the other party (a) own voice echo at the usual volume and at 50 % and 80 %, (b) clipped or underwater speech
   during double talk, (c) pumping of road noise, (d) louder or quieter than baseline (AGC2 raises quiet voice, up to 12 dB).
5. **Mic continuity**: with the speaker idle the mic must still deliver (the module's `process()` needs a reference block); check Siri listening and the
   first words of a call.
6. **Fallbacks**: `p2000.post = ns` or `none` (drops AGC2 / NS, lower CPU), `p2000.delay_ms = 100` if echo persists after the first seconds
   (AEC3's estimator got no external hint in the smoke test), `resample.quality = 2` if the voice is harsh.
   Stop and unload (3.3) on video stalls, xruns or any far-end complaint.

## 4. Unverified

Everything on the unit for the new profiles: their CPU, video smoothness during a call, speech quality (the smoke test is
synthetic), echo delay without a hint with the cheaper delay search, the level of the left-only microphone after the mono
downmix, how long the canceller takes to start at call setup, and the scheduling class its data loop really gets. The
c1-versus-c2 CPU difference is an inference from counts, not a measurement. The WebRTC HPF is not the vendor HPF.

## 5. Profiles and what they cost

Method [V]: `bench/` builds a static armhf driver around `engine.cc` and runs it under a qemu-arm that was built with TCG
plugin support (`Dockerfile.bench`; Debian's qemu-user has plugins disabled). `bench/insn-profile.c` counts executed guest
instructions per translation block, `bench/symbolize.py` folds them into functions and groups. Input is the smoke-test signal
(38 s). **Instruction counts are not cycles** and emulated time is not unit time; both are used only as ratios. Where a
hardware number exists it is from the stock-firmware benchmark on the unit (`aec3-benchmark`, SCHED_RR 61, mean wall time per
10 ms frame): AEC3 4.18 ms, + NS 4.34 to 4.56 ms, + AGC2 5.32 ms (the same 10.6 ms per 20 ms that `pw-top` showed under 6.12).
Rerun (after `build.sh` has prepared `build/src` and `smoke-test.sh` the signals): `sh bench/run.sh`. Tables of this run:
`build/bench/table-base.txt` (first build flags), `table-noassert.txt` (current flags), `variants.txt`.

### 5.1 Where the proven profile spends its instructions (first build flags)

| part | share of executed instructions | hardware share (stock benchmark) |
| --- | --- | --- |
| AEC3: delay estimation (5 NEON matched filters of 512 taps at 4 kHz, with pre-echo pass) | 35.6 % | |
| AEC3: linear filters (refined + coarse, 13 blocks) | 10.6 % | |
| AEC3: 128-point FFTs (Ooura, NEON) | 8.6 % | |
| AEC3: suppressor, residual echo, ERLE, comfort noise, state | 9.2 % | |
| **AEC3 total** (with its share of libm/copies) | **about 67 %** | **79 %** (4.18 of 5.32 ms) |
| NS High (scalar, 256-point FFT) | 7 to 10 % | 3 to 7 % (0.16 to 0.38 ms) |
| AGC2 voice detector (24 kHz resampler, pitch search, RNN; scalar on ARMv7) | 19.3 % | |
| AGC2 level estimation, gain, limiter | 0.8 % | |
| **AGC2 total** | **about 23 %** | **14 to 18 %** (0.76 to 0.98 ms) |
| HPF | below 0.01 % | |

The instruction ratio under-weights AEC3 and over-weights AGC2 a little against the unit, so read the tables below as
plus or minus a few points.

### 5.2 Single switches (cost in executed instructions, relative to proven = 1.000; ERLE in dB as in the smoke test)

| configuration | cost | ERLE 10-20 s | converging | double-talk talker gain |
| --- | --- | --- | --- | --- |
| AEC3 only (M131 defaults) | 0.666 | 9.5 | 10.6 | -1.9 |
| AEC3 + NS High | 0.765 | 26.3 | 18.9 | -2.3 |
| AEC3 + NS + adaptive AGC2 (**proven**) | 1.000 | 26.3 | 18.9 | +8.4 |
| NS Low / Moderate / Very High instead of High | 0.765 each | 15.5 / 21.2 / 29.4 | | |
| AGC2 as fixed gain + limiter (no voice detector) | 0.773 | 20.3 (+6 dB gain) | | +3.7 |
| AEC3 only, delay search at 2 kHz (`ds=8`) | 0.419 | 9.5 | 10.7 | -1.9 |
| AEC3 only, no pre-echo pass | 0.621 | 9.6 | 10.5 | -1.9 |
| AEC3 only, 3 / 2 matched filters instead of 5 | 0.543 / 0.482 | 9.5 | 10.6 | -1.9 |
| AEC3 only, `ds=8` + no pre-echo | 0.407 | 9.5 | 10.7 | -2.2 |
| AEC3 only, linear filters 9 blocks (the minimum M131 can build) | 0.642 | 9.5 | 10.7 | -1.9 |
| AEC3 only, no coarse-filter output / no ERLE onset / no conservative tail / no reverb model in non-linear mode | 0.662 to 0.666 | 9.3 to 9.5 | | |
| AEC3 only, external delay (no delay estimator at all), true delay given | 0.299 | 9.5 | 11.8 | -1.9 |
| AECM only (mobile canceller, fixed point) | 0.245 | 9.4 | 11.7 | **-12.6** |
| AECM + NS | 0.344 | 21.7 | 28.4 | **-13.1** |

Reading: the delay estimator is half of AEC3; it is the only place where the configuration can save much. Shorter linear
filters, the suppressor options and the NS level save nothing worth having. The neural voice detector of adaptive AGC2 is
the second largest item. AECM costs a quarter of AEC3 in instructions (and they are integer instructions) but removes the
near-end talker in double talk (-12.6 dB): the other party loses the driver's voice while they speak themselves.

### 5.3 The two fast profiles

| | `fast` | `aecm` |
| --- | --- | --- |
| canceller | AEC3, delay search at 2 kHz (`down_sampling_factor 8`), no pre-echo pass, 3 matched filters (search range 0 to 416 ms instead of 608 ms); linear filters, suppressor and tuning unchanged | AECM (echo mode 3, comfort noise on) |
| after it | NS High, +6 dB fixed gain, AGC2 limiter | NS High, +6 dB fixed gain, AGC2 limiter |
| executed instructions vs proven | **0.47** (0.44 with the current build flags) | 0.34 |
| emulated time vs proven (smoke test) | 0.39 | 0.11 |
| estimate for the unit [I] | **about 5 ms per 20 ms, 21 to 27 % of the CPU** instead of 53 % | 1 to 4 ms per 20 ms, 5 to 19 % |
| ERLE 10-20 s / converging / 35-38 s (before the +6 dB) | 26.4 / 16.9 / 26.5 (proven: 26.3 / 18.9 / 15.3 to 26.4) | 21.7 / 28.4 / 19.2 |
| double-talk talker gain | +3.6 dB | **-7.1 dB** |
| expected trade-off | a delay estimate from a 0 to 1 kHz copy of the signals is less robust with thin or quiet far-end speech; without the pre-echo pass the estimate can lock onto a later, stronger reflection (a risk in a large room, small in a cabin); no automatic level, the +6 dB is constant (set `p2000.fixed_gain_db`), the limiter still protects against clipping | half-duplex behaviour: the driver is attenuated or cut while the far end talks; no linear echo model, so more residual echo at high speaker volume; comfort noise replaces suppressed passages |

The unit estimate for `fast` scales the measured 4.18 ms of AEC3 by the instruction ratio of its AEC3 part (0.56) and adds the
measured NS cost; the range covers that and the emulated-time ratio. For `aecm` there is no hardware anchor for the
canceller, hence the wide range. `fast` with adaptive AGC2 kept (`p2000.profile=fast p2000.x.agc=adaptive`) costs 0.69.
`fast` with an external delay (`p2000.x.ext_delay=1 p2000.delay_ms=N`) costs 0.40 and converges faster, but it needs the
real, constant delay of the PipeWire path, which only the unit can give; a wrong value means no cancellation.

### 5.4 The build

- NEON is in and used [V]: `DetectOptimization()` returns `kNeon` at compile time under `WEBRTC_HAS_NEON` (no run-time CPU
  probing on ARM, `aec3_common.cc`), and the instruction profile shows `MatchedFilterCore_NEON`, `ApplyFilter_Neon`,
  `AdaptPartitions_Neon`, `ComputeFrequencyResponse_Neon`, `cft1st_128_neon`/`cftmdl_128_neon`/`rftfsub_128_neon` and
  `SincResampler::Convolve_NEON` being executed; pffft is built with its NEON kernel (`PFFFT_SIMD_DISABLE` absent, q registers
  in `radf4_ps`).
- Not vectorised, by upstream design [V]: the M131 noise suppressor (no SIMD code at all, scalar VFP, plain Ooura 256 FFT);
  the AGC2 voice detector's dot products (`rnn_vad/vector_math.h` has NEON only for ARM64, ARMv7 takes
  `std::inner_product`) and its pitch search; AECM's FFT (`WebRtcSpl_ComplexFFT`, C) and its divisions (`__udivsi3`: the A5
  has no divide instruction).
- Meson appends `-mfpu=neon` after our `-mfpu=neon-vfpv4`, so the library objects are built without fused multiply-add.
  Forcing VFPv4 changes the instruction count by 0.0 % [V]; not worth the changed rounding.
- Meson's default adds `-D_GLIBCXX_ASSERTIONS=1` (a bounds check on every `std::vector`/`std::array` access).
  `-Db_ndebug=true` removes it: 2.4 % fewer instructions for proven, 4.7 % for `fast`, output bit-identical [V]. Now the default.
- LTO on top of that: below 1 % [V]. Not used.
- `-funsafe-math-optimizations` on everything: 20 % fewer instructions for proven, 22 % for `fast` (reductions become
  vectorisable), ERLE unchanged within 0.1 dB, output no longer bit-identical; emulated time did not improve, so whether the
  A5 gains is [U]. Available as `AEC3_SPA_FLAVOR=unsafe-math` for an A/B on the unit, not the default.

## 6. Call-only activation

The module runs its engine whenever the DAC runs, whether or not anything reads `p2000_mic` [V, 6.3]: its capture and
reference streams are passive but follow the running sink. So the canceller must not exist outside a call.

### 6.1 Parts

- `call-aec/call-aec.conf`: a PipeWire client (`pipewire -c`) that holds only `module-echo-cancel` with this plugin,
  `p2000.profile = fast`, `node.latency = 480/16000`, monitor mode on `ark_dac`, capture from `ark_adc`, and `rt.prio = 60`
  for its own data loop (below the daemon's 88).
- `call-aec/openp2000-call-aec start|stop|status`: starts that process, returns 0 once `pactl` lists `p2000_mic`; `stop` kills it.
- `kernel-boot/k612/research/patches-proposed/aec-0001-call-microphone-helper.patch` (for the LIVI fork, not applied): the
  CarPlay stack runs `$LIVI_CALL_MIC_HELPER start` when the phone sets up an `audioType=telephony` stream and `... stop` when
  it closes, and opens that stream's uplink on `$LIVI_CALL_MIC_DEVICE`. Siri keeps `audioInputDevice`. Off unless both
  variables are set.

Environment of `livi-core` for the trial: `LIVI_CALL_MIC_HELPER=/usr/local/bin/openp2000-call-aec`,
`LIVI_CALL_MIC_DEVICE=p2000_mic`, `LIVI_CALL_MIC_WAIT_MS=4000`; files: the plugin in `spa-0.2/aec/`, the conf in
`/etc/openp2000/call-aec.conf`.

### 6.2 Why 480/16000

`module-echo-cancel` runs the engine at most once per graph cycle on exactly one block (`process()`), and the quantum is
the smallest latency any node asks for, clamped to `min-quantum`/`max-quantum` and rounded down to a power of two
(`context.c`, `clock.power-of-two-quantum` default true). With min 1024 the graph therefore runs at 1024/48000 whatever
this module asks for, which is 341.3 samples per cycle at 16 kHz. A block of 320 cannot keep up; 480 (or 640) can, and
never asks for a smaller cycle. The engine then runs in two of three cycles, three frames at a time: about 16 ms in one go
for proven, an estimated 8 ms for `fast`, inside a 21.3 ms cycle.

### 6.3 Checked against PipeWire 1.4.2 offline [V, emulated]

`sh call-aec/test.sh`: Debian trixie armhf under qemu-user, PipeWire 1.4.2, WirePlumber 0.5.8, pipewire-pulse, null nodes named
`ark_dac`/`ark_adc`, the unit's clock settings. Result (`build/call-aec-test.txt`): `start` returns 0 and `p2000_mic` is listed
(289 ms emulated on the build host); the DAC keeps `QUANT 1024`; with noise playing and nobody reading the source the canceller
process used as much CPU as with a reader (118 ticks in 5 s against 188 in 8 s); the module logged 1 ring overrun with 480/16000
and 1766 with 320/16000; after `stop` the source is gone. Not covered: real ALSA nodes, realtime scheduling, the unit's speed.
