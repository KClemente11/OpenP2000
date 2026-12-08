# WirePlumber, PipeWire and pipewire-pulse CPU on the P2000: what costs it and a trimmed configuration

Offline work of 2026-11-24. Nothing here was run on the unit. Versions are the ones in the stick root
(`packages.txt`): WirePlumber 0.5.8-2, PipeWire 1.4.2-1 (Debian trixie). Sources: `apt-get source` of
exactly those versions (Debian patches only touch the systemd units and docs); paths below are inside
`wireplumber-0.5.8/` and `pipewire-1.4.2/`. The Lua scripts in the source equal the installed ones in
`/usr/share/wireplumber/scripts` (checked with `diff -r`).

Marks: **[M]** measured offline (armhf stick root under qemu-user, section 4), **[S]** read in source,
**[U]** measured on the unit (session 2026-11-24b, given in the task), **[I]** inferred, **[E]** estimate.
qemu-user ticks are relative numbers: compare variants with each other, never with the unit's percentages.

## 1. Summary

- **What WirePlumber does is proportional to graph changes, not to time [M].** With nothing changing it uses
  0 ticks in every variant (music + two parked outputs playing: 0 to 1 tick per 10 s). All its CPU is per
  object event: every stream create/destroy, every port/link added or removed, every param or state change.
- **One Siri-like cycle** (music stops, a capture stream opens, two speech outputs play one after the
  other, capture closes, music restarts; section 4) makes WirePlumber handle about 140 events and run
  about 500 hooks [M]. With the image's old configuration that was 41 ticks per cycle, 49 with LIVI's
  `pactl subscribe` reaction running [M].
- **The trimmed profile in the image now** cuts WirePlumber per cycle by about 40 % (41 → 23.5 ticks
  without, 48.5 → 29 with LIVI's watchers; events 862 → 627, hook runs 3062 → 2099), section 5. PipeWire and pipewire-pulse do not change with WirePlumber's configuration [M].
- **The biggest single provoker on the app side is LIVI's `pactl subscribe` loop [M]:** every
  `'change' on sink` event starts a new `pactl get-sink-volume` process, and one cycle produced **21** of them.
  Each is a new pulse client, so a new PipeWire client and a full registry/param enumeration in
  pipewire-pulse. With the watchers on vs. off (same config): WirePlumber +6 to +7, PipeWire +5 to +9,
  pipewire-pulse +5 to +16 ticks per cycle, i.e. 15 to 25 % of each daemon's per-cycle cost.
- **pipewire-pulse is the largest of the three per cycle** (about twice WirePlumber after the trim) [M]:
  every pulse client gets its own PipeWire connection and a `pw_manager` that binds every global and
  enumerates their params (section 2.5). WirePlumber's configuration cannot change that; only fewer
  pulse clients and fewer stream (re)creations can (section 7).
- **Default source bug fixed [M][S]:** with `ark_adc` at `priority.session = 1500` and `ark_dac` at 2000,
  WirePlumber chose **`ark_dac.monitor`** as the default source (Audio/Sink nodes are source candidates,
  `default-nodes/rescan.lua:58-60`). LIVI only worked because its config names `audioInputDevice
  "ark_adc"`. `ark_adc` now has `priority.session = 2100`; `pactl info` reports `Default Source: ark_adc`.

## 2. What WirePlumber does per stream (source)

### 2.1 Every PipeWire object change becomes an event, matched against every hook [S]

- `modules/module-standard-event-source.c:394-420` installs one object manager per type (port, link, node,
  session item, client, device, metadata), each requesting `WP_OBJECT_FEATURES_ALL`. `on_object_added`
  (`:347-364`) pushes `<type>-added` and connects `params-changed`, `state-changed` and metadata `changed`, so
  every port added, every link, every node state change and every param change is an event
  (`wp_standard_event_source_create_event`, `:224-269`).
- `WP_OBJECT_FEATURES_ALL` makes WirePlumber cache, per node and per port, the params `PropInfo/Props`,
  `EnumFormat/Format`, `EnumProfile/Profile`, `EnumPortConfig/PortConfig`, `EnumRoute/Route`
  (`lib/wp/private/pipewire-object-mixin.c:512-520`). Whenever PipeWire flips the flag of one of them,
  `wp_pw_object_mixin_handle_event_info` (`:723-800`) re-runs `enum_params` for it (a round trip to
  PipeWire and a copy of every POD), then emits `params-changed`, which becomes a `node-params-changed` event.
- `wp_event_dispatcher_push_event` → `wp_event_collect_hooks` (`lib/wp/event.c:355-470`) iterates **all**
  registered hooks for **every** event, evaluates each hook's constraints against the event's properties,
  and topologically sorts the matches by their before/after dependencies. With the packaged profile about
  70 hooks are registered; the cost is per event × per hook, even for events nobody handles (port events,
  link events).

### 2.2 Per stream node: session item, format, restore [S]

- `node/create-item.lua:56-126` (`node/create-item`): for every `Stream/*` node creates an `si-audio-adapter`
  session item and activates it (`modules/module-si-audio-adapter.c`: enumerates `EnumFormat`, picks a
  format, `si_audio_adapter_enable_active` `:568-601`, port config later in `set_ports_format` `:660-727`).
- `node/state-stream.lua` (`hooks.stream.state`): on `node-added` (`restore_stream_hook`, `:25-123`) builds a
  key from the stream's properties, reads the state table and **sets a `Props` param on every new stream**
  (default channel volumes even when nothing is stored, `buildDefaultChannelVolumes` `:332-364`), which
  itself causes another `node-params-changed`. On every `node-params-changed Props` of a stream
  (`store_stream_props_hook`, `:126-198`) it re-reads all Props, and because `channelVolumes` is always
  present `hasChanges` is always true (`:181-184`), so it **writes the state file 1 s after every Props
  change** (`saveStreamProps` `:380-388` → `wp_state_save_after_timeout`, `lib/wp/state.c:395-410`,
  `DEFAULT_TIMEOUT_MS 1000`). The key includes `media.name` (`formKey`, `:390-...`), and pulsesink changes
  `media.name` after connecting (section 2.6), so keys keep accumulating. Offline: 150 runs of
  `node/store-stream-props` in one 6-cycle run; `~/.local/state/wireplumber/stream-properties` written [M].
- `node/suspend-node.lua:12-65`: on every `node-state-changed` of an `Audio/*` device node arms a 5 s timer
  and then `Suspend`s the node: the ADC is closed after each Siri turn and reopened (ALSA open, hw_params,
  new `Format`/`EnumFormat` params → more param events) on the next one [S][I].

### 2.3 Linking: a full rescan per session item added or removed [S]

- `linking/rescan.lua:170-202` (`linking/rescan-trigger`): any linkable `session-item-added/removed`,
  any `default.*` metadata change and any `filters` metadata change schedules `rescan-for-linking`.
- `linking/rescan.lua:116-168` (`linking/rescan`, `handleLinkables`): the rescan pushes a `select-target`
  event for **every** autoconnect stream item in the graph, not just the new one. LIVI's two parked
  outputs and the music stream are always there, so each stream start/stop re-evaluates three to five
  streams.
- Each `select-target` runs the chain `find-defined-target`, `find-filter-target`, `find-media-role-target`,
  `find-default-target`, `find-best-target`, `get-filter-from-target`, `prepare-link`, `link-target`
  (`linking/*.lua`), all Lua, all with `log:info(string.format(...))` arguments evaluated even when the log
  level drops them (e.g. `prepare-link.lua:29-31`). For already linked streams `prepare-link` ends at
  "already linked to proper target" (`:34-45`), but the whole chain has run. Offline: 256 × 8 hook runs
  for 6 cycles with the packaged chain [M].
- `lib/filter-utils.lua` registers its own `lib/filter-utils/rescan` hook (87 runs) [M].
- `device/autoswitch-bluetooth-profile.lua:433-460` runs on **every `link-added`** even without Bluetooth
  (96 runs) [M].

### 2.4 Monitors and other modules of the packaged profile [S]

- The image ran `main` with only `monitor.alsa`, `monitor.v4l2`, `monitor.libcamera` disabled
  (old `50-p2000.conf`). Still loaded: **`monitor.bluez`** (`monitors/bluez.lua`: on the unit with
  bluetoothd running it registers A2DP/HFP media endpoints with BlueZ, which LIVI does not want: calls are
  CarPlay over Wi-Fi [I]), `monitor.bluez-midi`, **`monitor.alsa-midi`** (creates a MIDI bridge node if
  `/dev/snd/seq` exists [S], unknown on the unit), `support.logind`, the D-Bus connection with reserve-device
  and the portal permission store, `access-snap`, all `state-*` hooks, `sm-objects.lua`, the device profile
  and route policy (8 scripts, inert without devices but matched on every event) and role-based linking.
- `client/access-default.lua` only grants permissions to clients whose access is `default`/`restricted`/
  `flatpak`. PipeWire's `module-access` runs in legacy mode here (no `access.socket` in `pipewire.conf`),
  which makes every local client `unrestricted` (`src/modules/module-access.c:214-246`), so the script never
  acts; it still runs a Lua `object-added` callback per client (each `pactl` run) [S]. It stays enabled:
  if `access.socket` is ever set, clients would wait forever without it.
- Not present in 0.5.8 as costs: there is no periodic poll or rescan timer; idle is 0 ticks [M].

### 2.5 pipewire-pulse per pulse client [S]

- Every pulse client gets its own PipeWire core connection and a `pw_manager`
  (`src/modules/module-protocol-pulse/pulse-server.c:1023-1036`). The manager binds every global
  (`manager.c:600-658`) and, for nodes, enumerates `Props`, `PropInfo`, `Format`, `EnumFormat` and `Latency`
  again on every param change (`manager.c:440-475`), emitting a pulse `change` event for each. The
  `Latency` param of `ark_dac` changes whenever a stream is linked or unlinked, so each stream start/stop is
  a `'change' on sink` for every subscriber (this is what drives LIVI's `pactl` loop, section 7).
- The cost of a pulse client is therefore proportional to the graph size, and paid for every short-lived
  client (`pactl get-sink-volume`, `gst-device-monitor-1.0` one-shot runs) and once per GStreamer pulse
  element.

### 2.6 GStreamer's pulsesink creates two streams [M]

- One `pulsesink` start makes a `pulsesink probe` stream and then the real stream, and the real stream's
  `media.name` changes after it connects (from "Playback Stream" to the tag/stream name), observed with
  `pw-mon`: about 2 nodes per playback stream (50 `node-added` in 6 cycles of 4 streams plus the 3
  initial ones). Each node is a full create-item/rescan/destroy round in WirePlumber.

## 3. What was measured on the unit (given, [U])

Music only: WirePlumber 0 %, PipeWire data-loop 3 to 4 %, pulse client thread 3 %, pipewire-pulse 1 to 2 %.
Stream start: WirePlumber 22 % for about 3 s. Siri exchange (10 to 16 s): WirePlumber 11 to 23 %, data-loop
7 to 10 %, pipewire-pulse 5 %, PipeWire 2 to 3 %, system 24 to 36 %, idle 0 %. These shapes match the
offline result: zero steady cost, all cost at graph changes.

## 4. Offline reproduction

`kernel-boot/k612/rootfs/wp-bench/` (new):

- `bench.sh OUTDIR VARIANT_DIR...`: imports `p2000-root.sqsh` as an armhf docker image and runs
  `inside.sh` per variant, twice without and twice with LIVI's watchers, plus one debug run.
- `inside.sh` (in the container, qemu-user): copies the variant's `etc/pipewire` and `etc/wireplumber`,
  turns the two ARK ALSA nodes of `50-p2000-ark.conf` into a null sink and a silent live `audiotestsrc` of
  the **same names, priorities and clock settings**, starts everything with the image's own
  `openp2000-services start`, then:
  - two parked outputs (`pulsesink buffer-time=90000 latency-time=10000`, silence, running all the time),
  - the music stream (`buffer-time=300000 latency-time=30000`),
  - 6 cycles of: music stops; `pulsesrc device=ark_adc` (16 kHz mono, default 10 ms fragments) starts;
    speech output for 3 s, 1 s gap, speech output for 2 s; capture stops; music restarts;
  - `WATCH=1` adds LIVI's watchers as they are coded (`livi-core/src/system_volume.rs` /
    `system_volume/pactl.rs`: `pactl subscribe`, one `pactl get-sink-volume` per `'change' on sink`;
    `livi-core/src/audio_devices.rs`: `gst-device-monitor-1.0 -f Audio/Sink Audio/Source` and two one-shot
    runs per `Device ...:` line). `MICKEEP=1` opens the capture stream once and keeps it running.
    `WPDEBUG=1` logs WirePlumber's event dispatcher to count events and hooks.
- Output: ticks (utime+stime, 10 ms) of the three daemons per phase.
- Limits: a null sink is not the ARK driver (no ALSA open/close/suspend costs, no period IRQ timing); the
  phone's real pattern has more and shorter streams; qemu-user charges emulation overhead unevenly
  (Lua/GLib heavy code vs. memcpy heavy code). Ratios between variants of the same daemon are the result.

## 5. Results [M]

Ticks per Siri-like cycle (mean of 2 runs; each run 6 cycles, about 12 s per cycle). Variants:
`v0` = the image's previous config; `v1` = monitors, reservation/portal/logind, state saving and the
optional linking lookups off (policy kept); `v2` = v1 + `policy.standard` replaced by its used parts and no
idle suspend; `final` = what is now in `files/etc` (v2 + PipeWire/pulse lean files + `ark_adc` priority).

| Variant | Watchers | WirePlumber | PipeWire | pipewire-pulse | Runs |
| --- | --- | ---: | ---: | ---: | --- |
| v0 (old image config) | off | 41 | 24.5 | 52.5 | 2 |
| v0 | on | 48.5 | 29 | 57.5 | 4 |
| v1 | off | 26.5 | 24.5 | 52.5 | 2 |
| v1 | on | 33 | 30.5 | 60.5 | 2 |
| v2 | off | 24.5 | 22 | 44 | 2 |
| v2 | on | 30 | 31 | 60.5 | 2 |
| v3 (v2 + lean files, pulse part misplaced) | off / on | 24 / 30 | 25 / 31.5 | 50 / 61 | 2 + 2 |
| **final** (image now) | off | **23.5** | 21 | 44.5 | 2 |
| **final** | on | **29** | 26 | 49 | 2 |
| final, `MICKEEP=1` (mic kept running) | off | 20 | 24.5 | 57 | 2 |
| v0, `MICKEEP=1` | off | 39 | 26 | 57 | 1 |

WirePlumber per cycle: **−43 %** (watchers off) and **−40 %** (watchers on) from v0 to final. PipeWire and
pipewire-pulse vary by ±15 % between identical runs (the second run of each pair was often lower), so
their differences between variants are noise; only the watcher effect (on vs. off, same variant) is
consistent: pipewire-pulse +5 to +16, PipeWire +5 to +9, WirePlumber +6 to +7 ticks per cycle.

Event/hook counts for a whole run (6 cycles, watchers on; `WPDEBUG=1`):

| | v0 | final |
| --- | ---: | ---: |
| events dispatched | 862 | 627 |
| hook runs | 3062 | 2099 |
| `select-target` events (× chain length) | 259 × 8 hooks | 283 × 5 hooks |
| `node-params-changed` (Props) events / `store-stream-props` runs | 150 / 150 | 0 (no hook wants them, so they are not even queued: `event-dispatcher.c:255-268`) |
| `link-added` (only for `autoswitch-bluetooth-profile`) | 96 | 0 |
| `node/restore-stream` (sets Props on every new stream) | 50 | 0 |
| `node/suspend-node` | 24 | 0 |
| `rescan-for-linking` | 88 | 94 |
| `node-added` / `node-removed` (pulsesink probe streams included) | 50 / 45 | 50 / 45 |

What is left in the final profile is the linking rescan (`linking/rescan` → one `select-target` per stream
in the graph per session item change) and session-item creation; both scale with the number of streams
created and with the number of streams that stay in the graph (the parked outputs).

Other results:

- Steady state (music + two parked outputs, nothing changing): WirePlumber 0 ticks per 10 s in all variants;
  PipeWire 7 to 12 and pipewire-pulse 10 to 18 ticks per 10 s in all variants (data path, unchanged by config).
- Music stream start (6 s window): WirePlumber 8 to 12 ticks (v0) vs. 4 to 9 (trimmed).
- The PipeWire/pulse lean files (`40-p2000-lean.conf`) made no measurable difference (v2 vs. v3/final,
  within run-to-run noise). They are kept because they remove modules, a D-Bus connection and pulse
  modules the product never uses; they are not a CPU fix.
- `gst-device-monitor-1.0 -f` printed no `Device ...:` line during the cycles (streams are not devices for
  the PipeWire device provider, which outranks and hides the pulse provider:
  `src/gst/gstpipewiredeviceprovider.c:677-681`, `gstpipewire.c:36`). So in this pattern it costs one idle
  PipeWire client; its refreshes happen only when real devices appear (the call echo canceller nodes).

## 6. Configuration applied (image)

`files/etc/wireplumber/wireplumber.conf.d/50-p2000.conf` (replaces the old 1-line file): overrides the
packaged `main` profile, so `openp2000-services` still starts plain `wireplumber`.

- Off: `hardware.audio`, `hardware.bluetooth`, `hardware.video-capture` (all monitors incl. BlueZ, ALSA-MIDI);
  `support.reserve-device`, `monitor.alsa.reserve-device`, `support.portal-permissionstore`,
  `script.client.access-portal`, `script.client.access-snap`, `support.logind`,
  `monitor.bluez.seat-monitoring`; the four `state` hooks (`mixin.stateless` of the packaged
  `main-embedded`); `metadata.sm-objects`; `hooks.linking.target.find-media-role`, `find-filter`,
  `get-filter-from`; `hooks.node.suspend`.
- `policy.standard = disabled` and instead required: `policy.client.access`, `policy.default-nodes`,
  `policy.linking.standard`, `policy.node`, `support.standard-event-source`. That drops the device
  profile/route policy (incl. the `autoswitch-bluetooth-profile` hook on every link) and role-based linking.
- Kept: si-audio-adapter/si-standard-link, `create-item`, the standard linking chain with defined (pulse
  `device=`, `target.object` for the call canceller), default and best target, default nodes (pipewire-pulse
  needs `default.audio.sink/source` metadata for `@DEFAULT_SINK@`), `filter-forward-format`, access-default,
  `node.features.audio.monitor-ports` (the call canceller links to the DAC monitor in monitor mode,
  `audio/aec3-spa/call-aec/call-aec.conf`).

`files/etc/pipewire/pipewire.conf.d/50-p2000-ark.conf`: `ark_adc` `priority.session` 1500 → 2100 (default
source, section 1). Driver priorities unchanged (`ark_dac` drives).

`files/etc/pipewire/pipewire.conf.d/40-p2000-lean.conf` (new): `module.x11.bell`, `module.jackdbus-detect`,
`module.portal`, `module.session-manager` false; `support.dbus = false` (PipeWire then has no D-Bus
connection; `module-rt` uses `sched_setscheduler` directly, which root may).

`files/etc/pipewire/pipewire-pulse.conf.d/40-p2000-lean.conf` (new): `pulse.properties` with
`pulse.cmd.device-manager/device-restore/stream-restore = false` (the conditions of `pulse.cmd` are matched
against `pulse.properties`, `module-protocol-pulse/cmd.c:99-106`, `pulse-server.c:5506`).

Not changed, on purpose: quantum settings (1024/1024/2048; lower wakeups only by more latency), pulse
`min.req`/`min.quantum`, `node.features.audio.no-dsp` (passthrough mode would skip the F32 conversion in
the data loop but mixes several streams into one S16 port; untested here, risky), `resample.quality`
(see `livi-audio-cpu.md`).

`check-inside.sh` (image check) now also: starts the services with the image's own ARK file turned into
null nodes, checks that WirePlumber loaded the profile without errors, that a `pulsesink` is linked to
`ark_dac` and a `pulsesrc` **without a device** to `ark_adc`, that `pactl` reports `ark_adc` as default
source, and that WirePlumber wrote no state file.

Image built once with these files (`kernel-boot/k612/rootfs/build.sh`, 2026-11-24):
`p2000-root.sqsh` sha256 `2f4097c3d643c221e7e92a2c91e36a88b8a722ced85c9bfe1b41ce4affd36f92`;
`check-image.sh`: `FAILED CHECKS: 0`, including the new linking checks [M].

No `trim.sh`/`build.sh` change was needed: all WirePlumber modules stay installed (unused ones are not
loaded), and `trim.sh` keeps plugin directories wholesale.

## 7. App-side changes (LIVI fork, for the owner of the LIVI patches)

Paths relative to `.local/mrlivi/native/crates/`. In order of expected effect.

1. **Stop or debounce the `pactl subscribe` reaction** (`livi-core/src/system_volume.rs:123-200`,
   `system_volume/pactl.rs:65-116`). Today every `'change' on sink` (fires on every stream link/unlink,
   section 2.5) spawns `pactl get-sink-volume` after a 120 ms debounce: 21 runs per Siri-like cycle
   offline. Options: an env switch (e.g. `LIVI_SYSTEM_VOLUME_FOLLOW=0`) or `huVolumeLinkSystem=false` in
   `config.json` (already honoured, `system_volume.rs:134-138`); or keep one long-lived pulse connection
   (libpulse in-process) and read the volume from the event instead of a new process; or a debounce of
   1 to 2 s and compare against the cached volume. Measured (watchers on vs. off, which also
   includes the idle `gst-device-monitor-1.0 -f`): WirePlumber 29 → 23.5, PipeWire 26 → 21,
   pipewire-pulse 49 → 44.5 ticks per cycle with the final profile.
2. **Keep the mic capture stream open between Siri turns** (`livi-audio/src/player/uplink.rs:67-207`:
   `Uplink::new`/`start`, `Drop` sets `Null`; created by `Conn::open_planned_mic`,
   `livi-cp/src/stack/feedback.rs:23-53`, closed in `teardown.rs:57-58`). A pool of one capture pipeline
   per (rate, channels, device), set to `Paused` (pulsesrc corks the stream) on close and `Playing` on
   reuse, would remove one node create/destroy, one rescan and the ADC's start/stop per turn.
   Offline `MICKEEP=1` (mic kept *running*, not corked): WirePlumber 23.5 → 20 ticks per cycle with the
   final profile, 41 → 39 with v0; pipewire-pulse and PipeWire then carry the continuous capture (+5 to +12),
   so the real gain needs the stream corked (`Paused`) between turns [M][I].
3. **Reuse realtime outputs for every codec, and park them corked**: the warm pool
   (`livi-audio/src/player.rs:353-416`, `:500-531`, `:836-872`) only covers realtime Opus; realtime AAC/PCM
   outputs go to `Null` on every TEARDOWN. `LIVI_AUDIO_WARM_PARK=paused` corks parked outputs (no graph
   change, the graph can then idle at a larger quantum); worth enabling once verified.
4. **Avoid the pulsesink probe stream and name changes**: each cold `pulsesink` creates a
   `pulsesink probe` stream first (section 2.6), doubling node creations (fixed raw caps in the test did not avoid it [M]). A fixed `media.name` in
   `stream-properties` would avoid the rename [I, not tested]; reusing outputs (item 3) avoids both. Another option is
   `pipewiresink` (one native stream, no pulse client, no pipewire-pulse manager) for the realtime
   outputs; needs its own latency tuning [I].
5. **Drop `gst-device-monitor-1.0` on this platform** (`livi-core/src/audio_devices.rs:182-292`: one-shot
   `refresh()` at start and after every `Device ...:` line, plus the long-lived `-f` monitor). The P2000 has
   exactly one DAC and one ADC; an env switch (e.g. `LIVI_AUDIO_DEVICE_MONITOR=0`) with a static list
   `ark_dac`/`ark_adc` removes a permanent PipeWire client (the PipeWire device provider) and the
   refresh bursts when call-canceller nodes appear.
6. **The camera watcher in livi-gst-host** (`livi-video-player/src/camera.rs:194-260`, thread `cameras`)
   runs a `GstDeviceMonitor` for `Video/Source`; the PipeWire device provider (rank PRIMARY+1) answers it,
   so gst-host holds another PipeWire client (thread `pipewire-main-l` on the unit). On the P2000 there is
   no camera; `GST_PLUGIN_FEATURE_RANK=pipewiredeviceprovider:NONE` in the gst-host environment, or an env
   switch to skip `watch_cameras`, removes it [I].
7. **Stream volume through the server**: none found for CarPlay streams (volume is the in-pipeline
   `volume` element, `player.rs:262`, `:782-797`); only `pactl set-sink-volume` on head-unit volume changes
   (`system_volume/pactl.rs:70-75`). Nothing to change; with `hooks.stream.state` off WirePlumber no longer
   stores those either.
8. Optional: `stream-properties` with `node.dont-reconnect`/`target.object=ark_dac` do not reduce the
   rescans (they run for all streams anyway); not recommended as a CPU fix.

## 8. Without WirePlumber, or without PipeWire: evaluation (not implemented)

### 8.1 PipeWire + pipewire-pulse with a tiny linker instead of WirePlumber

- What WirePlumber does that must be replaced [S]: link every new `Stream/Output/Audio` node to `ark_dac`
  and every `Stream/Input/Audio` to `ark_adc` (or to `target.object`/pulse `device=`, which the call
  canceller and `audioInputDevice` use, plus monitor ports for the canceller); configure the stream's port
  format (`PortConfig`, `si_standard_link` → `configure_and_link_adapters`,
  `modules/module-si-standard-link.c:519-610`); publish `default.audio.sink/source` metadata (can be static
  in `pipewire.conf` `context.objects` with `factory = metadata`); unlink on removal.
- `context.objects` and `pw-link` cannot do it: pulse streams appear and disappear at run time.
  pipewire-pulse's `pulse.rules`/`node.target` only set a target, they do not link.
- A ~100 to 200 line C program on `pw_registry` (`node` global → wait for ports → `link-factory` links
  per channel) would do it with no Lua, no event dispatcher and no param caching: the per-stream cost would
  drop to a handful of registry callbacks. It is also the one place every later PipeWire upgrade can break
  (PortConfig negotiation, latency, `node.autoconnect` semantics) and it loses `pactl move-sink-input`,
  default following and anything new LIVI might need.
- Recommendation: **not now.** After the trim WirePlumber is about half of pipewire-pulse per cycle offline;
  the app-side items 1, 2 and 5 remove more of the total (all three daemons) than replacing WirePlumber
  would. Revisit if the unit still shows WirePlumber above ~5 % during Siri after those.

### 8.2 LIVI straight to ALSA (dmix/dsnoop), no PipeWire at all

- Fits the hardware [I]: one DAC, one ADC, fixed S16LE 48 kHz stereo; LIVI already converts every output
  to exactly that (`player.rs:260-267`), ducking and stream volume are in-app.
- Gains [E]: no pipewire-pulse (the largest of the three per cycle), no WirePlumber, no PipeWire data loop
  conversion (S16 → F32 → S16), no pulse protocol copy; stream create/destroy becomes `snd_pcm_open` on
  dmix (an IPC semaphore and shared memory, no daemon). Likely the largest cut of all options for the Siri
  pattern; the unit's 7 to 10 % data-loop + 5 % pipewire-pulse + WirePlumber are the upper bound.
- Risks and costs: dmix needs mmap and sane period/timestamp behaviour from the ARK driver (unknown); each
  client mixes in its own process (more context switches with 3 to 4 streams; xruns of one client are
  silent gaps for that client only); no session-level routing, so the call echo canceller (PipeWire
  `module-echo-cancel` with the AEC3 SPA plugin, `call-echo-cancel.md`) and `audio/aec3-spa` work would have
  to move into LIVI's GStreamer graph (`webrtcdsp`-style or a custom element); system volume moves to an
  ALSA `softvol`/mixer; `pactl`/`gst-device-monitor` code paths must be switched off; Bluetooth audio
  through PipeWire is gone (not needed today); upstream LIVI assumes PulseAudio/PipeWire, so this is a
  P2000-only platform switch to keep in the fork.
- Recommendation: worth a measured spike **after** the app-side items, as a platform option
  (`LIVI_AUDIO_SINK=alsasink device=dmix`-style env, `alsasrc device=dsnoop`), keeping PipeWire as the
  default until the unit shows clean dmix playback, Siri capture and call echo cancellation.

## 9. To verify on the unit (read-only, short)

After booting the rebuilt stick root, with CarPlay connected:

1. Profile loaded and no hardware monitors: `wpctl status | sed -n '1,40p'` (only `ark_dac`, `ark_adc` and
   streams; no BlueZ, no MIDI bridge); `grep -E '^[EC]|failed' /tmp/wireplumber.log`.
2. Default source: `pactl info | grep -E 'Default (Sink|Source)'` → `ark_dac`, `ark_adc`.
3. No state files: `ls -la /root/.local/state/wireplumber/ 2>&1`.
4. Real-time scheduling still set without D-Bus: `ps -eLo pid,tid,cls,rtprio,comm | grep -E 'pipewire|data-loop|wireplumber'`
   (data-loop.0 should still be `FF` with an rtprio, as before).
5. BlueZ: `bluetoothctl show | grep -i uuid` — no `Audio Sink`/`Handsfree` UUIDs registered by PipeWire
   any more (compare with the previous image if recorded).
6. CPU during a Siri exchange with the same 3 s per-thread sampler and `threads.py` as session 2026-11-24b;
   compare WirePlumber's share (was 11 to 23 %).
7. ADC behaviour without idle suspend: after a Siri turn, `cat /proc/asound/card0/pcm1c/sub0/status`
   should read `state: SETUP` or `PREPARED`/closed-idle, not `RUNNING`; check that the next turn's
   capture starts without an xrun in `/tmp/pipewire.log`.

## 10. Unknown

- Absolute numbers on the unit; qemu-user ratios between Lua-heavy WirePlumber and memcpy-heavy
  pipewire-pulse are not the ARM Cortex-A5 ratios.
- Whether `support.dbus = false` changes anything on the unit beyond removing the D-Bus connection (RTKit
  does not exist there; RT setup was direct before [I]).
- Whether the ARK capture PCM idles cleanly when left open (no suspend) for hours; power draw.
- Whether `/dev/snd/seq` exists on the unit (only mattered for the now-disabled ALSA-MIDI monitor).
- The phone's real stream pattern per Siri turn (how many outputs, how often the music stream is
  recreated); the offline pattern is an approximation of the task description.
- Exact effect of app items 3, 4, 6 (not measured).
