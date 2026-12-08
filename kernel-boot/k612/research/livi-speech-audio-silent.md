# CarPlay Siri voice is silent: static analysis of LIVI's speech playback

Scope: read-only code analysis of the OpenP2000 fork of LIVI at
`.local/mrlivi/native/crates` (paths below are relative to that directory). No
device was contacted. Claims are labelled **[read]** (seen in code or config)
or **[inferred]** (reasoned from code plus the facts reported from the unit).
GStreamer internals that were not read in this tree are marked **[inferred]**
and come from memory of GStreamer 1.2x behaviour.

Facts taken from the report: stream type 100, `audioType=speechRecognition`,
format `0x20000000` or `0x40000000`, Opus, `audioLatencyMs=80`; the sink-input
on `ark_dac` is not corked or muted and shows 100 %, node.latency 4320/48000,
s16le 2ch 48000; ALSA delay is 64 to 320 frames while media shows 2000 to 3700;
no UDP drops; no LIVI error.

## 1. The speech pipeline, and how it differs from media

### Which pipeline is built

SETUP audio goes through `livi-cp/src/stack/setup.rs:213-340` (`setup_audio`).
Reached from `livi-core/src/carplay.rs:106-132` (`open_audio`), over the
gst-host socket to `livi-gst-host/src/audio.rs:8-77` (`open_audio`) and
`livi-gst-host/src/gst.rs:200-212` (`create_speaker`). The pipeline itself is
`livi-audio/src/player.rs:65-83` (`pipeline_desc`).

- **[read]** `audioType` string maps in `livi-cp/src/stack.rs:111-122`
  (`audio_profile`): `speechRecognition` gives `AudioKind::Speech`, label
  "speech". `media` gives `AudioKind::Media`. Empty string gives `Alert`.
  Unknown strings also give `Alert`.
- **[read]** Format decode, `setup.rs:229-252`. `is_opus = fmt & (0x10000000 |
  0x20000000 | 0x40000000) != 0` (constants at `stack.rs:68-73`). An Opus
  stream is always `sample_rate=48000, channels=1`, for `0x20000000` (24 kHz
  mono Opus) and `0x40000000` (48 kHz mono Opus) alike. The playback code does
  not look at the Opus rate or the SDP-style channel count at all.
- **[read]** `AudioRequest` (`setup.rs:257-265`): `codec=Opus`, `payload_type =
  kind` (the stream type, so 100), `clock_rate=48000`, `channels=1`,
  `latency_ms = audioLatencyMs` (80 here; 1000 if absent), and
  **`realtime = profile.kind != Media`**, which is true for speech. This one
  flag is the only difference between the media and the speech sink settings.

Resulting description (`player.rs:65-83`, `decoder_chain` at `:32-44`),
speech, Opus:

```
appsrc name=src is-live=true format=time do-timestamp=true !
rtpjitterbuffer latency=100 ! rtpopusdepay ! opusdec !
audioconvert ! clocksync sync=true ! volume name=vol !
audioconvert ! audioresample ! audio/x-raw,format=S16LE,rate=48000,channels=2 !
queue name=out ! pulsesink name=audio-sink sync=false
```

Media (type 102, AAC-LC, `audioLatencyMs=1000`):

```
appsrc ... ! rtpjitterbuffer latency=1000 ! rtpmp4gdepay ! aacparse ! faad !
audioconvert ! clocksync sync=true ! volume ! audioconvert ! audioresample !
audio/x-raw,format=S16LE,rate=48000,channels=2 ! queue name=out !
pulsesink name=audio-sink sync=false buffer-time=300000 latency-time=30000
```

| Item | Media (102, AAC) | Speech (100, Opus) | Evidence |
|---|---|---|---|
| depay and decoder | `rtpmp4gdepay ! aacparse ! faad` | `rtpopusdepay ! opusdec` | `player.rs:35-38` [read] |
| jitterbuffer depth | `latency=1000` | `latency=max(80,100)=100` | `player.rs:70` [read] |
| `sync` on the sink | `false` | `false` | `player.rs:59,61` [read] |
| `clocksync` | `sync=true` | `sync=true` | `player.rs:77` [read] |
| `buffer-time`, `latency-time` | 300 ms, 30 ms | not set, so pulsesink defaults (200 ms, 10 ms) [inferred defaults] | `player.rs:58-62` [read] |
| `provide-clock` | not set (default true), so the pulsesink clock is the pipeline clock | same | no setter in the tree [read]; default [inferred] |
| RTP caps | `clock-rate=(int)44100`... `payload=(int)96`..., full RFC 3640 fields | `application/x-rtp,media=audio,clock-rate=48000,encoding-name=OPUS,payload=100` (no `encoding-params`) | `livi-audio/src/stream.rs:112-132` [read] |
| payload rewrite on push | AAC: `reframe_aac` inserts the AU header, sets marker and PT=payload_type | Opus: the packet is pushed untouched, the real PT is whatever the phone sent | `player.rs:268-277`, `stream.rs:134-147` [read] |
| drop-on-late / `do-lost` / `drop-on-latency` | defaults (off) | defaults (off) | not set anywhere [read] |
| volume | `volume name=vol`, level from `audioVolume` (and duck) | same element, level from `voiceAssistantVolume` | below |

### Volume, `voiceAssistantVolume`, ducking, mute

- **[read]** One `volume` element per stream, `player.rs:77`. Its level is set
  by `Player::set_volume` (`player.rs:300-315`). With `ms==0` the property is
  set directly. Otherwise a linear control binding ramps it.
- **[read]** Level source: `livi-core/src/projection/audio.rs:8-23` (`level`):
  `levels.get(kind) * duck`, where the duck factor applies only to
  `AudioKind::Media`. So speech is never ducked. `Levels.voice =
  cfg.voice_assistant_volume` (`livi-core/src/projection.rs:216-232`). Default
  `0.95` (`livi-core-proto/src/config.rs:115,518`). Config changes are clamped
  to 0..1 (`projection/state.rs:97`).
- **[read]** The level is pushed to the speech stream at "audio speech started"
  (`projection/cp.rs:31-43`: `push_level(profile.kind, 0)`) and on every
  activation (`projection/sessions.rs:197-199`, `push_all_levels`). It is sent
  to the phone as `voiceAssistantVolume` (`projection/audio.rs:42-52`).
- **[read]** No mute property is ever set on `volume`. The "100 %" and "not
  muted" seen in `pactl` is the pulse stream volume. The `volume` element lives
  inside gst-host and is invisible to `pactl`. A `voiceAssistantVolume` of 0 in
  `config.json` would give a silent stream that `pactl` shows as 100 %.
- **[read]** `disableAudioOutput` only removes audio from the SETUP
  advertisement (`livi-cp/src/info.rs:289-318`). It does not mute a stream that
  was set up.

### Gates

- **[read]** Per-stream `active` flag, `livi-gst-host/src/lib.rs:249-253`:
  `on_rtp` calls `push_rtp` only if `active` is true. It starts false
  (`audio.rs:49-50`). It is set by `OP_AUDIO_ACTIVE` (`lib.rs:479-484`), which
  the stack sends right after `open_audio` if the global `audio_active` is true
  (`setup.rs:267-269`), and for all streams on `StackCmd::AudioActive`
  (`stack/commands.rs:321-326`). `audio_active` follows the video owner
  (`projection.rs:803-806`, `sessions.rs:192-199`). It is the same for all
  stream kinds, and media works, so this gate is open for the active session.
- **[read]** `on_started` is NOT behind that gate (`lib.rs:244-247`). The
  `REPLY_AUDIO_STARTED` reply, and so the log line "CarPlay audio speech
  started" and the microphone opening (`stack/feedback.rs:8-33`), happen on the
  first authenticated packet whether or not `active` is true. Consequence
  **[inferred]**: "started" in the log and a working mic do not prove that
  packets reached the GStreamer pipeline.
- **[read]** There is no half-duplex gate, no echo cancel, no HFP/SCO path for
  type 100 playback and no separate "voice" sink. The only output selector is
  `audioOutputDevice`, applied to the pulsesink `device` property identically
  for every kind (`player.rs:136-140`, `carplay.rs:432-435`). The SCO call path
  is a different code path (`android_auto.rs:225-237`, Android Auto only).
- **[read]** `"CarPlay Siri active/done"` (`projection/cp.rs:110-120`,
  `CpEvent::SpeechActive`) only changes which screen is in front
  (`projection/screens.rs:72-91`). It does not touch audio.
- **[read]** Each SETUP creates a fresh pipeline and a fresh pulsesink, and
  `create_speaker` calls `player.start()` immediately (`gst.rs:211`). A
  teardown drops it (`stack/teardown.rs:49-65`, `OP_AUDIO_STOP`, `Player::drop`
  sets state Null). "started/stopped several times per interaction" therefore
  means several short-lived pipelines, each with a pulse stream that is
  created, written to briefly and destroyed.

### Opus caps for `0x20000000` versus `0x40000000`

- **[read]** Both give the same pipeline: `clock-rate=48000`, mono not stated
  in the RTP caps, decoded by `opusdec` (always outputs 48 kHz) and upmixed to
  stereo by the second `audioconvert`. The 24 kHz versus 48 kHz choice only
  affects the **uplink** (`setup.rs:276-285`: `opus_rate` 16/24/48 kHz).
- **[read]** The uplink stamps its RTP timestamps in units of the stream's own
  sample rate (`livi-audio/src/uplink.rs:51`: `timestamp += samples`, with
  `samples = sample_rate * frame_ms / 1000` at `player/uplink.rs:29-31`).
  **[inferred]** The phone most likely counts the downlink Opus timestamps the
  same way, 480 per 20 ms for the 24 kHz format. The jitter buffer is told
  `clock-rate=48000` regardless. For `0x20000000` the jitter buffer would see
  10 ms of RTP time per 20 ms of wall time. This would corrupt its timing and
  skew estimate. It would not by itself explain the `0x40000000` case, which
  is also silent.
- **[read]** Feedback to the phone (`stack/feedback.rs:35-75`) reports
  `sampleRate=48000` for every Opus stream (`setup.rs:232-233`). **[inferred]**
  If the phone counts at 24 kHz this feedback is off by a factor of two, which
  can confuse the phone's own pacing. This is a phone-side concern and does not
  silence the car.

### Missing plugins: ruled out as the primary cause

`kernel-boot/k612/rootfs/build.sh:47-60` keeps: `coreelements app
typefindfunctions pbtypes playback ... audioconvert audioresample audiorate
volume audiomixer audiomixmatrix pulseaudio alsa pipewire autodetect opus
opusparse rtp rtpmanager audioparsers faad ...`.

Every element in the speech chain is covered **[read]**:

| Element | Plugin | In keep list |
|---|---|---|
| `appsrc` | app | yes |
| `queue`, `capsfilter` (the `audio/x-raw` caps), `clocksync` | coreelements | yes |
| `rtpjitterbuffer` | rtpmanager | yes |
| `rtpopusdepay` | rtp | yes |
| `opusdec` | opus | yes |
| `audioconvert`, `audioresample`, `volume` | named plugins | yes |
| `pulsesink` | pulseaudio | yes |

(`clocksync` living in coreelements, and `rtpopusdepay` in `rtp`, are
**[inferred]** from GStreamer packaging; they are not verifiable from this
tree. The media chain already uses `clocksync`, `rtpjitterbuffer` and
`pulsesink`, so only `rtpopusdepay` and `opusdec` are new for playback. The
mic uses `opusenc` and `rtpopuspay` from the same two plugins, and the mic
works.) None of `audiorate`, `webrtcdsp`, `level`, `audiomixer`, `interleave`
is used by the speech pipeline [read].

How a missing element would be handled **[read]**: `gst::parse::launch` fails,
`Player::new` prints `[cp_audio:Opus] pipeline failed: ...` to stderr
(`player.rs:128-133`), `create_speaker` returns `None`, `open_audio` prints
`livi: create audio 0x.. FAILED` and returns without sending
`REPLY_AUDIO_PORTS` (`audio.rs:35-38`). Core would then wait on the reply, and
the phone would eventually time out the SETUP. That is noisy, not silent, and
it does not match the observed sink-input. So missing plugins are unlikely.

### Where errors go (relevant to "no error")

- **[read]** Only bus messages of type `Error` are printed
  (`player.rs:211-223`, prefix `[cp_audio:Opus] <error> | <debug>`). Warnings
  and state changes are not. gst-host's stdout and stderr go to
  `<user_data>/log/gst-host.log` (`livi-core/src/services.rs:114`,
  `livi-media/src/gst_host.rs:226-241`); the file is recreated on every LIVI
  start. It is **not** LIVI core's own log.
- **[read]** `Player::push_rtp` returns the `push_buffer` result and the caller
  discards it (`gst.rs:69-71`, `lib.rs:249-253`). `Player::start` discards the
  `set_state` result (`player.rs:260-262`). Both fail silently.
- **[read]** Audio streams have no per-stream counters. The `[cp_screen]` and
  `[feed]` `recv ... in= dropped= pushed=` stats (`lib.rs:497-531`) exist only
  for video. There is no log line that says "N RTP packets reached
  appsrc".

## 2. Ways speech can be silent with no error, ranked

The key observation: a pulse sink-input that is not corked exists
**[inferred]** only if a decoded caps event reached `pulsesink` and its ring
buffer started, which needs at least one buffer to have arrived (pulsesink
starts corked and uncorks when the ring buffer starts). So decoded audio
reached the sink at least once, and `opusdec` and `rtpopusdepay` work in the
image. The near-empty ALSA delay says that after that little or nothing was
written. A stream that preroll-ed on one buffer and then starves looks exactly
like this. A short-lived pipeline (see "started/stopped several times") makes
it worse, since each pulse stream exists for a very short time. Also note that
a sample taken between phases can show an idle pipeline.

Ranking, most likely first. Percentages are rough and only for ordering.

1. **Buffers are stalled or discarded by timing in the realtime Opus chain
   (about 35 %).** Candidates, all in `pipeline_desc` / `rtp_caps`
   **[inferred]**:
   - `clocksync sync=true` (`player.rs:77`) holds each buffer until its
     running time arrives on the pipeline clock, which is the pulsesink audio
     clock (provide-clock default). The jitter buffer adds `latency=100` to
     arrival-time stamps from `appsrc do-timestamp=true`. If timestamps ever
     land far ahead of the running time (clock-rate mismatch below, a
     sequence/timestamp discontinuity at the start of each Siri stream, or the
     audio clock not advancing until the ring buffer has started), buffers sit
     in `clocksync` and the sink starves with no error. This element is only
     useful for the 1000 ms media chain, where it staggers audio against
     video. For a realtime 80 ms stream it is dead weight and a risk.
   - RTP clock rate: `rtp_caps` always says `clock-rate=48000`
     (`stream.rs:117-121`, `setup.rs:260`) although the phone probably counts
     24 kHz ticks for format `0x20000000`. The jitter buffer then computes
     wrong packet times and skew. Applies to `0x20000000` only.
   - Jitter buffer `latency=100` ms against a phone that sends Siri audio in
     bursts is the other timing dependency.
   Why it ranks first: it is the only part of the design that is new for
   playback, it fails silently, and the observation (stream created, almost
   nothing written, no error) matches a stall.
2. **Packets are dropped before the pipeline by the `active` gate, or the
   pipeline never gets them (about 20 %).** `on_started` fires regardless of
   the gate (`lib.rs:244-253`); `speech started` and the mic prove only that
   one authenticated packet arrived. There is no counter. Against it: the
   sink-input exists, which needs data. For it: a stream could pass the first
   packet (caps preroll) and then hit a closed gate if `active` is flipped by a
   session change.
   **[inferred]** low-moderate.
3. **A silent `voiceAssistantVolume` or volume ramp (about 15 %).** Cheap to
   rule out. `voiceAssistantVolume=0` (or a very small value) in the unit's
   `config.json` silences speech but still writes zero-valued samples
   (`pactl` shows 100 %). That predicts a full ALSA delay like media, which the
   observed 64 to 320 frames contradicts, so rank it below the stall theories.
   The gain is set by `Player::set_volume` (`player.rs:300-315`) with
   `ramp_ms=0` at "started", so a ramp bug does not apply.
4. **PipeWire side: a stream that requests more than the graph gives (about
   15 %).** `node.latency 4320/48000` (90 ms) is bigger than the 2048 quantum.
   The realtime sink has no `buffer-time` or `latency-time`
   (`player.rs:58-60`), so pulsesink defaults (200 ms, 10 ms) are used where
   media sets 300 ms and 30 ms. If the pipewire-pulse stream is not pulled (a
   second ALSA driver is also involved: `ark_adc` at priority 1500, `ark_dac`
   at 2000, `50-p2000-ark.conf`), it plays silence. This cannot be told apart
   from the LIVI-side stalls without the `parec` and `pw-top` checks in
   section 3.
5. **Timestamps make buffers late (about 5 %).** With `sync=false` on the sink
   late buffers are not dropped, and `clocksync` passes late buffers through.
   So lateness alone does not mute. It would only add delay. Included because
   the report asked about it.
6. **Wrong caps or channels (about 5 %).** Mono Opus goes through
   `audioconvert` to stereo; `rtp_caps` omits `encoding-params` but
   `rtpopusdepay` accepts it. A caps failure would reach the bus as an error,
   which is not seen, and would stop the sink-input from existing.
7. **Gate on echo-cancel or half-duplex state, a separate voice device, HFP/SCO,
   `media.role` ducking (about 0 %).** None exists in this tree [read].
   `media.role` is not set by LIVI; pulsesink's own default applies and the
   default PipeWire config has no role-based ducking unless added to the image
   **[inferred]**. WirePlumber here has only the ALSA monitor disabled
   (`wireplumber.conf.d/50-p2000-ark.conf` [read]), so no restore-stream or
   policy rule for roles is added by the image.

## 3. Cheapest confirmation per candidate, and likely fix

Nothing below requires a rebuild. The device actions (restarting LIVI with a
different environment, running `parec`) need the owner's go-ahead.

### Split LIVI-side from PipeWire-side first (decides 1, 2 and 3 versus 4)

During a Siri answer (not between phases), on the unit:

```
timeout 8 parec -d ark_dac.monitor --raw --format=s16le --rate=48000 --channels=2 \
  | od -An -tx1 -v | sort | uniq -c | sort -rn | head
```

All zeros means the pulse stream carries silence or nothing (LIVI side, or
PipeWire starving the stream: candidates 1, 2, 3 and 4). Varied non-zero data
means audio reaches PipeWire and is lost below it (ALSA, MCU, DAC routing).
A louder variant: `pw-record --target ark_dac.monitor --rate 48000
--channels 2 --format s16 /tmp/siri.wav` and inspect the file's peak.

At the same moment:

- `pw-top`: look at the Siri sink-input node: state, `ERR` (xruns),
  `WAIT`/`BUSY`, and the QUANT. A node that is "idle" or at `ERR` growth
  with `BUSY=0` points to starvation (nothing written).
- `pactl list sink-inputs`: "Buffer Latency", "Sink Latency", state, and the
  properties `media.role`, `application.name`. Repeat 3 times 1 s apart to see
  whether the stream lives long enough to be sampled.
- `pw-dump | jq '.[] | select(.info.props."media.class"=="Stream/Output/Audio")
  | {id, state:.info.state, props:.info.props}'` shows `node.latency`,
  `node.rate`, `node.state` and error text.

### Candidate 1 (timing stall): confirm and fix

Confirm. GST_DEBUG is inherited by gst-host from LIVI core's environment
(`gst_host.rs:235-241` uses `.envs(...)` without `env_clear`), so set it where
LIVI is started and restart LIVI (the file is recreated at start):

```
GST_DEBUG=2,appsrc:5,rtpjitterbuffer:5,clocksync:5,opusdec:4,audiobasesink:4,pulsesink:4
GST_DEBUG_FILE=/run/livi-gst-debug.log   # keep it on tmpfs; short capture only
```

Read in the log:
- `appsrc` "push buffer" lines show that packets reach the pipeline
  (this also settles candidate 2: no lines = gate or no packets).
- `rtpjitterbuffer`: "got packet", "Timestamping packet", "too late", "dropping",
  "resync", "skew" lines; a growing skew or a stream of "drop" lines is
  the clock-rate mismatch.
- `clocksync`: messages about waiting for a clock id; buffers that stop after
  the first few while `appsrc` keeps receiving them is the stall.
Heavy on a 4-core-less A5: capture one Siri interaction only.

Hand test of the same chain on the device (no LIVI involved, the audio clock
and sink are the real ones):

```
gst-launch-1.0 -v audiotestsrc is-live=true wave=sine freq=440 num-buffers=400 \
  samplesperbuffer=480 ! audio/x-raw,rate=24000,channels=1 ! opusenc frame-size=20 ! \
  rtpopuspay pt=100 ! \
  application/x-rtp,media=audio,clock-rate=48000,encoding-name=OPUS,payload=100 ! \
  rtpjitterbuffer latency=100 ! rtpopusdepay ! opusdec ! audioconvert ! \
  clocksync sync=true ! volume name=vol ! audioconvert ! audioresample ! \
  audio/x-raw,format=S16LE,rate=48000,channels=2 ! queue ! \
  pulsesink device=ark_dac sync=false
```

Variants to bisect: replace `clocksync sync=true` with `identity`; change
`latency=100` to `latency=1000`; rewrite `clock-rate` to see timing; use
`opusenc` at 48000 mono. A tone heard in the first variant means the plugin
set and the sink work and the fault is specific to the phone's timestamps or
to the gate. Silence even here would point to the PipeWire side.

Fix, in `livi-audio/src/player.rs`:
- `pipeline_desc` (`:75-83`): leave `clocksync` out when `cfg.realtime` (it
  only exists to line media up with video). Smallest change, `player.rs:77`.
- Optionally for `Codec::Opus` bypass the jitter buffer when `realtime`
  (`decoder_chain`, `:35`): `rtpopusdepay ! opusdec` with a plain
  `queue`, accepting that the LAN has no reordering for a speech stream.
- If the 24 kHz clock theory is confirmed in the debug log, build the Opus
  RTP caps with the real timestamp rate (`stream.rs:117-121`, driven from
  `setup.rs:260`: pass the 24000 or 16000 rate instead of 48000) and tell
  `rtpjitterbuffer` that. This is a code change in the fork.

### Candidate 2 (`active` gate, no packets): confirm and fix

The `appsrc` debug lines above. No lines while "speech started" is logged
means packets are dropped at `lib.rs:250`. Compare with the status the core
logs (`activity`/`attend`) and with the `audio_active` value (`StackCmd::
AudioActive`). Fix: move the `active` gate so that a freshly set-up stream
starts active, or send `set_audio_active(opened.id, true)` unconditionally for
speech (`setup.rs:267`). A cheap counter in `AudioFeed::on_rtp` (like the
video `[feed]` stats) would remove the blind spot for good.

### Candidate 3 (volume): confirm and fix

Read the unit's LIVI `config.json` (camelCase keys): `voiceAssistantVolume`
(default 0.95; `livi-core-proto/src/config.rs:518`), also `audioVolume`,
`callVolume`, `navVolume`. Value near 0 is the cause. Fix: set it in the config
or in the settings UI (`livi-ui-model/src/settings/schemas/audio.rs:36-39`).

### Candidate 4 (PipeWire): confirm and fix

`pw-top` and the `parec` split above. Settings to try in the image
(`rootfs/files/etc/pipewire/...`), none of which needs a LIVI rebuild:
- a `pipewire-pulse` rule that pins stream latency, for example
  `pulse.rules` with `stream.properties = { node.latency = "1024/48000" }`
  for `application.name` matching the gst-host pulsesink, or
- `pulse.properties = { pulse.min.req = 1024/48000 pulse.default.req =
  2048/48000 pulse.min.quantum = 1024/48000 }`, to stop pulse streams asking
  for a quantum that the 1024 period / 2048 quantum graph does not give.
- Watch for `default.clock.quantum`, `min-quantum`, `max-quantum` in the
  config. Only `clock.rate` and `allowed-rates` are set in `50-p2000-ark.conf`
  today, so these are PipeWire defaults [read].

The chain `buffer-time=300000 latency-time=30000` that media uses works. The
analogous change for speech, no code needed once it is a config key, would be
to give realtime streams explicit sink properties in `sink_chain`
(`player.rs:56-63`), for example `buffer-time=100000 latency-time=20000`.

### Additional check: gst-host's own log

`<user_data>/log/gst-host.log` (see `services.rs:114`): look for
`[cp_audio:Opus]`, `[cp_audio] packet failed authentication`, `livi: create
audio ... FAILED`, `[feed]` lines, `livi: audio 0x.. cannot move to ...`. This is
the only place where gst errors appear. The user's "no error in LIVI's logs"
refers most likely to the core log, which does not contain these lines.

## 4. Uplink microphone source selection

- **[read]** `livi-core/src/carplay.rs:435`: `audio_input_device:
  cfg.audio_input_device.clone().unwrap_or_default()`; the empty string is
  passed in `MicRequest.device` (`setup.rs:315`), over the wire
  (`livi-media/src/gst_host.rs:560-575`, `open_mic`), and parsed in
  `livi-gst-host/src/audio.rs:134-137`: an empty or non-UTF-8 string becomes
  `None`.
- **[read]** `livi-audio/src/player/uplink.rs:55-60`: the pipeline starts with
  `pulsesrc name=audio-source`. The `device` property is only set when
  `cfg.device` is `Some` (`:98-101`). With `None`, pulsesrc uses PipeWire-pulse's
  default source. So `audioInputDevice` empty means the pulse default source,
  which on the unit is `ark_dac.monitor`.
- **[read]** The selected value is the pulse source's name (`device` property of
  `pulsesrc`). The settings UI lists sources through `gst-device-monitor-1.0`
  and stores the `device=` value of the launch line (or `device.name`,
  `node.name`), with monitor sources filtered out
  (`livi-core/src/audio_devices.rs:74-111`). For this unit the value is the
  PipeWire node name.
- **Config value to select the mic: `"audioInputDevice": "ark_adc"`** in LIVI's
  `config.json` (key at `livi-core-proto/src/config.rs:124`; optional label
  `audioInputDeviceLabel`, `:126`). Alternatives without LIVI config:
  `pactl set-default-source ark_adc` (runtime only), or make the default
  source persistent in WirePlumber or the pipewire config
  (`default.configured.audio.source`). The persistent route belongs in the
  image.
- **[inferred]** A tension in the report: with the default source at
  `ark_dac.monitor`, the phone would receive what the car plays, not the
  speaker's voice. If Siri truly recognised the user, either the unit's
  `config.json` already has `audioInputDevice` set, or the default source
  differs at the moment Siri runs. Worth confirming with
  `pactl list source-outputs`, which shows the `source` of the uplink stream.
- **[read]** `audio-port.md` already records that the capture delivers a signal
  on the left channel only. The uplink pipeline averages L and R through
  `audioconvert` for the mono Opus stream, giving half amplitude. **[inferred]**
  If recognition is weak, this is a candidate for a mixer or channel change.
- **[inferred]** Once `ark_adc` is really opened for capture while `ark_dac`
  plays, check that playback stays RUNNING (the two are `hw:0,0` and `hw:0,1`,
  with the capture bit-clock caveat in `audio-port.md` section on
  "Capture without a bit clock").

## Short version

Nothing in the tree gates speech on echo-cancel, half-duplex, a separate
device or a Siri-active flag, and every element of the speech chain is in the
kept plugin list. Speech differs from media only by the Opus depay/decoder, a
100 ms jitter buffer instead of 1000 ms, default pulsesink buffering, and a
different volume variable. The silent-with-no-error failure is most likely a
timing stall in that chain (`clocksync sync=true` plus RTP clock-rate 48000 for
a stream that probably counts at 24 kHz), with the unlogged `active` gate and a
`voiceAssistantVolume` of zero as the cheap things to rule out first. The first
thing to run is the `parec` check on `ark_dac.monitor` during a Siri answer,
then a one-interaction `GST_DEBUG` capture with `appsrc`, `rtpjitterbuffer`
and `clocksync`.
