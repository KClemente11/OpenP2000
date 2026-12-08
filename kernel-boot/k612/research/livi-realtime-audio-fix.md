# CarPlay Siri audio silent: reproducer, cause and fix

Follow-up to `livi-speech-audio-silent.md`. Nothing here touched the unit.
Labels: **[measured]** (run or counted here, from the device log or the
reproducer), **[read]** (code or GStreamer source), **[inferred]**.

Fork: the OpenP2000 fork of LIVI, branch `codex/mrlivi-p2000`, base `d5548497`. The patch is
in the session scratchpad as `mrlivi-rtaudio.patch` (applies with
`git apply --index` on a clean `d5548497` checkout) and is not committed.

## 1. What the device log shows (`siri-gst-speech.log`)

Scripts: `jb.py` (per jitter buffer: packets in and out, RTP step, clocksync
results) and `gaps.py` (per-buffer time in the decode chain), both in the
scratchpad's `tools/`.

- **The phone stamps Opus RTP at the stream rate, not at 48 kHz [measured].**
  Each of the six speech jitter buffers sees exactly 480 RTP ticks per packet
  (321 of 321, 320 of 320, ...). That is 24 000 ticks per second of arrival
  time (24 067, 23 992, 24 036, 23 998, 24 017, 24 023). The format was
  `0x20000000` (24 kHz) in every speech SETUP of these sessions. LIVI's caps
  say `clock-rate=48000`, so the jitter buffer counts 10 ms per 20 ms packet
  (`send_diff 0.010` per packet, `calculate_packet_spacing 0.010`). Media
  (AAC, `0x800000`): 1024 ticks per packet, about 47 950 ticks/s, correct. The
  phone starts each stream's timestamps at 0 (`resync ... rtptime
  24:51:18.485333333` = 2^32 / 48 000).
  Consequence [measured]: `out + 100 ms < time, reset jitterbuffer and discard`
  116 times in the log (27 in one 6 s utterance). The output timestamps run at
  half speed between resets, so every `clocksync` wait comes back late by 1.9
  to 4.4 s. For `0x40000000` (48 kHz) no packet capture exists, so whether the
  phone counts 960 ticks per packet there is **not measured**.
- **The decode chain falls behind real time during Siri [measured].** Per
  buffer, from the jitter buffer's push to `clocksync`: median 12 ms for
  speech against 2.4 ms for media in the same run. For every speech stream,
  the first buffer takes 1.5 to 1.9 s (opusdec negotiation, then pulsesink
  creating its stream; media: 0.5 s). The `appsrc` thread hands packets to
  the jitter buffer in 50 to 100 ms clumps. The uplink's `pulsesrc` drops
  samples ("Can't record audio fast enough") in the same seconds. Throughput:
  134 of 322 packets in 6.4 s (about 42 %). Reading [inferred]: the gst-host
  threads do not get enough CPU while Siri runs. The uplink (resample
  48 kHz stereo to 24 kHz mono, then `opusenc` at its default complexity 10)
  only runs then, and so does the full-rate Siri animation on the screen.
  This is not proven: no per-thread CPU figures exist from the unit.

## 2. Reproducer (no phone, no unit)

The stick root image (`p2000-root.sqsh`: GStreamer 1.26.2, PipeWire 1.4.2,
WirePlumber, pipewire-pulse) is imported as the armhf docker image
`p2000-rtaudio:1` and run under qemu-user on the arm64 host. PipeWire gets
`90-repro-null.conf` in place of `50-p2000-ark.conf`: null sink `ark_dac`
(driver, 48 kHz S16LE stereo), null source `ark_adc`, quantum forced to 2048.
`pw-top` confirmed it: quantum 2048, the player's sink-input at
`node.latency 4320/48000`, the same value as on the unit.

The new example `livi-audio/examples/realtime_opus_repro.rs` drives LIVI's own
`Player`, so the pipeline string, `appsrc do-timestamp`, caps and push path are
identical to gst-host's. It encodes a 440 Hz tone at 24 kHz mono with
`opusenc`, wraps each 20 ms frame like the phone does (PT 100, timestamps from
0, +480 per packet), and pushes in real time, or slower with `REPRO_PACE_MS`.
Bursts come from `REPRO_BURST`. `REPRO_UPLINK=1` runs the microphone uplink
pipeline as well. `parec` records `ark_dac.monitor`, and `analyse.py` counts
the 10 ms windows that hold the tone. `PULSE_STALL_MS` freezes pipewire-pulse
as the stream starts, which reproduces the unit's slow pulse stream set-up.

Commands (scratchpad):

```
tools/build-repro.sh                       # armhf build in mrlivi-builder against the stick-root sysroot
repro/run.sh TAG [VAR=VALUE ...]           # one run; BIN=..., DOCKER_CPUS=... optional
python3 tools/jb.py repro-out/TAG.gst.log  # jitter buffer and clocksync summary
```

"Old" below means the `d5548497` pipeline. It runs as the patched binary with
`LIVI_OPUS_RTP_CLOCK_RATE=48000`, or as the binary built before the sink
change. "Clock only" is the timestamp fix alone. "New" is the full patch.
There are 6.0 s of tone in every run [measured]:

| Scenario | old | clock only | new |
|---|---|---|---|
| real-time delivery, uplink on, bursts of 5 | 6.01 s | 6.01 s | 5.87 s |
| chain at 0.71x real time (`PACE 28`) | 5.80 s | 4.52 s | 6.11 s |
| chain at 0.59x (`PACE 34`) | 3.72 s | n/a | 6.19 s |
| chain at 0.5x (`PACE 40`) | 3.40 s (other run 1.30) | 0.68 s (other run 1.19) | 6.22 s |
| 2.3 s stall at stream start, then real time | 5.29 s* | 5.34 s* | 3.81 s* |
| **device-like: 2 s start stall + chain at 0.45x** | **2.52 s** | n/a | **5.44 s** |
| old pipeline + `LIVI_AUDIO_REALTIME_SINK_ARGS=sync=true`, 0.5x | 6.42 s | | |

\* The recording also freezes while pipewire-pulse is stopped. The figures
compare the variants with each other only.

Reading:
- With enough CPU, the old pipeline plays the tone completely, wrong clock
  rate included [measured]. The timestamp bug alone does **not** silence the
  stream. It does make the jitter buffer reset (24 resets in 6 s, the same as
  on the unit) and keep `clocksync` permanently late.
- When the chain delivers slower than real time, the old `pulsesink sync=false`
  loses most of what does arrive. At 0.5x, all 301 packets go through the
  sink, yet only 1.1 to 3.4 s of 6 s is heard [measured]. Mechanism
  [read + measured]: pulsesink asks for `prebuf = 0`, so the server keeps
  playing through an underrun. pulsesink writes with `PA_SEEK_ABSOLUTE` at the
  sink's next sample. `segdone` follows the server's read index only through
  timing updates, so after each underrun the next write lands behind the read
  index and is dropped. With a 2048-frame server quantum that is up to 43 ms
  per cycle. A starved low-latency stream therefore goes nearly silent
  instead of choppy. Media has a 1 s jitter buffer and a 300 ms sink buffer,
  so it never runs dry.
- With `sync=true` (no `clocksync`), the base sink realigns to the clock after
  a gap, and everything that arrives is heard (6.2 s of 6.0, counted in 10 ms
  windows). The trade-off [measured]: a backlog that piles up behind a stall
  at stream start arrives late and is skipped (3.81 s against 5.29 s). In the
  device-like case the net effect is still 5.44 s against 2.52 s.
- Limiting the whole container's CPU (`DOCKER_CPUS=0.3`) also gave silence
  for both pipelines. That starves PipeWire too (on the unit PipeWire runs at
  real-time priority) and varied from run to run, so it is not used as
  evidence.
- The reproducer never got as close to total silence as the unit (old,
  device-like: 2.5 s of 6). Remaining differences: real ALSA `ark_dac`/`ark_adc`
  (two `hw:0,x` PCMs, capture without its own bit clock) against null nodes;
  qemu timing against a Cortex-A5; the unit's video load; its exact
  throughput pattern.

## 3. Cause

1. **Bug, generic, measured:** Opus RTP from CarPlay is stamped at the
   stream's sample rate (24 kHz for `0x20000000`), but LIVI declares 48 kHz.
   The jitter buffer resyncs every few packets and its output runs seconds
   late. Confidence high.
2. **Silencing mechanism, generic, reproduced:** the realtime chain ends in
   `clocksync ! ... ! pulsesink sync=false` with small buffers. As soon as the
   chain cannot keep up, the sink underruns, and pulse(pipewire-pulse) drops
   the late writes. The result is silence, not stutter. Confidence high for
   the mechanism. Medium that it is what the unit hits.
3. **Trigger on the unit, inferred:** the speech decode chain runs at about
   42 % of real time during Siri, with a 1.5 to 1.9 s set-up stall per
   stream. The likely reason is CPU contention in gst-host: uplink resampler
   and `opusenc` complexity 10, plus video. Not verified. The device facts
   say 25 to 75 % idle, which argues against plain saturation. Per-thread
   figures are needed.

Hypotheses from the brief: (a) the playback and uplink pipelines are separate
`gst::Pipeline`s with their own clocks [read], so no shared or starving clock.
With appsrc live, the pipeline clock is the system clock, because pulsesink
cannot provide one before its ring buffer is acquired [read; the skew-slaving
warnings in the reproducer agree]. (b) confirmed (cause 1). (c) clocksync
lateness is a symptom of (b) and of the stalls, not a cause by itself
[measured]. (d) the quantum 2048 makes the underrun loss bigger [read]. The
sink buffer sizes do not matter, as already found on the unit. (e) no
half-duplex logic exists [read]. Uplink CPU load is the remaining suspect
[inferred].

## 4. The fix (patch against `d5548497`)

- `livi-cp/src/stack/setup.rs`: an Opus stream is opened with `clock_rate` =
  the format's Opus rate (16/24/48 kHz) instead of a fixed 48000. The feedback
  `sampleRate` to the phone is unchanged.
- `livi-audio/src/stream.rs`: `opus_timestamp_scale()` and
  `scale_rtp_timestamp()` (wrapping multiply, so wraps stay exact).
- `livi-audio/src/player.rs`:
  - Opus caps always say `clock-rate=48000`, the only rate `rtpopusdepay`
    accepts [measured with gst-inspect in the image]. Each packet's timestamp
    is multiplied onto that clock on push.
  - Realtime streams that come through the RTP jitter buffer (Opus, AAC-LC)
    drop `clocksync` and use `pulsesink sync=true`. Media and realtime PCM are
    unchanged.
  - Logged in gst-host.log: `[cp_audio:Opus] Opus RTP stamped at N Hz,
    timestamps xK` and, at teardown, `[cp_audio:...] N RTP packets pushed`
    (the per-stream counter the earlier analysis missed).
- Diagnostic environment switches, read by gst-host (inherited from core):
  - `LIVI_OPUS_RTP_CLOCK_RATE=48000`: restores the old timestamp handling.
  - `LIVI_AUDIO_REALTIME_SINK_ARGS=sync=false`: restores the old sink sync.
    Later properties win; `clocksync` stays removed.
  - `LIVI_AUDIO_REALTIME_LATENCY_MS=N`: realtime jitter-buffer depth.
  - `LIVI_UPLINK_OPUS_ARGS="complexity=0"`: extra `opusenc` properties for
    the microphone.
- Example `realtime_opus_repro` (the reproducer). New tests: scale and wrap,
  48 kHz caps, sink sync, pipeline shape, and SETUP opening Opus at
  24000/48000/16000 per format.

Microphone: no code change needed. The config key is `audioInputDevice` in
LIVI's `config.json`: set `"audioInputDevice": "ark_adc"`. An empty value
means the server's default source [read]: the default is `Some("")`
(`livi-core-proto/src/config.rs:434,523`). `carplay.rs:435` passes it on,
`setup.rs` puts it in `MicRequest.device`, and `livi-gst-host/src/audio.rs:144-147`
maps `""` to `None`. `player/uplink.rs` sets `pulsesrc device` only for
`Some`. In the container the default source was `ark_dac.monitor`. On the
unit, `ark_adc` is a real `Audio/Source` and may well be the default already,
which fits Siri hearing the user [inferred]. Setting it explicitly removes
the doubt.

## 5. Checks run

- `cargo test -p livi-audio -p livi-cp -p livi-gst-host`: 39 + 174 + 99 passed,
  0 failed. `cargo fmt --check` and `clippy --all-targets` are clean for
  livi-audio and livi-cp [measured].
- `platform/p2000/build.sh tests` and `app`: see the build section below.

- `platform/p2000/build.sh tests`: 10 test binaries ok, 0 failed. `build.sh
  app`: rc 0 [measured].

Build of the patched tree (armhf, stick-root sysroot). It is in the shared
`.local/mrlivi-build/artifacts/openp2000-app/` and copied with `SHA256SUMS` to
`<session scratch directory>/rtaudio-artifacts/`
(the patch, reproducer scripts and logs are in the same scratchpad):

```
b23e8695307711a51ba7a6c46ace802874f98ff1a4dca629c01813ba6cea7102  livi-core
3b4acb1cef2ab253060d38c3bdffdd09d8fd34de914e140c4bb2019ff105fe77  livi-helperd
6b97a2e58198ae93e91acfbefb8cdeed009956bab3ad30cc79051a7b3b9166d9  livi-gst-host
8166fe792cc96ff3fa214add5168ea97eea94fb349ab92b24f8440f01f5e4f70  openp2000-keys
da60bf3043d956ceb6342900369735396e317cabfccaec3247a044b519f9e0d3  arkfb_smoke
a4870e2c344d6148a3bf484bf0c5d18f6043a3ee2062c561867161b0d4ba715e  realtime_opus_repro
80c4cff127d2b5ea3dff5783693dfe62744a984a12e28cad0dbbdb25f3c9d0f9  mrlivi-rtaudio.patch
```

## 6. On-device verification (owner's go-ahead needed for every step)

1. Install the new `livi-core` **and** `livi-gst-host` together. Core sends the
   24 kHz rate and gst-host rescales. With only gst-host replaced, the rate
   stays 48000 (x1) and only the sink change applies. Set
   `"audioInputDevice": "ark_adc"` in `config.json`. Keep the 4 MiB
   `rmem`/`tcp_rmem` settings. No `GST_DEBUG` for the first test.
2. Say "Hey Siri" or press the voice button. Listen for the chime and the
   reply. In `<user_data>/log/gst-host.log`, expect `Opus RTP stamped at 24000
   Hz, timestamps x2` per speech stream and `N RTP packets pushed` at
   teardown.
3. During a reply: `timeout 8 parec -d ark_dac.monitor --raw --format=s16le
   --rate=48000 --channels=2 > /tmp/siri.raw` and copy it back. Count non-silent
   10 ms windows with `analyse.py`.
4. If the reply is audible but choppy, it is CPU. During a reply, run
   `top -H -b -d 1 -n 8 -p $(pidof livi-gst-host)` and the same for pipewire and
   pipewire-pulse. Then restart LIVI with
   `LIVI_UPLINK_OPUS_ARGS="complexity=0"` and compare. Also try
   `projectionFps` 30 against 60.
5. To tell the two changes apart (one restart each, same Siri phrase):
   `LIVI_OPUS_RTP_CLOCK_RATE=48000` (timestamp fix off),
   `LIVI_AUDIO_REALTIME_SINK_ARGS=sync=false` (sink fix off),
   `LIVI_AUDIO_REALTIME_LATENCY_MS=300` (deeper jitter buffer).
6. Zero-rebuild check with the old build `d5548497`:
   `LIVI_AUDIO_REALTIME_SINK_ARGS=sync=true`. In the reproducer this alone
   turned 0.5x delivery from 1.3 to 3.4 s into 6.4 s of 6.

## 7. Unknowns

- Whether the phone stamps `0x40000000` streams at 48 kHz (960 per packet).
  The fix assumes the format rate. If not, `LIVI_OPUS_RTP_CLOCK_RATE` shows it,
  and a debug capture with `rtpjitterbuffer:5` gives the step.
- The unit-side reason the chain runs at about 42 % of real time (CPU source
  not measured). If it is CPU, the patch turns silence into audible, possibly
  choppy speech. The CPU budget must then be fixed (encoder complexity,
  priorities, video).
- With `sync=true`, audio that queues behind a set-up stall at stream start
  is skipped. On the unit that stall was 1.5 to 1.9 s, so the start of the
  chime may be cut. Pre-creating the sink, or a silent live mixer branch, is
  the follow-up if that is heard.
- Realtime PCM (telephony) keeps the old sink and could hit the same underrun
  loss. Not tested.
- The `sampleRate=48000` feedback the phone gets for Opus streams is
  unchanged. Whether the phone expects the stream rate there is unknown.
