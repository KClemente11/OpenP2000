# Low-latency audio (Siri, calls) behind real time: backlog, clock and fixes

Offline work of 2026-11-24. Nothing here touched the unit. Follows
`livi-realtime-audio-fix.md`, `livi-speech-audio-silent.md` and `livi-audio-cpu.md`.
Fork: `codex/mrlivi-p2000` at `d1dd9d3f`. Labels: **[M]** measured (unit log or reproducer),
**[R]** read in the upstream source (GStreamer 1.26.2, PipeWire 1.4.2, the versions in the stick
root), **[I]** inferred.

Evidence: `kernel-boot/build/k612/logs/session-20261124/`. "Debug log" is
`gst-host-siri-debug.log` (line numbers below), "plain run" is `gst-host-siri.log`,
`livi-core-siri.log` and `pwtop-siri.txt`. In the debug log three pipelines use the element name
`audio-sink`. They are told apart by thread: `0xb602e8a8` is the 24 kHz speech output (prewarmed,
then reused for every Siri stream), `0xb6037120` the 16 kHz one (prewarmed, never used) and
`0xb6033118` the media output (`minreq 5760`).

## 1. Summary

- **Silent with `sync=true` [M+R].** During Siri, 965 of the 996 buffers the speech sink
  rendered were written at ring positions that pipewire-pulse had already played, by more than
  one graph period. Two causes add up:
  1. The buffers reach the sink 0.6 to 9.7 s after their `appsrc` timestamp, against a latency
     budget of 230 ms (971 of 996 later than that). The backlog is upstream of the sink.
  2. The parked output's pulse clock had fallen 5.84 s behind the pipeline clock.
     `audiobasesink` removes such a skew by 1/32 per buffer and resyncs on every step, so the
     write position jumps backwards for seconds.

  Neither `pulsesink` nor pipewire-pulse drops late data. The audio is accepted behind the
  server's read index and replaced by silence. That is why the log shows only 50 "dropping late
  sample" lines, and all 50 belong to the two prewarms.
- **Why the pulse clock loses time [R, magnitude I].** pipewire-pulse advances a playback
  stream's read index, which is what `pa_stream_get_time` reports, only when the stream's process
  callback runs. An underrun does not stop it: with `prebuf=0` it plays silence and advances a
  full period. A cycle that the node misses (an xrun, the `ERR` column of `pw-top`) never
  advances it. The two parked outputs show `ERR` 138 and 133 in the plain run. At 2048 frames,
  138 × 42.7 ms = 5.9 s, the same size as the 5.84 s measured in the debug run. The two figures
  come from different sessions, so this match is **not proven**.
- **Why the chain is behind [M for the location, I for the cause].** The sink had nothing
  pending, and the network feeder ran in real time, so the backlog sits in the `appsrc` queue,
  the jitter buffer or the queue `out`. None of them is bounded in time. The decode chain runs
  at normal priority on the single core, beside video, the UI, the uplink being built and (in
  the debug run) the logging. Once behind, it only catches up when the CPU is idle (7.9 s down
  to 0.7 s over about 13 s, then flat).
- **`sync=false` [R, M in the reproducer].** It plays in arrival order and does not care about
  the clock, which is why Siri is heard again. Nothing bounds its delay: every stall of the chain
  stays as delay to the end of the stream, and the reproducer kept a 1.5 s stall to the end. The
  choppiness has three sources:
  - a cycle in which pipewire-pulse holds less than one period of the stream (it plays what is
    there, pads with silence and moves a whole period on);
  - xruns of the stream node;
  - `pulsesink` keeping up to one server request of audio in its client buffer before it sends
    it.
- **20 ms writes that take about 40 ms [R+M].** Only 47 of 996 writes took 35 ms or more (mean
  8.3 ms). A write that needs server credit waits for the next REQUEST, and pipewire-pulse sends
  one after each graph cycle (42.7 ms at quantum 2048). This is back-pressure, not a slow write.
- **Fix.** Keep `sync=false` on the P2000. Size the sink buffer to the period. Bound the backlog.
  Raise the decode threads' priority. Flush an output when it is reused. Optionally park it
  corked. The patches are in section 6, the settings in section 5.

## 2. Q1: where the backlog forms, and why writes block

### 2.1 What the debug log shows [M]

Tool: `sinklag.py` in the session scratchpad (`.../scratchpad/rt/tools/`). For each render of
the speech sink it computes:
- *lag*: the wall clock (taken from `external` in the skew lines) minus base time plus the
  buffer's running time;
- the ring position against the pulse clock (`rendering at N` / 48000 against `internal`);
- the write time (`rendering at` to `wrote`).

Prewarm, 24 kHz output:
- The pulse stream needed 0.7 s to come up. `acquire` asked for tlength 38400 (line 567) and got
  it at 0:00:19.58 (lines 674 to 678): tlength 21120 (110 ms), minreq 1920, prebuf 0.
- The 25 silence packets reached the sink 4.0 to 4.6 s late. All 25 were dropped as late (from
  line 818).
- One second after the start the pulse clock had moved 0.26 s against 0.88 s of the pipeline
  clock (lines 1282 and 1283).

First reuse:
- The output was reused at 1:33.12 (line 38115). It played two Siri streams of 123 and 96
  packets (lines 38370, 38497, 39181).
- The sink received the **first buffer of the first stream at 1:41.38**, 7.9 s after its
  timestamp (line 39472). Between those times the sink thread logged nothing, so the buffers
  were held upstream of it.
- What the CPU was doing in that window: the uplink pipeline was built and torn down twice
  (`pulsesrc` prepare 1:35.21 to 1:37.52, lines 38220 to 38471, and 1:38.50 to 1:39.28), video
  ran, and the debug logging ran.
- At line 39480: `internal 0:01:15.349`, `external 0:11:58.645`, `cexternal 0:10:37.458`, skew
  **-5.84 s**. Calibrated, the pulse clock is 5.84 s behind the system clock. The raw values
  differ by about 10 min only because they count from different starts.
- Line 39486: resync, then "rendering at 3508780" (73.10 s) while the pulse clock is at 75.35 s.
- Lines 39519 to 39540: the next corrections reset `next_sample` and the position moves
  **backwards** (3494035, 3487039, ...).
- Afterwards: lag 7.9 s down to 1.2 s (line 49735), steps down at each new stream (lines 44014,
  45872, 50120, 54064), then flat at 0.6 to 0.8 s (lines 54064 to 63868). The write positions
  stay 0.45 to 0.5 s behind the pulse clock throughout.
- Totals: 996 renders during Siri. 965 of them were behind the pulse clock by more than one
  period, 971 arrived more than 230 ms late, and the mean write took 8.3 ms.

Plain run (no debug logging):
- 169 packets over the 3.07 s of the first Siri stream (core log 22:42:48.00 to 22:42:51.07). The
  receive thread hands packets over in real time.
- `pw-top`: `ark_dac` at quantum 2048, `ERR` 50. Parked outputs at `node.latency` 4320, `ERR`
  138 and 133. Media at 5760, `ERR` 72. The counts did not grow during the samples.

### 2.2 Mechanisms, from the sources [R]

1. **Late audio is not dropped.**
   - `audiobasesink` drops a buffer only when it maps to sample 0 (`too_late`,
     gstaudiobasesink.c:2229).
   - `gst_pulseringbuffer_commit` writes every position with `PA_SEEK_ABSOLUTE` and does not
     compare it with the read index (pulsesink.c:1438 to 1700).
   - pipewire-pulse accepts a block behind its read index ("underrun, reported on reader side",
     server.c `handle_memblock`) and its process plays silence there (`stream_process`,
     pulse-server.c:1381 to 1420).

   With `sync=true` a late buffer is therefore lost silently, and the backlog upstream does not
   shrink faster than the chain can run.
2. **No element bounds the backlog.**
   - `appsrc` with `block=false` takes every push and only signals `enough-data` above
     `max-bytes` (200 kB, about 40 s of Opus).
   - `rtpjitterbuffer` without `drop-on-latency` pushes in-order packets at once, but whatever the
     downstream thread has not taken stays queued in it.
   - `queue name=out` holds up to 1 s or 200 buffers.
3. **The skew correction is slow and moves the write position.** The moving average is
   `avg = (31·avg + skew)/32` (gstaudiobasesink.c:1454). A correction fires above
   drift-tolerance/2 = 20 ms. Each correction shifts `cexternal` by `avg` and, depending on
   `last_align`, sets `next_sample = -1` (1463 to 1525). A 5.8 s step takes about 180 buffers
   (3.6 s of audio) to absorb, and the position jumps back and forth meanwhile.
   `gst_audio_base_sink_reset_sync` (a flush, new caps) sets `avg_skew = -1`. The next buffer
   then takes the whole skew in one step (1039 to 1045, 1161 to 1163).
4. **The pulse clock is the stream's read index** (`pa_stream_get_time`). pipewire-pulse advances
   `read_index` only in `do_process_done` after `stream_process` has run. With `prebuf=0`, an
   underrun still advances it by a whole period (pulse-server.c:1391 to 1412), so an idle parked
   stream keeps time. A cycle the node misses does not advance it **[R for the read-index rule,
   I for "a missed cycle is not replayed"]**.
5. **Why writes block about 40 ms.**
   - `pulsesink` waits in `commit` until `pa_stream_writable_size` covers one segment
     (pulsesink.c:1546 to 1575).
   - pipewire-pulse grants new space in `stream_send_request`, called after every graph cycle
     and after every received block. The grant is `tlength - requested - queued`, and only when
     that is at least `minreq` (stream.c `stream_pop_missing`).
   - When the stream's server buffer is full (110 ms), the next grant comes with the next
     cycle, up to 42.7 ms later.
   - The writes after a backward resync are fast (0.1 to 0.3 ms): they land behind the read
     index, the server's queued count goes negative and it grants at once.
6. **`pulsesink` keeps part of a request client-side.** It copies into the `pa_stream_begin_write`
   buffer and sends that buffer only when it is full or the next offset does not follow on
   (pulsesink.c:1528 to 1545 and 1652 to 1663). Between commits there is no flush. When the
   grant is larger than one buffer, up to one grant of audio waits in the client while the server
   may run short.
7. **Buffer attributes.** pulsesink's defaults (buffer-time 200 ms, latency-time 10 ms) become,
   in `fix_playback_buffer_attr` with ADJUST_LATENCY:
   - latency `(38400 - 2·1920)/2` = 17280 B = **4320 frames**, which is the `node.latency` in
     `pw-top`;
   - tlength `38400 - 17280` = **21120** (110 ms).

   4320 is above max-quantum, so the graph is clamped to 2048 (42.7 ms). The server holds 2.6
   periods for this stream.

### 2.3 Answers to the candidates in the brief

- **43 ms graph cycle against 10 ms segments and tlength:** yes, this produces the 40 ms writes
  and the granularity of the underruns. It does not produce the backlog.
- **Idle underrun state of a parked stream:** no. With `prebuf=0`, underrun cycles advance the
  clock (mechanism 4).
- **Clock slaving against a pulse clock that stalled while parked:** yes, for the silence with
  `sync=true`. The stall is 5.84 s [M]. Its cause is most likely xruns [I].
- **Something else:** the decode chain falling behind with nothing to drop the stale audio. It
  explains the 0.7 to 9.7 s lag, and it is the part that also hurts `sync=false`.

## 3. Q2: restarting a reused output in step

| option | effect [R] | verdict |
| --- | --- | --- |
| flush on reuse (appsrc FLUSH_START/STOP, running time kept) | drops `appsrc`, jitter buffer and queue contents; resets the jitter buffer; corks and clears the server stream (`pa_stream_flush`); `reset_sync` makes the next buffer take the whole skew in one step | **rt-0001, default on.** Tested [M] |
| cork while parked, uncork on reuse | the parked stream leaves the graph: no xruns, no idle cost, does not pin the period | **rt-0004, opt-in**; needs the flush (the corked clock stands still) |
| drop the queue / reset the jitter buffer alone | partial flush; the sink's skew stays | covered by the flush |
| `provide-clock=false` | no change: in this live pipeline the clock is already the system clock (`pulsesink` cannot provide one before acquire). `audiobasesink` slaves whenever `clock != provided_clock` (gstaudiobasesink.c:2046) | no |
| `slave-method=none` | no correction ever: every xrun leaves the mapping 42.7 ms further off for good | worse |
| `slave-method=resample` | rate-matches the audio clock to the master by regression; a stepping pulse clock makes it hunt | no |
| `drift-tolerance` smaller / larger | more frequent small jumps / later, larger ones | no |
| `alignment-threshold`, `discont-wait` | govern timestamp discontinuities, not clock skew | no |
| `buffer-time` / `latency-time` matched to the period | more server headroom per period; lower latency; segments equal to Opus frames | **yes, for `sync=false`** (section 5) |
| leaky queue with a small bound | stale audio dropped instead of delayed | **rt-0002, opt-in** |

With `sync=true` even a flushed output still steps by one period on every xrun during a stream,
followed by a correction and a resync. On this unit `sync=false` stays the better mode. The
flush helps it too: it clears stale audio and the server buffer, and `next_sample = -1` puts the
first write at `segdone + 1`.

## 4. Q3: `sync=false`, what bounds the delay and what makes it choppy

- **Bound:** nothing. Delay = the server buffer (110 ms) + client hold (at most one grant) + queue
  + jitter buffer + `appsrc`. The last three grow with every stall and never shrink, because the
  input and the output both run in real time.
- Reproducer [M]. Setup: armhf stick root under qemu, null DAC, quantum 2048, pipewire-pulse
  frozen for 1.5 s at the start of a 6 s tone, `GST_DEBUG=2,audiobasesink:5`.
  - Unbounded: all 6.01 s played, and the first and last buffers had the same delay. The stall
    stayed in the stream to its end.
  - With `LIVI_AUDIO_REALTIME_MAX_DELAY_MS=80`: 4.73 s played. The 1.3 s of stale audio was
    dropped within the first second, and the rest ran 1.39 s nearer to real time than the stalled
    head.
- **Choppiness:**
  - server cycles with less than one period queued (a hole of up to 42.7 ms each);
  - xruns of the node (a whole period missing);
  - chain hiccups longer than the server buffer;
  - the client hold (`pulsesink` item 6), which makes the first more likely.

  Halving the period halves each hole. Raising the decode threads' priority removes most of the
  hiccups.
- **Delay budget** with `sync=false buffer-time=100000 latency-time=20000` [R, arithmetic]:
  - tlength 19200 B, minreq 3840 B;
  - latency (19200 - 7680)/2 = 5760 B = 1440 frames, so the graph runs at 1024 (min-quantum, and
    a power of two);
  - server buffer 13440 B = **70 ms** = 3.3 periods of 21.3 ms;
  - total: server 70 + client hold up to 20 + Opus frame 20 + DAC period 21 to 43 + a bounded
    queue of at most 80 = **130 to 150 ms typical, 230 ms worst case** before anything is dropped.

  `buffer-time=60000` gives a 50 ms server buffer (2.3 periods): about 20 ms less delay but less
  headroom. Try it only after the first setting proves clean.

## 5. Recommended settings

### 5.1 Without a rebuild (current binaries; launcher `env` words)

```
LIVI_AUDIO_REALTIME_SINK_ARGS="sync=false buffer-time=100000 latency-time=20000"
LIVI_AUDIO_SINK_CAPS=audio/x-raw
```

- The first line replaces the bare `sync=false`. While a Siri or call stream plays, the graph
  runs at a 21 ms period: the holes are smaller, the server has 3.3 periods of headroom, and the
  delay is about 40 ms lower.
- The second line keeps mono speech mono up to the server. It saves about 2 % of the core
  (`livi-audio-cpu.md` 2.3) and halves the data through pipewire-pulse.
- This gets most of the benefit available without a rebuild. It does not bound the delay after a
  stall.
- Cost: while a low-latency output runs, the graph cycles twice as often. Estimated 1 to 3 % of
  the core [E]. Parked outputs that keep playing hold the graph at 1024 permanently (rt-0004
  removes that).
- Also from earlier notes: `LIVI_UPLINK_OPUS_ARGS="complexity=0 audio-type=restricted-lowdelay"`
  (about 2.5 % in calls).

### 5.2 After a rebuild with the rt patches

```
LIVI_AUDIO_REALTIME_MAX_DELAY_MS=80 LIVI_AUDIO_REALTIME_THREAD_PRIO=5
```

Then, as a separate trial, `LIVI_AUDIO_WARM_PARK=paused`. The warm-output flush is on by default
(`LIVI_AUDIO_WARM_FLUSH=0` turns it off). Priority 5 sits under the receive thread (FIFO 10) and
PipeWire's data loops, which only holds if those are real-time (check 7.2).

## 6. Patches (`kernel-boot/k612/research/patches-proposed/rt-000N-*.patch`, against `d1dd9d3f`, `git am` in order)

| patch | change | default |
| --- | --- | --- |
| `rt-0001-audio-flush-a-parked-low-latency-output-before-it-ta.patch` | `Player::flush()`; a reused warm output is flushed (appsrc FLUSH_START/STOP, running time kept). `realtime_opus_repro` gains `REPRO_PARK_S` | **on**; `LIVI_AUDIO_WARM_FLUSH=0` off |
| `rt-0002-audio-optional-bound-on-the-delay-of-a-low-latency-s.patch` | `LIVI_AUDIO_REALTIME_MAX_DELAY_MS=N`: realtime `queue out` gets `max-size-time=N ms leaky=downstream`, the jitter buffer gets `drop-on-latency=true` | off (pipelines unchanged) |
| `rt-0003-audio-optional-real-time-priority-for-the-low-latenc.patch` | `LIVI_AUDIO_REALTIME_THREAD_PRIO=N`: each streaming thread of a realtime pipeline gets SCHED_FIFO N from its STREAM_STATUS ENTER message. A refusal is logged once | off |
| `rt-0004-audio-optional-paused-parking-of-low-latency-outputs.patch` | `LIVI_AUDIO_WARM_PARK=paused`: parked outputs go to PAUSED (corked); reuse flushes and sets PLAYING | off |

SPDX headers are untouched. Every behaviour sits behind its own variable, and only rt-0001
changes a default (warm reuse is a fork feature). The patches touch only `livi-audio`.

### 6.1 Checks run [M]

- `git am` of the four files onto a fresh clone at `d1dd9d3f`: clean.
- In `mrlivi-builder:0.1`, host architecture:
  - `cargo test -p livi-audio -p livi-cp -p livi-gst-host`: 48, 178 and 99 passed, 0 failed. Six
    new tests in `livi-audio`.
  - `cargo fmt` and `cargo clippy -p livi-audio --all-targets -D warnings`: clean.
- `sh platform/p2000/build.sh tests` with the patched clone: every suite ok (ark-video 19+3,
  arkfb 28, keys 20, core-proto 41, video-player 14+2, ui simulator 25).
- `build.sh app` was **not** run, so as not to overwrite the shared artifacts. The armhf
  `realtime_opus_repro` was built from the patched clone.
- Reproducer runs (`p2000-rtaudio:1`, qemu, null nodes, quantum 2048; tone of 6.0 s):

| run | result |
| --- | --- |
| prewarm, 30 s parked, reuse, no flush (`sync=true`) | 6.02 s heard, 2 dropouts |
| same with flush (rt-0001) | 5.98 s, one continuous run; the pulse clock and the pipeline clock within 26 ms |
| park paused 20 s + flush (rt-0004), `sync=true` / `sync=false` | 6.00 s / 6.00 s (one run) |
| 1.5 s server stall, `sync=false` | 6.01 s heard, stall kept to the end |
| same + `MAX_DELAY_MS=80` (rt-0002) | 4.73 s heard, stale 1.3 s dropped |
| `THREAD_PRIO=5` without / with CAP_SYS_NICE | "refused" logged once / applied; 6.01 s both |

The container's pulse clock does **not** lose time while parked (no xruns under qemu), so the
5.8 s skew of the unit was not reproduced. The flush's one-step correction is read from the
source and not exercised with a large skew.

## 7. Q4: CPU, ranked by expected gain

| # | item | estimate | basis |
| --- | --- | --- | --- |
| 1 | Decode chain at normal priority (rt-0003) and PipeWire's data loops possibly not real-time (rtkit absent, `module-rt` warns) | no CPU saved; removes the cause of the backlog and of node xruns | [I]; check 7.2 |
| 2 | Uplink `opusenc` complexity | about 2.5 % in a call | `livi-audio-cpu.md` 6.2 |
| 3 | Mono speech to the server (`LIVI_AUDIO_SINK_CAPS=audio/x-raw`) | about 2 % | `livi-audio-cpu.md` 2.3 |
| 4 | Two parked outputs that keep playing: each is a node in every cycle (`pw-top` BUSY 0.1 to 0.4 ms per 42.7 ms), and pipewire-pulse sends each a REQUEST per cycle, waking gst-host's pulse main-loop thread about 23 times a second per stream; xruns also accumulate on them | 1 to 2 % [E]; rt-0004 removes it | `pw-top` [M], [R] |
| 5 | libopus parsing `/proc/cpuinfo` per frame | 1 to 2 % in a call | `livi-audio-cpu.md` 6.1 (image rebuild) |
| 6 | Graph at 1024 instead of 2048 while a low-latency stream plays (the price of section 5) | +1 to 3 % [E] | [R] |
| 7 | `gst-device-monitor-1.0`: livi-core keeps `-f` running, and every device add or remove (call canceller nodes, BT) starts two more full runs (`refresh`: Audio/Sink and Audio/Source). Each loads the plugin registry and probes the providers | a burst of roughly 0.5 to 2 s of CPU at call start [E], not a steady load | `livi-core/src/audio_devices.rs` [R]; check 7.6 |
| 8 | 10 ms segments (`latency-time` default): two commit iterations and up to two `pa_stream_write` per 20 ms buffer | < 0.3 % [E]; `latency-time=20000` fixes it | [R] |
| 9 | `pactl subscribe`: idle between events; one wake-up of `pactl` and of livi-core per server event | negligible | [R] |
| 10 | Two `audioconvert`, `volume`, `audioresample` (all pass-through for 48 kHz output), `rtpjitterbuffer` | 0.5 M + 0.6 M instructions per second, under 0.5 % | `livi-audio-cpu.md` 6.3 [M] |
| 11 | Rust feeder: per packet one AES-GCM open, about 4 small heap allocations (`sealed`, payload, `rtp`, `to_vec` in `push_rtp`), one mutex (`RtpSeries`) | well under 0.1 % at 50 packets per second | [R] |

## 8. What to measure on the unit

All checks only read state, are short, and leave nothing running. Each run on the unit needs the
owner's go-ahead.

1. **Is the period loss xruns?** At idle with the outputs parked, then again 60 s later:
   `pw-top -b -n 2 | tail -12`. Note `ERR` of the parked nodes and of `ark_dac`. A later
   `sync=true` reuse logged with `GST_DEBUG=2` shows "correct clock skew" with the first skew.
   Expect skew ≈ ERR growth × period. Compare runs with and without
   `LIVI_AUDIO_WARM_PARK=paused` once rt-0004 is built.
2. **Scheduling classes:**
   `ps -eLo pid,tid,cls,rtprio,comm | grep -E 'pipewire|data-loop|wireplumber|livi|src:src|rtpjitter|out:src|cp-audio'`.
   PipeWire's `data-loop.0` threads should be FF. If they are TS, set `module-rt` up (rt.prio)
   before anything else.
3. **Stream attributes after the 5.1 change:** `pactl list sink-inputs | grep -iE 'latency|buffer|node'`
   during a Siri reply, and `pw-top -b -n 2`. Expect the low-latency node at about 1440 and the
   graph at 1024.
4. **Per-thread CPU during a reply, no `GST_DEBUG`:**
   `top -H -b -d 1 -n 6 -p $(pidof livi-gst-host)` and the same for pipewire-pulse.
5. **Audible result:** the same Siri phrase with 5.1, then with 5.2 after the rebuild. Count
   dropouts in `timeout 8 parec -d ark_dac.monitor --raw --format=s16le --rate=48000 --channels=2 > /tmp/r.raw`
   (`analyse.py` from the earlier reproducer).
6. **Device-monitor burst at call start:** `ps -o pid,etime,time,comm -C gst-device-monitor-1.0`
   twice, a few seconds apart, around the start of a call.

## 9. Open questions

- The xrun explanation of the 5.84 s rests on a size match across two sessions, and on the
  PipeWire rule that a missed cycle is not replayed (read, not verified). Check 8.1 settles it.
- The 8 s hold at the first reuse coincides with the uplink being built twice and with heavy
  logging. CPU starvation of the decode threads is the likely reason but not shown: no
  per-thread figures exist, and the categories between `appsrc` and the sink were not logged.
- Why the warm path was audible with `sync=true` before the kernel had high-resolution timers and
  before min-quantum 1024: not explained. Fewer xruns with the old timing is a guess.
- Whether `LIVI_AUDIO_WARM_PARK=paused` delays the first chime because pipewire-pulse/WirePlumber
  suspend `ark_dac` when no other stream runs. Resume time of the ARK DAC is unknown; measure
  before making it the default.
- Whether the parked outputs' `ERR` keeps growing in normal operation or only during the
  start-up load.
- `pipewiresink` (gstreamer1.0-pipewire is in the image) would skip the pulse protocol hop and
  the client-side hold. It is untested here, and its clock and sync behaviour on 1.4.2 would
  need its own study.
