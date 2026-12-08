# CarPlay music path: cost per stage and what to remove

Offline work of 2026-11-24. Nothing here touched the unit. Fork: `codex/mrlivi-p2000` at `b9c489e1`.
Follows `livi-audio-cpu.md` and `aac-decoder-ffmpeg.md`, and the per-thread figures of the fourth CarPlay session
(`docs/KERNEL_612.md`, `kernel-boot/build/k612/logs/session-20261124b/`).

Labels: **[M]** measured offline (instruction counts under qemu, see section 6), **[R]** read in the source
(GStreamer 1.26.2, the stick root's version, and the fork), **[U]** measured on the unit,
**[E]** estimate.

## 1. Summary

- **The `volume` element runs its slowest path all the time [M+R].** `gstvolume.c` (`volume_transform_ip`) takes the
  per-sample path whenever a control binding is attached to `volume`, disabled or not. In that path the controller
  writes one `gdouble` gain per sample and the samples are scaled in double precision. ORC has no NEON form for
  doubles, so the C fallback runs (`_backup_volume_orc_process_controlled_int16_2ch`).
  - LIVI attaches the binding when it builds the player and only disables it. Music defaults to level 0.95, so the
    element is never passed through.
  - Cost: 5.4 M instructions per second of audio. That is 12 % of the music thread with `faad` and 22 % with
    `avdec_aac`.
  - **It is also a bug.** The disabled binding keeps feeding its last ramp value. After any duck, a direct volume
    setting other than 1.0 is not heard. In the real `Player`, a duck to 0.3 followed by a direct 0.9 stayed at 0.30.
- **With `avdec_aac` and the fixed S16 output, the conversion costs about as much as the decoder [M].** The first
  `audioconvert` converts planar F32 to S16 by way of F64, with TPDF dither. It runs in C fallbacks:
  `setup_dither_buf`, `_backup_audio_orc_unpack_f32`, `_backup_audio_orc_double_to_s32` and `do_change_layout`
  together cost 6.2 to 6.6 M/s, against 7.7 M/s for the decoder.
  - This explains the unit's result [U]: the decoder became four times cheaper, but the thread only went from 14 %
    to 11 %.
- **The core does not forward the CarPlay audio [R].** `livi-core` opens the stream with `fed: false`.
  `livi-gst-host` receives and decrypts the UDP itself (`cp-audio-rx`). So the 6 % in livi-core's `tokio-rt-worker`
  during music is something else (section 4); it is not explained here.
- **Fixes:**
  - `mu-0001`: the controller is attached only while a ramp runs. It is removed when the ramp ends, and a direct
    setting removes it at once.
  - Launcher setting `LIVI_AUDIO_SINK_CAPS=audio/x-raw`. The env variable already exists (`audio-0001`); the
    launcher does not set it.
  - `mu-0002`: a phone-free music reproducer.
- **Effect on the music thread [M]:** together with `LIVI_AUDIO_AAC_DECODER=avdec_aac`, instructions fall from
  24.8 to 13.1 M/s (−47 %). Against today's default `faad`, they fall from 43.5 to 13.1 M/s.
- **Expected effect on the unit [E]** (section 5):
  - `avdec_aac` (11 % today): 2 to 5 points of the core.
  - Against the `faad` default (14 %): 5 to 8 points.
  - `mu-0001` alone with `faad`: 1 to 2 points.

## 2. Cost per stage

Streaming thread `rtpjitterbuffer0:src`, millions of guest instructions per second of a 256 kbit/s AAC-LC 48 kHz
stereo stream, fed in real time (47 packets per second). The figures come from the C harness, except the last block.
All are relative (section 6).

| stage | faad | avdec_aac | avdec_aac_fixed | how it was isolated |
| --- | --- | --- | --- | --- |
| decoder (incl. `lrintf` for faad) | 33.8 | 7.7 | 14.1 | per library |
| conversion to the fixed S16LE/48000/2 (first `audioconvert`; dither, F32→F64→S32→S16, planar→interleaved) | 0 (faad gives S16) | 6.2 (2.2 of it TPDF dither) | 2.2 | `anycaps` vs fixed caps, per function |
| `volume` controlled path (binding attached, level 0.95) | 5.6 | 5.6 | 5.6 | binding vs no binding |
| the same after a ramp (binding enabled) | 6.3 | 6.3 | 6.3 | `faded` run |
| `volume` plain gain at 0.95 (ORC NEON) | 0.3 | 0.2 | 0.7 (S32, C fallback) | 0.95 vs 1.0 without a binding |
| `clocksync sync=true` | 0.2 (+190 `clock_gettime`/s) | 0.3 | 0.3 | without `clocksync` |
| passthrough `audioconvert` ×2, `audioresample`, `volume` at 1.0 | 1.1 | n/a | n/a | down to `decoder ! caps ! queue` |
| appsrc → jitter buffer → depay → `aacparse` → buffers, locks | 1.8 | 3 to 4 | 3 to 4 | remainder |
| **thread today (b9c489e1, fixed caps)** | **42.9** | **24.4** | **27.3** | |
| with `mu-0001` | 37.3 | 18.8 | 21.7 | |
| with `mu-0001` + `LIVI_AUDIO_SINK_CAPS=audio/x-raw` | 37.3 | **12.6** | 19.5 | |
| **real `Player` (`music_repro`, PipeWire null sink, one duck in 20 s): b9c489e1 / mu-0001 / + caps** | 43.5 / 38.1 / – | 24.8 / 19.3 / **13.1** | | |

Other threads, real `Player` [M]:

| thread | cost | notes |
| --- | --- | --- |
| `appsrc` (`src:src`) | 0.43 M/s | |
| `out:src` (`queue` → `pulsesink`) | 0.55 M/s | 47 writes/s |
| pulse client main loop | 0.37 M/s | |
| pipewire-pulse data loop | 0.2 M/s for an S16 stream, 1.0 M/s for F32 | So `audio/x-raw` moves 0.8 M/s to the server and saves 6.2 M/s in the host. |
| main thread of the harness | 3 M/s | Mostly start-up; its shared-library loading is not steady-state work. |

### 2.1 Suspicions from the brief

| | suspicion | result |
| --- | --- | --- |
| a | the volume binding stays active after a fade | **Confirmed, and worse** [M+R]. The controlled path runs whenever a binding is *attached*, so it runs from the first buffer. A disabled binding does not prevent it. Level 1.0 escapes it only because `has_active_control_bindings` lets the element pass through. Functional bug as above. |
| b | the first `audioconvert` goes to F32/F64 for `volume` and the second converts back | **Refuted for faad**: S16 goes straight through and both converters are passthrough. **For avdec_aac** the first converter does the whole F32P→S16 conversion (through F64 with dither, C code), and the second is passthrough. |
| c | `audioresample` not passthrough | **Refuted** (48 kHz in, 48 kHz out). |
| d | visualizer probe | **Refuted**: one atomic load per buffer while off. The spectrum is requested only on the UI's Media page. |
| e | per-packet copies, locks, forwarding | **Refuted as a cost.** The core does not forward CarPlay audio (`fed: false`, `livi-core/src/carplay.rs`). In gst-host, each packet costs one AES-GCM open plus three small heap copies (`livi-audio/src/stream.rs`) and one more in `reframe_aac`. At 47 packets/s that is the unit's 1 % in `cp-audio-rx`. The `appsrc` thread costs 0.43 M/s. Jitter-buffer timers: the thread makes 187 `clock_gettime` and 98 futex calls per second, with `clocksync`. |
| f | GStreamer debug left on | **Refuted**: the launcher sets no `GST_DEBUG`, and the env example has it commented out. |
| g | something per sample or per 10 ms | Per sample: only the two C paths of section 1. Nothing runs per 10 ms in the chain. The gst-host main loop wakes every 20 ms for the visualizer, which does no work while off. |

ORC [M]: under `-cpu cortex-a7`, ORC JIT-compiles NEON code (`orcexec.*` mappings) for its integer and F32
functions. Its NEON backend has no double-precision opcodes, so every F64 function runs its `_backup_*` C fallback.
The unit should behave the same: it has NEON, and Debian's liborc 0.4.41 detects it from the hardware
capabilities. Unverified on the unit (section 7, item 4).

## 3. Patches (`patches-proposed/mu-000N-*.patch`, against `b9c489e1`, `git am` in order)

| patch | change | default |
| --- | --- | --- |
| `mu-0001-audio-attach-the-volume-controller-only-while-a-ramp.patch` | New `livi-audio/src/player/fade.rs` (`Fader`). The binding is attached when `set_volume(level, ms > 0)` starts a ramp, and removed by a buffer probe on `volume`'s sink pad once a buffer starts at or after the ramp's end. The end value is then set as the plain property. A direct setting removes the binding at once. A new ramp replaces the old control points instead of adding to them. The probe holds the fader weakly, so there is no reference cycle. `player.rs`: −23/+19 lines. | **On** (a bug fix that helps every LIVI host). |
| `mu-0002-audio-phone-free-reproducer-for-the-music-output.patch` | `livi-audio/examples/music_repro.rs`: ADTS file → CarPlay-shaped RTP → the real `Player`, with scheduled volume changes (`REPRO_VOLUME=at_ms:level:ramp_ms,...`). | Example only. |

SPDX headers are kept. Only `livi-audio` changes.

Launcher (not edited; `rootfs/**` belongs to other work). Add to `/etc/openp2000/carplay.env`:

```
LIVI_AUDIO_AAC_DECODER=avdec_aac
LIVI_AUDIO_SINK_CAPS=audio/x-raw
```

The second line also keeps mono Opus speech mono up to the server (`livi-audio-cpu.md` 2.3). Not made a fork
default: the fixed S16 shape is upstream LIVI's choice for every host.

Rejected:
- `audioconvert dithering=none`: it saves only the 2.2 M/s of dither, and the F64 C path stays. The raw caps remove
  all of it.
- Dropping `clocksync` or the passthrough elements: 1.3 M/s in all, and `clocksync` paces the `sync=false` sink.
- Cheaper packet reception: below 1 %.

### 3.1 Checks run [M]

- `git am` of both files on a fresh clone at `b9c489e1`: clean.
- In `mrlivi-builder:0.1`, with a private `OPENP2000_BUILD` (copies of the shared cargo/rustup caches):
  - `cargo test -p livi-audio -p livi-gst-host -p livi-cp`: see 3.2.
  - `cargo fmt --check -p livi-audio`: clean.
  - `cargo clippy -p livi-audio -p livi-gst-host --all-targets -D warnings`: clean.
  - Four new tests in `fade.rs` run against a test object with a controllable `gdouble` property. They check:
    - the ramp drives the property and the binding is gone after the end;
    - a direct setting drops a running ramp and is kept, also against `sync_values`;
    - a new ramp starts from the present level and replaces the old end.
- `sh platform/p2000/build.sh tests` with `OPENP2000_SOURCE` set to the patched clone and a private `OPENP2000_BUILD`:
  see 3.2.
- `music_repro`, built for armhf from `b9c489e1` (example file only) and from the patched tree, ran in the stick root
  with PipeWire 1.4.2, WirePlumber and pipewire-pulse. The DAC was replaced by a null sink with the same name and
  quantum limits; the `ark_dac` monitor was recorded.
  - Level per second relative to a reference run, with a duck to 0.3 over 500 ms at 2.0 s and a direct 0.9 at 4.5 s:

    | build | per-second level |
    | --- | --- |
    | `b9c489e1` | `1.00 1.00 0.56 0.30 0.30 0.30 0.30 0.30` |
    | `mu-0001` | `1.00 1.00 0.56 0.66 0.90 0.90 0.90 0.90` |

  - Under the profiler, with level 0.95 and a duck and release in 20 s, the music thread went from 43.5 to 38.1 M/s
    (faad). The controlled path was left only while the two ramps were applied (0.55 M/s on average).
- Not run: `build.sh app` (shared artifacts left alone), and anything on the unit.

### 3.2 Test results

- `cargo test`:
  - `livi-audio`: 52 passed, including the 4 new tests (48 before).
  - `livi-cp`: 178 passed.
  - `livi-gst-host`: 99 passed.
  - 0 failed.
- `build.sh tests`: exit 0, every suite ok:
  - ark-video: 19 + 3;
  - arkfb: 28;
  - keys: 20;
  - core-proto: 41;
  - video-player: 14 + 2;
  - ui simulator: 25.

## 4. livi-core `tokio-rt-worker` (6 % while music plays, 1 % idle) [R, not measured]

This is not audio forwarding. A source read (static only) found the most likely candidate in the Now Playing path:
- Every `nowplaying` or `albumart` event from the phone runs `Projection::publish()` (`livi-core/src/projection/cp.rs`,
  end of the event handler). That calls `Hub::update` (`livi-core/src/hub.rs`).
- `Hub::update` serialises the whole `State` with `serde_json::to_value`, including the base64 album artwork, diffs
  it against the previous value, and clones the `State` into the watch channel.
- About seven watchers then wake. Among them, `state_files` writes `media.json` with `to_string_pretty`, artwork
  included, as a temporary file plus a rename, on every elapsed-time change (`state_files.rs`).

With an artwork of 100 to 300 kB, that is several artwork-sized copies and serialisations per update [E]. How often
the phone sends `elapsedMs` is unknown. Not patched here because the rate, and therefore the gain, is unproven
(section 7, item 6). Smaller per-second items:
- `/feedback` replies (a bplist and the control cipher);
- timing sync over UDP;
- the 250 ms `silence` tick;
- every phone event printed to the log.

## 5. Expected saving on the unit [E]

Instruction counts do not map linearly to the unit's per-thread shares. With `faad`, `avdec_aac_fixed` and
`avdec_aac`:
- the unit measured 14 %, 11.5 % and 11 % [U];
- the counts here are 42.9, 27.3 and 24.4 M/s [M].

Three readings bound the saving:

| reading | assumption | `mu-0001`, faad | `mu-0001`, avdec_aac | `mu-0001` + raw caps, avdec_aac |
| --- | --- | --- | --- | --- |
| A | all instructions cost the same as faad's (0.33 % per M/s) | 1.8 | 1.8 | 3.6 |
| B | the avdec chain's own rate (11 % / 24.8 = 0.44 % per M/s) | – | 2.4 | 4.8 |
| C | a fixed 7 % plus 0.16 % per M/s, fitted to the three unit points | 0.9 | 0.9 | 1.8 |

All figures are points of the core.

Reading C gives a fixed 7 % that no instruction count explains (the thread's system time is 0.4 %). Reading B fits
the observation that the avdec chain does more of its work in double-precision C fallbacks, which run slowly on an
in-order Cortex-A5. Those fallbacks are exactly what `mu-0001` and the raw caps remove, so the true value is probably
nearer B.

| configuration | saving (points of the core) | thread afterwards |
| --- | --- | --- |
| `mu-0001` alone, faad (today's default) | about 1 to 2 | about 12 to 13 % |
| `mu-0001` alone, avdec_aac | 1 to 2.5 | |
| `mu-0001` + `LIVI_AUDIO_SINK_CAPS=audio/x-raw`, avdec_aac | 2 to 5 against avdec_aac today; 5 to 8 against today's faad default | about 6 to 9 % |

The raw caps add about 0.8 M/s (about 0.3 %) in pipewire-pulse.

## 6. Method and limits

- **Harness** (`musicbench.c`, session scratchpad):
  - Builds LIVI's exact media pipeline string with `appsrc is-live do-timestamp`, the RTP caps of `rtp_caps`, and
    packets shaped like `reframe_aac`. The decoder, middle elements, level and binding state are variables.
  - The source is the 2 s `rootfs/ffmpeg-slim/aac-sample.aac`, looped and pushed at real time.
  - The sink is `fakesink`. The real `Player` runs used `pulsesink` into pipewire-pulse.
  - Built in Debian trixie armhf with GStreamer 1.26.2 headers. Run against the unpacked stick root
    (`p2000-root.sqsh` of 2026-11-24 10:39).
- **Counting:** qemu-arm 10.0.2 from `p2000-aec3-bench:0.2`, `-cpu cortex-a7`, with a new TCG plugin (`thprof.c`).
  It counts executed instructions per translation block and per vCPU, which in qemu-user is one per guest thread.
  It takes thread names from `prctl(PR_SET_NAME)` and counts syscalls per thread.
- **Symbols:** addresses were folded with the guest `/proc/self/maps` and with the Debian trixie-debug `dbgsym`
  files, matched by build-id.
- **Repeatability:** 10 s runs for the harness, 20 s for the real `Player`. Repeated runs gave the same figures to
  about 1 %.
- **Limits:**
  - **Instructions are not cycles.** A NEON multiply, a double-precision VFP operation and a branch each count 1.
    Cache misses are not modelled.
  - The instruction-class split the plugin also prints is not reliable for FFmpeg's ARM-mode assembly; it is not
    used in this note.
  - Only the ratios and differences carry over to the unit. Section 5 is the bridge.
  - The A/B/C readings rest on three unit points measured with tick-based accounting in 3 s windows.
- **Not modelled:** the pulse protocol and IPC costs on the real kernel, the artwork path of section 4, and the
  pipewire daemon's mixing (unchanged by these settings: 1.36 M/s in both runs).

## 7. What to measure on the unit (perf-capable kernel)

All of these are read-only and short; each run on the unit needs the owner's go-ahead.

1. **Before/after for the music thread.** `perf record -t <tid of rtpjitterbuffer0:src> -g -- sleep 20` during
   music, then `perf report`.
   - Before `mu-0001`, expect `_backup_volume_orc_process_controlled_int16_2ch` and
     `interpolate_linear_get_value_array`.
   - With `avdec_aac` and fixed caps, also expect `setup_dither_buf`, `_backup_audio_orc_double_to_s32` and
     `_backup_audio_orc_unpack_f32`.
   - After the change, those symbols should be absent.
2. **Thread shares** (`threads.py`), 3 × 20 s each:
   - faad;
   - faad + `mu-0001`;
   - avdec_aac + `mu-0001`;
   - avdec_aac + `mu-0001` + `LIVI_AUDIO_SINK_CAPS=audio/x-raw`.

   These settle section 5. Also note pipewire-pulse's data-loop thread.
3. **Real CPI.** `perf stat -e cycles,instructions -t <tid>` for 20 s in each configuration. This replaces the A/B/C
   readings with a measured cycles-per-instruction figure for each chain.
4. **ORC on the unit.** `perf report --sort dso` should show anonymous or `orcexec` JIT code for the integer
   functions (for example `volume_orc_process_int16_clamp`). If only `_backup_*` symbols appear, ORC is not
   detecting NEON on the unit, and every ORC function in the image is running in C.
5. **Functional check of `mu-0001`.**
   - While music plays, start Siri, which ducks the music.
   - After Siri, change the stream volume so that the core sends a direct setting (ramp 0).
   - The level must follow. Before the patch it stays at the duck level unless the new value is exactly 1.0.
6. **livi-core 6 %.**
   - `perf record -t <tid of tokio-rt-worker> -g -- sleep 20` during music. Look for `serde_json`, `diff`,
     `to_string_pretty` and `Hub::update`.
   - `strace -f -e trace=rename -p $(pidof livi-core)` for 10 s, to count `media.json` writes: one per Now Playing
     update.
   - That rate times the measured cost decides whether to patch the artwork out of the `State` diff or the file
     writes.
7. **vDSO.** `strace -c -f -p $(pidof livi-gst-host)` for 10 s during music. About 190 `clock_gettime64` calls per
   second from the music thread would mean the clock source has no vDSO path on this SoC. That is cheap, but worth
   knowing for the other pipelines.

## 8. Reproduce

The scratch tools are in the session scratchpad and are not in the repository:
- `tools/thprof.c`, `musicbench.c`, `fold.py`, `table.py`, `variants.sh`/`variants.txt`, `dumpmaps.c`;
- `pw/50-p2000-ark.conf` (the null DAC), `pw/start.sh`, `pw/repro.sh`, `pw/prof2.sh`, `pw/prof3.sh`.

Scratch images: `p2000-mu-dev:1` (armhf gcc and GStreamer headers), `p2000-mu-dbg:1` (with dbgsym) and
`p2000-mu-root:1` (the stick root imported). The reproducer of `mu-0002`:

```
REPRO_AAC=clip.aac REPRO_SECONDS=20 REPRO_VOLUME=4000:0.3:500,7000:0.95:500 \
  LIVI_AUDIO_AAC_DECODER=avdec_aac LIVI_AUDIO_SINK_CAPS=audio/x-raw music_repro
```
