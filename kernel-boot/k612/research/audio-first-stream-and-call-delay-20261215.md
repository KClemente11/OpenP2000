# Call delay in both directions, and choppiness at the first stream

Offline work of 2026-12-15. **Nothing here ran on the unit.** The owner's reports are from build r6
in the car. Fork branch `openp2000/audio-smooth` (one commit on `openp2000/wired-fix`), patch
`patches-proposed/openp2000-0011`; repository branch `feature/audio-smooth`.

Labels: **[M]** measured with the reproducer below, **[R]** read in the upstream source (PipeWire
1.4.2, GStreamer 1.26.2: the stick root's versions), **[I]** inferred, **[E]** estimate carried
over from an earlier note.

The reproducer runs the armhf stick root under qemu on one CPU of a fast host. Its times are
emulated: only the ratios between them, and whether a delay grows, stays or goes, carry over to
the car.

## The reports

1. The first time a new audio stream starts (the first Siri reply, the first navigation prompt
   while music plays), the system becomes a bit choppy for a moment.
2. On a call, everything was 2 to 3 s late, in both directions: the other person heard the driver
   late, and the driver heard the other person late.

## Call delay

### What the reproducer shows

`call-delay-repro/` (driver scripts) and the fork's `livi-audio/examples/call_delay_repro` run a
call with no phone. The downlink is a 16 kHz Opus click track pushed in real time through LIVI's
own `Player`: one 30 ms click per second, each click's pitch giving its index. The uplink is
LIVI's own Opus `Uplink`. It records a click track that plays into a null sink, then sends it to a
local receiver, which keeps each packet's arrival time and RTP timestamp. A stall is a SIGSTOP of
the whole call process, the way a starved `livi-gst-host` stalls. Settings: r6's launcher values
(`r6.env`), with and without the two bounds below (`new.env`).

| Case | Downlink after the stall | Uplink: clicks at the receiver | Uplink: by RTP timestamp |
| --- | --- | --- | --- |
| r6, 2.5 s stall 6 s into the call | **+2310 to +2440 ms, to the end of the call** (4 runs) | on time (-3 to +17 ms) after a burst of up to 22 packets in 200 ms (10 in steady state) | **2522 to 2575 ms behind, to the end** |
| r6, 2 s stall at the call's start | **the whole call 2.0 s late** (first click 2015 to 2024 ms after its time) | on time | **2038 to 2074 ms behind** |
| bounds on, 2.5 s stall 6 s in | -20 to +110 ms (within the 120 ms bound) | on time, no burst (at most 11 to 12 in 200 ms) | 27 to 33 ms |
| bounds on, 2 s stall at the start | late for the first second only, then on time | on time | 56 to 61 ms |
| bounds on, busy loop on the same CPU, 2.5 s stall | -20 to 0 ms | on time | 63 to 90 ms |
| r6 or bounds on, busy loop, no stall (20 s) | no growth, every click heard | on time, nothing dropped | 38 to 133 ms |

All [M], two or more runs each (the last with `call-delay-repro/cases.sh` as committed). The
downlink bound at 80 ms instead of 120 ms gave -20 to +20 ms after the stall.

### Cause

**Downlink [M].** With `sync=false` (r6) nothing in the chain ever drops late audio. A stall's
backlog stays in the jitter buffer, the output queue and the server's buffer as delay until the
stream ends. The fork already had a bound for this, `LIVI_AUDIO_REALTIME_MAX_DELAY_MS` (a leaky
output queue and `drop-on-latency` in the jitter buffer), but r6 did not set it.

**Uplink [M], with [R] and [I].** On the car side the backlog does not stay. pulsesrc's ring
(200 ms) and libpulse's record queue (`maxlength` = 200 ms) are bounded and drop when full [R].
pipewire-pulse and the canceller module also bound theirs (`module-echo-cancel` rings:
`MAX_BUFSIZE_MS` 100 ms) [R]. Then two things happen:

- What was kept goes out in one burst.
- The audio the server let go never reaches GStreamer. The capture's timestamps count samples, so
  from the stall on they run behind the clock by the time lost. LIVI stamps RTP time one packet's
  worth per packet sent, so the RTP timestamps fall behind real time by that much for the rest of
  the call.

A phone that schedules playback by RTP timestamp sees every packet after the stall arrive "late"
by the stall's length and grows its adaptive jitter buffer to match [I]. The car's own delay is
back to normal, but the far end hears the driver 2 to 3 s late. The phone's jitter buffer itself
is not visible offline.

**Both directions at once [M], cause on the car [I].** One stall of the call's processing delays
both directions by the same amount and keeps both delayed, which is the owner's report. Nothing
in the chain stores seconds of audio on its own: the canceller's rings are 100 ms [R]. What
stalled the call on the car is not known; no log of that call exists. At a call's start, on the
single core, these things run together:

- `openp2000-call-aec` starts the canceller (`pipewire -c`) and polls `pactl list short sources`
  every 0.1 s, for up to 3 s, until `p2000_mic` appears. Each poll is a new pulse client: about
  34 ms of CPU each [M, emulated].
- LIVI's audio device monitor sees the canceller's nodes appear and runs `gst-device-monitor-1.0`
  twice (sinks, then sources). It does the same when they go away. One such refresh cost about
  333 ms of CPU, about 4 times the cold build of the 16 kHz call output (70 to 80 ms) [M,
  emulated].
- The 16 kHz call output, unless prewarmed, and the uplink are built cold.
- WirePlumber runs hundreds of hooks for every new node (`wireplumber-cpu.md`) [E].
- The graph's period changes from 2048 to 1024 when the 10 ms microphone stream starts [R/I].

pipewire-pulse serves its clients from one thread. While it answers the device monitor and the
`pactl` polls, the call's `pulsesink` writes and `pulsesrc` reads wait for it [I]. Any of these
can make a stall; the bounds below make a stall cost a gap of its own length instead of a delay
for the rest of the call.

### Changes

- **Uplink bound (fork, new):** `LIVI_UPLINK_MAX_DELAY_MS`. A packet whose newest sample is more
  than the bound behind the pipeline clock is not sent. If the lateness stays above the bound for
  200 ms, it is time the capture lost, not a backlog that is draining (a backlog drains in tens of
  ms). That time is then counted once: the RTP timestamps and sequence numbers move on by it, so
  the phone sees a gap of lost packets, which it conceals, and the packets after it on time. A gap
  in the capture's own timestamps moves them the same way, including the packets dropped as late.
  Unit tests: `LateGate`, `Gaps`, `skip_frames`.
- **Settings (launcher):** `LIVI_AUDIO_REALTIME_MAX_DELAY_MS=120` (existing switch) and
  `LIVI_UPLINK_MAX_DELAY_MS=200`. 120 ms leaves room over the 100 ms jitter buffer; under a busy
  loop no audio was dropped either way [M].
- **Thread priority (fork, new switch, not on by default):** `LIVI_UPLINK_THREAD_PRIO` raises
  the uplink's streaming threads to SCHED_FIFO, like the existing
  `LIVI_AUDIO_REALTIME_THREAD_PRIO`, which raises the speech outputs only and never media. Both
  stay off. Priority cannot help when the stall is a wait on pipewire-pulse, it competes with
  video, and the bounds already limit the damage. They are car trials (below).

## Choppiness at the first stream

### What is built at a stream's start, and what was ready

Read in the fork [R]:

- A low-latency output (Siri, calls, navigation prompts) is a pipeline with its own pulse
  connection, a format probe stream and the real stream. WirePlumber and pipewire-pulse handle
  each new stream on the same core.
- At the first music stream, `livi-gst-host` built and parked 24 kHz and 16 kHz outputs
  (`LIVI_AUDIO_PREWARM_OPUS_RATES=24000,16000`). A parked output is reused only by a stream with
  the same key: pipeline, payload type, `audioLatencyMs` and device.
- So a navigation prompt (alternate audio, stream type 101, payload type 101) never matched a
  parked output and was always built cold.
- The pool held 2 outputs. A third shape pushed out the oldest, so after a prompt the next Siri
  reply could be cold again.
- Siri before any music found nothing parked.
- The microphone path (pulsesrc, resampler, opusenc) was never prewarmed. The first Siri request
  or call opened the capture device and loaded the encoder's path cold.

In the reproducer [M, emulated], the first output of a process cost 120 to 186 ms of CPU and
+16.6 MB RSS, the first load of GStreamer's plugins and the pulse client. Further outputs cost
46 to 117 ms and +1.7 to +7.8 MB each, and the microphone path 44 to 101 ms and +0.7 to +2.8 MB.
Starting a new stream while music played cost 25 to 39 ms of CPU cold and 10 to 23 ms warm. A
navigation prompt cost 7 to 8 ms cold (after the prewarm) and 2 to 3 ms warm. The reproducer's host is far
faster than the ARK1668: **it showed no gap in the music and none in the new stream, cold or
warm** (0 of 1200 10 ms windows under a quarter of the level). It cannot show the car's
choppiness; it shows where the work is. The choppiness on the car is inferred to be that work
competing with video and the UI on the single core [I].

### Changes

- **One parked output serves every low-latency stream type of its rate (fork, new):**
  `LIVI_AUDIO_WARM_ACROSS_TYPES=1` keys a parked output by its pipeline, rate, channels and device
  only. A reused output rewrites the packets' payload type to its own; streams with the same
  pipeline description had the same jitter buffer anyway. [M]: a payload type 101 stream at
  60 ms took the parked payload type 100 output ("warm output reused, flushed") and played whole.
  This helps only if the phone sends prompts as Opus at a parked rate. No unit log of a
  navigation stream exists, so its format is unknown.
- **Pool size (fork, new):** `LIVI_AUDIO_WARM_MAX` (1 to 4, default 2); the launcher sets 3. The
  two prewarmed outputs stay, and a third shape (a prompt at another rate, or Siri at 48 kHz) no
  longer pushes one of them out.
- **Microphone prewarm (fork, new):** `LIVI_UPLINK_PREWARM=1` builds and runs the uplink's capture
  and encoder once, for 1 s, after the output prewarm at the first music stream. Nothing is sent.
  It uses 40 ms periods, so that it does not shrink the graph's period under the music; not
  checked against a real period change [I]. WirePlumber's node suspend is off on the P2000, so
  the ADC then stays open, as it already does after the first call today.

Not changed: the prewarm still runs at the first music stream, not at session start, because
startup and video come first. Siri before any music is still cold.

### Cost

| What | CPU | Memory | When |
| --- | --- | --- | --- |
| Third parked output | about 0.5 to 1 % while it plays silence [E, `livi-realtime-audio-backlog.md` 1 to 2 % for two] | +1.7 to 7.8 MB RSS [M] | only after a third shape was used |
| Microphone prewarm | 44 to 101 ms once [M, emulated] | +0.7 to 2.8 MB RSS [M] | once, at the first music stream |
| Across-types key | none | none | — |
| Bounds | a clock read and a compare per uplink packet | none | during calls and Siri |

## Settings

All in `openp2000-carplay`; each can be turned off in `/etc/openp2000/carplay.env`, as documented
in `carplay.env.example`:

| Setting | Default now | Off |
| --- | --- | --- |
| `LIVI_AUDIO_REALTIME_MAX_DELAY_MS` | 120 | `=0` |
| `LIVI_UPLINK_MAX_DELAY_MS` | 200 | `=0` |
| `LIVI_AUDIO_WARM_MAX` | 3 | `=2` (r6) |
| `LIVI_AUDIO_WARM_ACROSS_TYPES` | 1 | `=0` |
| `LIVI_UPLINK_PREWARM` | 1 | `=0` |
| `LIVI_AUDIO_REALTIME_THREAD_PRIO`, `LIVI_UPLINK_THREAD_PRIO` | unset | trial: `=5` |
| `LIVI_AUDIO_DEVICE_MONITOR` | unset (on, after 60 s) | trial: `=0` (LIVI's own settings then list no audio devices) |

## Risks

- After a stall, the bounds turn delay into a gap. If the call chain runs slower than real time
  for long (an overloaded core), they drop audio again and again: choppy instead of late.
- The uplink bound assumes that sent audio is normally less than 200 ms behind the pipeline
  clock. It was at most about 45 ms under emulation. If it is more on the unit, packets are
  dropped. The log line `[cp_mic:mic] microphone audio N ms late, dropped` (once per call) and the
  total at the call's end show it.
- If a drain longer than 200 ms is taken for lost time, the RTP timestamps move ahead. The phone
  then sees packets early rather than late; adaptive jitter buffers usually shrink that again
  [I].
- A navigation prompt in another format (PCM, or Opus at 48 kHz) is still built cold the first
  time.

## Car A/B plan (for the owner; every step on the unit needs his approval first)

1. **Build with everything on.** Install it, connect the phone and start music.
   - **Test call with counting:** call someone who counts aloud from 1 to 30, one number a second.
     Repeat each number the moment you hear it. They note whether your echo follows each number at
     once or one or more numbers behind. Do it in the first 10 s of the call and again after a
     minute. Listen for: the call starting in step; a hiccup becoming a short gap (fine) instead
     of a lasting lag (the old fault); no regular choppiness in either direction.
   - **Logs:** `openp2000-carplay logs core 400 | grep -E 'cp_mic|cp_audio'`. Look for
     "microphone audio ... late, dropped", "the capture lost ... ms", "warm output reused" and
     "cold low-latency output".
   - **First streams:** the first Siri after a cold start before any music (still cold); Siri
     after music has played; the first navigation prompt while music plays; a second prompt; Siri
     after a prompt. Listen for a hiccup in the video, the music or the speech at each one.
2. **If the call still lags:** add `LIVI_AUDIO_DEVICE_MONITOR=0` to carplay.env and repeat the
   counting call. Then add `LIVI_AUDIO_REALTIME_THREAD_PRIO=5` and `LIVI_UPLINK_THREAD_PRIO=5`,
   and repeat it.
3. **If the call is choppy where r6 was only late:** turn off one bound at a time,
   `LIVI_UPLINK_MAX_DELAY_MS=0`, then `LIVI_AUDIO_REALTIME_MAX_DELAY_MS=0`, to find which one
   drops.
4. **If the start of music now hiccups:** set `LIVI_UPLINK_PREWARM=0`.

## Checks run

- The fork's `livi-audio`, `livi-output` and `livi-cp` unit tests, and clippy `-D warnings` on
  those crates, in `mrlivi-builder:0.1`.
- `git am` of 0001 to 0011 onto `6f08c8c8` gives the fork commit's tree.
- The reproducer cases above (`call-delay-repro/cases.sh`).
- `python3 -m unittest discover -s tests` (55 tests, OK). CI's offline shell suites in a Debian
  container: 9 of 10 pass, as does `call-aec/test-settings.sh`. `test-webui-outside.sh` and
  `make -C webui test` fail there in the same way on the base commit (the container's
  environment, not this change); they were not run in CI's own environment.
- `RELEASE_CACHE=$PWD/release/cache sh release/build-release.sh` of commit 16e7890 (the commit
  that added this note): rc 0. Gates: kernel size, kernel id against its device tree,
  `check-ubi.py` 50 ok and 0 failed, root 625 of 688 PEBs, update tokens. `check-inside`: 0
  failed checks, including the new launcher settings and a carplay.env line turning one off.
  SHA-256: `zImage` 2edd52ab16b8adcdc293ee174b0170e7a9237171c3bf3a431c5d7adda6f10b41,
  `rootfs.img` 0e3efd27609d4b8e8ae9402453006553d786c406b93989b5d7fec6debd6503d3, `update`
  fd4c7328b55789ea720829f7983ba47ca6342096da4bf9ce2f06136ad667679e. Built, not installed: no
  step of this work touched the unit.
