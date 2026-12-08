# Call echo cancellation: why stock coped, where the time goes, a fast profile, call-only activation

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Date 2026-11-23. Offline work only: nothing here touched the unit, no image, rootfs file or Git history was
changed, the LIVI fork was only read (the fork change is a patch file). Labels: **[V]** verified in this session
(file read with path:line, or a command run here), **[S]** read in upstream source (PipeWire 1.4.2 tag, WebRTC
M131 pinned tree), **[I]** inference, **[U]** unverified, needs the unit.

Raw hardware numbers of the stock trial are in the main checkout's ignored `validation/` directory (local
artifacts of 2026-11-02, not in Git); `docs/evidence/aec3-prototype.json` holds only part of them.

Starting point (measured on the unit today under 6.12, given to this task): profile `ns-agc2`, `audio.rate=16000`,
`node.latency=320/16000`, monitor mode, module hosted in a `pw-cli` process: `pw-top` BUSY 10.6 ms per 20 ms on
the capture node, 53 % CPU for that process, running while only music played; with 60 fps H.264 decoding the
unit and its audio became slow and choppy.

## 1. Why it worked on the stock 3.4 system

### 1.1 When the engine ran there

- **[V]** The engine had no thread and no lifetime of its own. `audio/aec3/hook.c` replaces five GOT entries of
  the vendor `libAudioStream.so` (`hook.c:341-345`). AEC3 is created inside the hooked `WebRtcAec_Init`
  (`initialize`, `hook.c:230-251`), and only for the vendor's native direct-AEC instance at 16 kHz/16 kHz
  (`hook.c:238-239`, created at `:245`). It is destroyed in the hooked `WebRtcAec_Free` (`release`,
  `hook.c:252-259`). NS/AGC2 are created in the hooked `SetFrameParam` (`capture_parameters`, `hook.c:107-142`)
  and freed in `capture_release` (`hook.c:143-147`).
- **[V]** Per frame it ran inside the vendor's own calls: reference in `buffer_render` (`hook.c:260-273`,
  engine call at `:269`), microphone in `process_capture` (`hook.c:274-293`, engine call at `:283`), NS/AGC2 in
  `post_capture` (`hook.c:175-195`, `:188`). The comment at `hook.c:63-65` states the thread: "Analyze and
  Process execute consecutively on the capture thread". Nothing blocks: `pthread_mutex_trylock` at `:176`,
  `:261`, `:276`.
- **[V]** The vendor creates that AEC instance when it prepares a microphone stream: `speex_ctx_alloc_init`,
  reached from `AudioStreamPrepare` (`docs/evidence/aec3-prototype.json:260`), and releases it in
  `speex_ctx_stop`; these are the calls the batch probe drives (`audio/aec3_batch_probe.c:122-123`, `:130-133`,
  `:145`). The capture callback delivers 320 samples = 20 ms = two 10 ms DSP frames
  (`aec3-prototype.json:253-259`).
- **[V]** Counters of the live session: with CarPlay up and no call, `creates 0, captures 0`
  (`validation/aec3-live-20261102/session.json`, `initial_stats`); after the one call `creates 1,
  initializations 1, destroys 1, renders 8072, captures 8072` (`aec3-prototype.json:298-315`), i.e. one epoch of
  80.7 s of audio. **The engine did not exist while music or video played without a microphone stream.**
- **[I]** The selection is by instance and rate, not by call type, so a 16 kHz Siri microphone stream would have
  created it too (`docs/vendor-system/SETTINGS.md:66-67` speaks of "the next native microphone stream").
- **[V]** Thread and priority: the native capture thread was SCHED_RR priority 61, the video thread priority 60
  (`docs/evidence/rnnoise-live-test.json:97-100`; `audio/rnnoise/README.md:41-42`). The benchmarks were run at
  RR 61 for that reason.
- **[V]** Video during the call: the operator reported no choppy video and 70 to 80 % CPU; a sample taken with
  SSH diagnostics running read 98.73 % (`aec3-prototype.json:328-332`). The frame rate of the CarPlay video
  during the call was not recorded **[U]**.

### 1.2 What the recorded numbers are

| measurement (unit, stock 3.4, SCHED_RR 61, real-time paced) | mean | p95 | max | source |
| --- | --- | --- | --- | --- |
| engine alone, AEC3, per 10 ms frame (wall) | 4.18 ms | 5.53 | 11.8 | `validation/modern-dsp-device-20261102-confirm/none.txt` |
| engine alone, AEC3 + NS | 4.56 ms / 4.34 ms (two runs) | 5.85 / 5.24 | 13.2 | `.../confirm/ns.txt`, `validation/modern-dsp-device-20261102-deploy/aec3-ns-diagnostic.txt` |
| engine alone, AEC3 + NS + AGC2 | **5.32 ms** | 6.21 | 15.0 | `.../deploy/aec3-ns-agc2-diagnostic.txt` |
| whole vendor capture path per 20 ms batch, `ns` (vendor HPF, old NS analysis, AEC3, NS, vendor gain) | 12.09 ms | 15.0 | 25.4 (3 misses) | `validation/modern-dsp-native-batch-20261102/batch-output.txt` |
| whole vendor capture path per 20 ms batch, `ns-agc2` | **11.98 ms** | 14.0 | **17.2** | `validation/modern-dsp-profile-20261102/ns-agc2-shipped.txt` |

- **[V]** "Engine alone" is `aec3-benchmark`: the time around `dsp_frame` (`audio/aec3/benchmark.c:318-322`), which
  is render + capture + NS/AGC2 + the int16 conversions and excludes the vendor HPF and gain
  (`audio/aec3/README.md:150-152`). Wall time of an RR 61 process, so it includes interrupts, not other tasks.
- **[V]** The **88.78 %** in `aec3-prototype.json:282` is `overall_cpu_percent`: the `/proc/stat` delta of the
  **whole system** over the 30 s batch run (same method as `audio/aec3/device_test.py:112-124`), taken with
  "CarPlay video/playback active; no phone call" (`validation/modern-dsp-profile-20261102/ns-agc2-qualification.json`,
  `operator_workload_note`). It is not the engine. The capture path was 11.98 ms of every 20 ms = 60 % **[V]**, so
  everything else on the unit was about 29 % **[I]**. The probe's own `dsp_cpu_percent_one_core` (50.4 %) comes
  from the process CPU clock at tick resolution and was recorded as unreliable in the same file.
- **[V]** The per-frame mean was recorded in the raw outputs above but not in `docs/evidence/`; the evidence file
  keeps only the worst batch (17.2 ms) and the overall figure.
- **[V]** It was already at the limit there: the `ns` profile missed three 20 ms deadlines (max 25.4 ms), only
  `ns-agc2` passed one 30 s run, and the evidence says "limited CPU headroom" (`aec3-prototype.json:197`).

### 1.3 Compared with today

- **[V]** Today's 10.6 ms per 20 ms is the stock engine-alone figure to the digit: 2 x 5.32 ms = 10.64 ms. The
  engine is not slower under 6.12 and the new build is not slower than the stock one. 53 % of the CPU is what
  this profile costs on this processor.
- What differs is everything around it:
  1. **[V]** Lifetime. Stock: only between microphone-stream prepare and release. Today: the PipeWire module
     runs the engine whenever the DAC runs, with or without a reader (section 4.1), so music alone paid 53 %.
  2. **[I]** Load beside it. Stock, engine thread at RR 61 just above video at RR 60, with about 29 % for the rest
     of the system in the benchmark; today 60 fps decoding, the GStreamer pipelines, PipeWire, pipewire-pulse and
     WirePlumber share what is left of the other 47 %.
  3. **[V, emulated]** Block mismatch. With `default.clock.min-quantum = 1024` the graph runs at 1024/48000;
     the module at `node.latency = 320/16000` consumes 320 samples per cycle but receives 341.3, so its rings
     overrun and drop samples every cycle (section 4.3). That is choppy microphone audio independent of CPU.
     (Before the min-quantum fix the graph ran at 256 frames, which was the 85 % system-time problem recorded in
     `50-p2000-ark.conf`.)
  4. **[I]** Extras that stock did not have: two 48 to 16 kHz resamplers and three stream nodes per cycle, and
     the Opus uplink encoder at its default complexity unless `LIVI_UPLINK_OPUS_ARGS` lowers it
     (`native/crates/livi-audio/src/player/uplink.rs:55-65`). Unmeasured.
  5. **[U]** The scheduling class and priority of the `pw-cli` data loop that ran the engine today. PipeWire's
     default for a client's data loop is realtime priority 83 when it is granted (`rtprio-client`, `meson_options.txt`)
     **[S]**; at that priority 53 % of the CPU is taken ahead of every normal thread, the video path included **[I]**.

## 2. Where the time goes and how to cut it

Method, full tables and the rerun commands: `audio/aec3-spa/README.md` section 5 and `audio/aec3-spa/bench/`.
In short **[V]**: a static armhf driver around the plugin's engine runs under a qemu-arm built with TCG plugin
support; a plugin counts executed guest instructions per function. Instruction counts are deterministic but are
not cycles, emulated time is not unit time; both are used as ratios only and are set against the hardware
figures of section 1.2 where those exist.

### 2.1 Split of the proven profile

| part | executed instructions | on the unit (section 1.2) |
| --- | --- | --- |
| AEC3 | about 67 % | 79 % (4.18 of 5.32 ms) |
| of which delay estimation (matched filters) | 35.6 % | |
| of which linear filters / FFTs / suppressor and state | 10.6 % / 8.6 % / 9.2 % | |
| NS High | 7 to 10 % | 3 to 7 % (0.16 to 0.38 ms) |
| AGC2 | about 23 % | 14 to 18 % (0.76 to 0.98 ms) |
| of which the neural voice detector | 19.3 % | |
| HPF | below 0.01 % | |

### 2.2 What can be cut (cost relative to proven = 1.000, AEC3 alone = 0.666)

- **[V]** Delay search on a 2 kHz copy instead of 4 kHz (`delay.down_sampling_factor = 8`): AEC3 0.666 -> 0.419.
  Without the pre-echo pass (`delay.detect_pre_echo = false`): 0.621. Three matched filters instead of five
  (search range 416 ms instead of 608 ms): 0.543. All three: about 0.37. ERLE in the synthetic test unchanged
  (9.5 dB for AEC3 alone in every case).
- **[V]** No delay estimator at all (`use_external_delay_estimator` with the true delay supplied): 0.299, and
  faster convergence. Needs the real, constant delay of the PipeWire path **[U]**.
- **[V]** Nothing worth having: shorter linear filters (M131 cannot build fewer than 9 blocks; 9 instead of 13
  saves 0.024), coarse-filter output, ERLE onset detection, conservative tail, reverb model (all within 0.004),
  NS level (Low, Moderate and Very High cost exactly what High costs).
- **[V]** AGC2 as fixed gain + limiter, which creates no voice detector: saves 0.227 of the 0.235 that AGC2 costs.
- **[V]** AECM, the mobile canceller, is in the pinned tree and builds: 0.245 for the canceller, 0.344 with NS.
  It removes the near-end talker in double talk (-12.6 dB in the test, against -1.9 dB for AEC3).

### 2.3 The build

- **[V]** NEON is compiled in and selected. On ARM the selection is at compile time under `WEBRTC_HAS_NEON`
  (`modules/audio_processing/aec3/aec3_common.cc:30-31`; `GetCPUInfo` is used on x86 only), and the instruction
  profile shows the NEON matched filter, adaptive FIR, frequency response, Ooura 128 and sinc resampler functions
  executing. pffft is built with its NEON kernel.
- **[V]** No SIMD upstream for: the M131 noise suppressor; the AGC2 voice detector's dot products on ARMv7
  (`agc2/rnn_vad/vector_math.h:78` is ARM64 only) and pitch search; AECM's FFT.
- **[V]** Meson appends `-mfpu=neon` after our `-mfpu=neon-vfpv4`: library objects have no fused multiply-add.
  Forcing VFPv4: 0.0 % change in instructions.
- **[V]** Meson's default `-D_GLIBCXX_ASSERTIONS=1` costs 2.4 % (proven) to 4.7 % (fast) of the instructions;
  `-Db_ndebug=true` removes it with bit-identical output. Applied to the plugin build.
- **[V]** LTO: below 1 %. `-funsafe-math-optimizations` everywhere: 20 to 22 % fewer instructions, ERLE within
  0.1 dB, output not bit-identical, no gain in emulated time; built as an optional second library for an A/B on
  the unit, not the default **[U]**.

## 3. Fast profiles (implemented in `audio/aec3-spa/`, selectable with `p2000.profile`)

| | `proven` (default) | `fast` | `aecm` |
| --- | --- | --- | --- |
| canceller | AEC3, M131 defaults | AEC3, delay search at 2 kHz, no pre-echo pass, 3 matched filters; filters, suppressor and tuning unchanged | AECM |
| after it | NS High, adaptive AGC2 | NS High, +6 dB fixed gain, limiter | NS High, +6 dB fixed gain, limiter |
| executed instructions | 1.00 | **0.47** (0.44 with the new build flags) | 0.34 |
| emulated time | 1.00 | 0.39 | 0.11 |
| unit, per 20 ms | 10.6 ms [V] | about 5 ms, 21 to 27 % of the CPU [I] | 1 to 4 ms, 5 to 19 % [I] |
| ERLE 10-20 s / while converging / 35-38 s, dB | 26.3 / 18.9 / 15.3 | 26.4 / 16.9 / 26.5 (before the +6 dB) | 21.7 / 28.4 / 19.2 (before the +6 dB) |
| near-end talker in double talk | +8.4 dB (AGC raises it) | +3.6 dB | **-7.1 dB** |

- **[V]** Built, and run through the real SPA plugin ABI in an armhf container (`sh audio/aec3-spa/build.sh test`).
  The three stage selections of the proven profile are bit-identical to the plugin that ran on the unit today.
  Plugin `libspa-aec-p2000.so`, 329,108 bytes, SHA-256 `28d8e65f...9b25`.
- ERLE is microphone power over output power on a synthetic, deliberately non-linear echo with cabin noise; the
  NS stage contributes to it. It shows that a profile works and converges, not how it sounds.
- Expected trade-off of `fast` **[I]**: a delay estimate from a 0 to 1 kHz copy is less robust with thin or
  quiet far-end speech; without the pre-echo pass it can lock onto a later, stronger reflection (small risk in a
  cabin); no automatic level (constant +6 dB, `p2000.fixed_gain_db`; the limiter still prevents clipping).
- Expected trade-off of `aecm` **[I]**: half-duplex behaviour, the driver is attenuated while the far end talks;
  more residual echo at high speaker volume.
- Recommendation: `fast` first. `aecm` only if `fast` still costs too much beside the video.

## 4. Call-only activation

### 4.1 Findings

- **[S]** `module-echo-cancel` calls the engine from `process()` whenever its capture ring and its reference ring
  each hold a block (`src/modules/module-echo-cancel.c`, `capture_process`/`sink_process`); it does not look at
  whether anything reads its source. The capture and monitor streams are `node.passive` (`:1302`, `:1327`), which
  keeps them from waking an idle device but not from running with a running one.
- **[V, emulated]** In the PipeWire 1.4.2 test (4.3) the canceller process used the same CPU with noise playing
  and no reader as with a reader. This matches what the unit showed with music.
- So the canceller has to be created for the call and destroyed after it. An option inside the plugin cannot do
  it: the plugin is not told about the source's state.
- **[V]** In the fork the audio kind is known in the CarPlay stack, not in the media host: `setup_audio` maps
  `audioType` to `AudioKind::Call`/`Speech` (`native/crates/livi-cp/src/stack/setup.rs:225-228`,
  `stack.rs:111-114`), builds the `MicRequest` with `audio_input_device` for every kind (`setup.rs:262-265`,
  `:303-321`), and opens it when the stream's first audio arrives (`stack/feedback.rs:15-20`); it is closed in
  `close_audio` (`stack/teardown.rs:57-58`). `livi-gst-host` only receives a device string
  (`native/crates/livi-gst-host/src/audio.rs:118-156`, `gst.rs:182-198`) and builds
  `pulsesrc ! audioconvert ! audioresample ! ... ! opusenc` (`livi-audio/src/player/uplink.rs:67-92`).

### 4.2 Options weighed

| option | verdict |
| --- | --- |
| Module always loaded, uplink switched | Rejected: the engine runs whenever anything plays (4.1). |
| `pactl load-module module-echo-cancel` | **[S]** pipewire-pulse loads the module into its own process (`module-protocol-pulse/modules/module-echo-cancel.c:118`), the process that also serves every LIVI stream; an engine stall would hit playback. Not chosen. |
| `pw-cli load-module` | **[S]** Loads the module into the `pw-cli` process itself (`src/tools/pw-cli.c:254`; that is what hosted it today); it lives as long as that interactive process. Same thing as the next row, less clean to supervise. |
| **A `pipewire -c call-aec.conf` client per call** | **Chosen.** One process, its own realtime priority, killed at call end, no libpipewire in LIVI, reference is everything the DAC plays (downlink, prompts, music). Checked offline (4.3). |
| Engine inside `livi-gst-host` (downlink as reference) | Lowest overhead (no extra resamplers or stream nodes) and call-only by construction, but: a splice in the uplink pipeline plus a tap in the player (two crates), a ring across threads with a fixed delay to tune (jitter buffer, queue, sink buffer of about 90 ms, ALSA), the call stream is 24 kHz or 16 kHz while the engine is 16 kHz only, and anything the call stream does not carry (navigation prompts) is not in the reference. A larger fork diff that cannot be checked offline. The fallback if the PipeWire path costs clearly more than the engine. |

### 4.3 Quantum and block size

- **[S]** The graph quantum is the smallest latency any follower asks for (`src/pipewire/context.c:1694-1697`),
  clamped to min/max and rounded down to a power of two (`:1830-1837`, `clock.power-of-two-quantum` default true,
  `settings.c:30`). With `min-quantum = 1024`, `max-quantum = 2048` it is 1024 whenever any node asks for 1024 to
  2047 or less, whatever the module requests.
- **[S]** The module takes `node.latency` as its block: `factor = 320*16000/(16000*160) = 2`, block = 320 samples
  (`module-echo-cancel.c:1473-1494`). `process()` consumes exactly one block per call and is called at most once
  per cycle.
- **[V, emulated]** At 1024/48000 a 16 kHz stream gets 341.3 samples per cycle. Block 320: the module logged 1766
  ring overruns in about 20 s. Block 480 (`node.latency = 480/16000`): 1. The DAC stayed at `QUANT 1024` in both.
- So `node.latency = 480/16000`: it never asks for a smaller cycle (1440 frames at 48 kHz, above the minimum) and
  it keeps up. The engine then runs in about two of three cycles, three frames at a time: 16 ms in one go for
  `proven` inside a 21.3 ms cycle, an estimated 8 ms for `fast` **[I]**. This burst is one more reason not to use
  `proven` here.

### 4.4 Design

Files in `audio/aec3-spa/call-aec/` (nothing installed):

- `call-aec.conf`: PipeWire client config holding `module-echo-cancel` with `library.name = aec/libspa-aec-p2000`,
  `p2000.profile = fast`, `node.latency = 480/16000`, `audio.rate = 16000`, mono, monitor mode on `ark_dac`,
  capture from `ark_adc`, `resample.quality = 0`, and `rt.prio = 60` for its data loop.
- `openp2000-call-aec start|stop|status`: `start` launches `pipewire -c` on that file and returns 0 once
  `pactl list short sources` shows `p2000_mic` (default 3 s limit, else it kills the process and returns 1).
- `kernel-boot/k612/research/patches-proposed/aec-0001-call-microphone-helper.patch`, against fork HEAD `11555ee0`,
  5 files, +230/-14, all in `livi-cp`:
  - new `stack/call_mic.rs`: `CallMic`, enabled only if `LIVI_CALL_MIC_HELPER` and `LIVI_CALL_MIC_DEVICE` are set;
  - `setup.rs`: a telephony SETUP that has a microphone port runs `<helper> start` (not waited for);
  - `feedback.rs`: when the stream's audio starts, a call takes `LIVI_CALL_MIC_DEVICE` if the helper has returned 0,
    the configured device if it failed, and waits (re-checked from the existing 250 ms timer in `stack.rs`, up
    to `LIVI_CALL_MIC_WAIT_MS`, default 2000) if it is still starting; every other kind is unchanged;
  - `teardown.rs`: after the call's microphone is closed, `<helper> stop` (reaped in a thread).
- The uplink is opened once per stream, never switched mid-stream: reopening would restart the RTP counters under
  the same key.
- **[V]** In a scratch copy with the fork's toolchain (beta-2026-10-18, `mrlivi-builder:0.1`, no network):
  `cargo fmt --check` clean, `clippy --all-targets` no warnings, `cargo test -p livi-cp` 178 passed (4 new, for
  helper success, failure, missing, timeout); `git apply --check` passes on the fork. The existing test that pins
  the uplink device with the option off still passes.
- **[V, emulated]** `sh audio/aec3-spa/call-aec/test.sh`: PipeWire 1.4.2, WirePlumber 0.5.8 and pipewire-pulse in an
  armhf container with null nodes named `ark_dac`/`ark_adc` and the unit's clock settings: `start` returns 0 in
  289 ms (build host, emulated), `p2000_mic` is listed and can be recorded from, `stop` removes it.

To try it on the unit (text only, each step needs the user's go-ahead): the plugin into `spa-0.2/aec/` (RAM bind
mount as in `audio/aec3-spa/README.md` 3.2), `call-aec.conf` to `/etc/openp2000/`, the helper to a path on the
stick root, the fork built with the patch, and in `livi-core`'s environment
`LIVI_CALL_MIC_HELPER=<path>/openp2000-call-aec LIVI_CALL_MIC_DEVICE=p2000_mic LIVI_CALL_MIC_WAIT_MS=4000`.
Off again: unset the two variables.

### 4.5 Stopping points

- The patch is not applied, the fork was not built for the unit, and nothing was run on the unit.
- No test drives a whole telephony SETUP through the stack with the helper enabled: the option is read from the
  process environment, which the crate's parallel tests cannot set safely. The unit tests cover `CallMic`; the
  stack wiring is covered only by compilation and by the unchanged existing tests.
- `rootfs/files` was not touched; the two `call-aec` files live under `audio/aec3-spa/` until someone decides
  where they ship.

## 5. Unverified, needs the unit

1. CPU of `fast` and `aecm` on the A5 (the figures in section 3 are estimates), and video smoothness in a call.
2. How the far end hears `fast`: echo at normal and high volume, double talk, the constant +6 dB.
3. Whether the cheaper delay search finds the PipeWire path's delay without a hint; if not, `p2000.delay_ms` or
   the default `ds`.
4. Time from `openp2000-call-aec start` to a usable source on the unit, against the gap between the telephony SETUP
   and the first audio. If the helper is slower than `LIVI_CALL_MIC_WAIT_MS` the call runs on the plain microphone.
5. The scheduling class the canceller's data loop gets, and whether `rt.prio = 60` is the right place for it.
6. Quantum 1024 with a 480-sample block against the real ALSA nodes (verified only with null nodes).
7. Microphone level through the mono downmix of the left-only `ark_adc`.
8. Whether the `unsafe-math` library is faster on the A5.
9. Video frame rate during a call on the stock firmware was never recorded, so "video kept running" there rests on
   the operator's report.
