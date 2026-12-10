# The fork rebased onto upstream LIVI 6f08c8c8 (2026-12-10)

The OpenP2000 fork of LIVI was based on upstream `e7b20b81` (2026-10-29). Upstream's main is now
`6f08c8c8` (2026-12-09): 416 commits later, 1146 files changed. The fork, 91 commits on branch
`codex/mrlivi-p2000` (tip `a5d7dc4b`), has been brought onto `6f08c8c8`. All of this was done offline.
Nothing was sent to the unit, and nothing in this note has been tried on the car.

## Where it is

- Fork checkout `.local/mrlivi` (worktree `.local/mrlivi-upstream`), new branch
  `openp2000/upstream-6f08c8c8`. `codex/mrlivi-p2000` is not changed; it is still the source of every
  build installed so far.
- The new branch has eight topic commits on `6f08c8c8`. `patches-proposed/` now holds those eight as
  `openp2000-000N-*.patch`, made with `git format-patch 6f08c8c8`. `git am` of the series on a clean
  `6f08c8c8` gives the branch's tree (checked, see below). The 66 older patches (aec, audio, core, knob, mic,
  mu, rt, st, ui) and their notes are in Git history before this change; they apply only to `e7b20b81`.
- How it was done: the 91 commits were squashed into one commit and that commit was rebased (197
  conflict hunks), because most of them touch files that upstream renamed or rewrote. The commit list of the
  91 is kept in the first topic commit's message. The squashed commit was then split by area.

## Upstream changes the fork had to follow

| Upstream | What the fork does now |
| --- | --- |
| `livi-gst-host` renamed `livi-output` (`LIVI_OUTPUT_BIN`) | The `arkfb-sink` feature is on `livi-output`. Core also reads the old `LIVI_GST_HOST_BIN`, and `build.sh app` still copies the binary as `livi-gst-host`, so installed start scripts keep working |
| `livi-runtime` renamed `livi-helper-stack`; helper main loop moved to `livi-helper/src/in_process.rs` | `LIVI_BT_PAGE_AT_ONCE` pacing ported onto upstream's new `Paging` reconnect loop; `LIVI_BT_POWER_FIRST` in `bt.rs` |
| Upstream dropped the `LIVI_CP_WIRED` and `LIVI_AA_USB` switches | Put back in `in_process.rs` (the P2000 start script set both to 0; since r6 `LIVI_CP_WIRED=1`, see the end of this note) |
| `livi-ui` is a library now (`main.rs` calls `livi_ui::main()`) | The crate is gated on its `desktop` feature, so the P2000 UI (`--no-default-features`, example `openp2000_simulator`) still builds |
| Core client: `Client::state()` removed, `mirror()` instead | `openp2000-keys` and the simulator's core link use `mirror().json` |
| Audio: a rate servo, a software equalizer, `paced` streams, and all audio threads raised to `SCHED_FIFO` 10 | The fork's realtime model is kept (sync in sink, warm outputs, bound, its own priority option). The servo runs only where the sink caps are fixed S16 stereo and the stream does not sync in the sink. Upstream's software EQ runs only on S16 stereo pads. New `LIVI_AUDIO_PROMOTE_THREADS=0` turns the blanket promotion off; the P2000 start script now sets it (the unit has one core, and the fork's own measured priority settings stay in charge) |
| Realtime sink: upstream gives it a 40 ms ring | Kept the sink's own ring plus `LIVI_AUDIO_REALTIME_SINK_ARGS`, as tuned on the car; the `paced` streams get upstream's 40 ms ring |
| Settings tree reorganised: Screen settings (was Window settings), Date and time, FM, CD, AirPlay, Allow pairing, cluster overlays, LIVI's EQ profiles and audio info, two zoom key bindings | The P2000 profile hides all of these, so the unit's tree is the same as before (Devices, CarPlay, Car, Audio, System). Pairing stays on and AirPlay off by their defaults |
| Settings dialogs and `read_only` rows removed | Fork pages follow; the "info" rows of the web interface page are plain rows |
| Media and DAB pages redesigned | Upstream's layout is used. The fork's own media restyle is dropped, apart from its round buttons. **Owner to review** (`media-disconnected.png` from the simulator) |
| Slint 1.19.1, `libc 1.0.0-alpha.5` | The simulator's prebaked textures follow Slint 1.19's API |

Dropped from the fork in the rebase, all Pi-only and unused on the P2000: the compositor boot trace,
`videobox`, the OpenNBT map preview in the Home Navigation tile, and the `carPlayNavTile` setting. The docs
that described the map preview now say it was dropped. `carPlayHlsVideo` is kept as a configuration key
(default true, false in the P2000 profile); it has no settings row any more upstream.

Known difference: Android and iOS builds get the `desktop` feature unless built with `--no-default-features`.
Neither is built for the P2000.

## Kept P2000 behaviour, and how each was checked

All offline: cargo tests and the simulator. Nothing below has been confirmed on the car.

| Behaviour | Offline check |
| --- | --- |
| Knob input, touch as a config option (`carPlayPrimaryInput`) | `openp2000-keys` tests; simulator `--check` key and touch passes; livi-core P2000 profile tests |
| Home key and Back at the top of a page open Home | Hook put back in `keys_ui::key()`; `livi-ui` lib tests; simulator `home-back`, `home-touch-back` |
| Reverse view (camera, guidelines, radar, the six MCU rows) | Simulator `reverse-*` frames and the Car page checks; `livi-ui-model` profile tests |
| Equalizer (the MCU's DSP) | `dsp_eq` tests; simulator `dsp-eq-*` (saved, sent, not sent when sending is off) |
| Call quality | `call_audio` tests, `livi-cp` call microphone tests; simulator `call-quality-*` |
| SSH access and web interface pages | `ssh_access`, `web_setting` tests; simulator `ssh-access-*`, `web-interface-*` |
| About: "Based on: LIVI by Lasse Heitgres (https://github.com/f-io/LIVI)" and LIVI's copyright (NOTICE 7(b)) | Simulator `--check` asserts the row; `about-*` frames |
| The fork's NOTICE addition | `NOTICE` is byte-equal to the fork's |
| Kept settings (`ui-settings.conf`) | `kept` tests; simulator `kept-settings-test`; `rootfs/test-carplay-config.sh` reads the list from the new series |

## Results (2026-12-10)

Toolchain `beta-2026-10-18` in `mrlivi-builder:0.1`, offline (`--network none`), with its own build cache
(`.local/mrlivi-build-upstream`: shared cargo, rustup and sysroot, its own target and artifacts).

Cargo tests (host, x86_64 in the container), all passing after the fixes listed above:

| Crate | Tests |
| --- | --- |
| livi-core-proto | 69 |
| livi-core `--features p2000` | 446 |
| livi-audio (its examples build) | 66 |
| livi-media | 30 |
| livi-cp | 211 |
| livi-helper-stack | 79 + 7 + 3 + 2 |
| livi-helper | 2 |
| livi-ui-model | 232 |
| livi-output `--features arkfb-sink` | 101 |
| livi-video-player `--features arkfb-sink --lib --examples` | 14 + 2 |
| openp2000-arkfb / openp2000-keys / openp2000-ark-video | 28 / 20 / 19 + 3 |
| livi-ui example `openp2000_simulator --no-default-features` | 47 |
| livi-ui lib (desktop) | 11 |

The upstream tests changed for the P2000: two livi-core tests now pin the desktop profile or the
P2000's lack of a cluster tile; the realtime sink test now states the fork's ring
(`a_realtime_sink_keeps_its_own_ring_and_no_audio_is_thrown_away`); the P2000 profile tests now count 39 key
bindings (upstream added zoom in and out).

Simulator: `OPENP2000_PROFILE=p2000 openp2000_simulator --width 1280 --height 480 --check` (host build)
passed (`"check":"pass"`), writing 155 frames and reports. Frames looked at: Home, About, the media page,
the reverse view with the radar, the equalizer.

`platform/p2000/build.sh` with `OPENP2000_BUILD=.local/mrlivi-build-upstream`, all four modes exit 0:
`ui` (static armv7 musl `openp2000-ui-armv7`, Slint software renderer), `video` (`openp2000-h264-armv7`),
`app` (dynamic armhf `livi-core` with the P2000 profile, `livi-helperd`, `livi-gst-host` built from
`livi-output`, `openp2000-keys`, `arkfb_smoke`, against the cached stick-root sysroot), `tests`. These
binaries carry a `-dirty` build id (built before the commits were made) and are for checking only: nothing
was copied to an image or to the unit.

Patches: `git am` of `openp2000-0001..0008` on a clean `6f08c8c8` (temporary worktree) applies all eight;
the resulting tree is byte-equal to the branch's (tree `0d9154fb`). `rootfs/test-carplay-config.sh`: all
checks passed, and it now finds `settings/kept.rs` in patch 0004.

Image side: `rootfs/files/usr/local/sbin/openp2000-carplay` now sets `LIVI_AUDIO_PROMOTE_THREADS=0`.
Cores built from the old branch ignore the variable. No image was built with the new binaries.

Workstation paths in the fork's Pi-era docs (`SESSION_HANDOFF.md`, `BMW_CIC_PROJECT.md`, the evidence JSON,
`platform/p2000/README.md`) were replaced with `<workspace>` and `<P2000 repository>`, and the patches are
authored with the GitHub noreply address.

## Not verified

- Nothing has run on the unit: no CarPlay session, no audio, no video, no knob, no reverse camera, no EQ sent to
  the MCU. A car test needs the owner's approval and should start from the last proven state.
- Upstream's new audio paths (servo, software EQ, `paced` streams) are switched off or kept out on the P2000 by
  the choices above, but their CPU cost on the unit has not been measured.
- `livi-helper-stack` reconnect pacing was rewritten onto upstream's loop. Its unit tests pass; a real phone
  reconnect after a cold start is not tested.
- The intermediate topic commits are not built one by one; only the whole series is.
- `platform/p2000` still links the `video` binary against libraries from a local copy of the stock root
  (`/vendor-root` in `build.sh`, `vendor-linker.sh`), as before the rebase. This is unchanged here and is
  worth its own look.
- The media page now has upstream's layout; the owner has not reviewed it.

## r6 UI fixes after the r5 car test (2026-12-10, later)

Fork tip `57f4556b` (was `ffb2794d`), still nine topic commits on `6f08c8c8`; the changes are folded
into 0004, 0005 and 0006. All offline: nothing below has been tried on the car.

- Call quality page removed (UI and settings model). `audio/aec3-spa/call-aec/openp2000-call-aec`
  always uses the AECM profile (the r5 page's "Light (low CPU)", which the owner calls Low); it
  ignores `ECHO_CANCELLER` values other than `aecm`, `OPENP2000_CALL_AEC_PROFILE`, and the r5
  user file `/var/lib/openp2000/call-audio.conf` (still kept by the installer, no longer read).
  The other call settings come from the image's `/etc/openp2000/call-audio.conf` only.
- Settings lists: the simulator binary now sets upstream's `focus-rows`, so the list scrolls with
  the knob and every row of About (and any long page) is reachable. Before, `focus-rows` was empty
  after the rebase and nothing scrolled.
- Media page: knob stops Back, previous, play/pause, next (the cover is not a stop); push or touch
  sends `Action::PhoneMedia` to core, the path LIVI's own media page uses on a unit without a
  radio, which core passes to the active CarPlay session. Whether the phone obeys is not verified.
- Back chevron as the first stop on the Media page and on CarPlay's page while no phone streams
  (switches off by default in upstream's slint). Settings pages already had it.
- Settings > System > Web interface: "Show Wi-Fi password" shows the access point's network name
  and passphrase (read from the hostapd configuration the UI already reads the SSID from) until
  the page is left. No QR code: no QR encoder in the workspace's dependencies.
- Start script: `LIVI_CP_WIRED=1`. The kernel needs `CONFIG_TUN` for LIVI's userspace NCM bridge
  (`/dev/net/tun`); added to `inner.sh` and `verify.sh`, kernel not rebuilt.
