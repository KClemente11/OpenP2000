# The real UI beside CarPlay on the P2000: projection state, the switch, and a first stage

Offline work on 2026-11-23 against fork commit `c29073b9` (branch `codex/mrlivi-p2000`,
`.local/mrlivi`). Nothing here was run on the unit. Labels: **[R]** read in source (file:line, paths
under `native/crates/` unless stated), **[B]** built or run in a container, **[U]** already observed on
the unit (from `docs/KERNEL_612.md`), **[I]** inferred, not checked.

Proposed patch (not applied to the fork): `patches-proposed/ui-0001-openmmi-ui-core-client-and-projection-switch.patch`.

## 0. Summary

| Question | Answer |
| --- | --- |
| How does core tell a UI what is in front? | One field of the shared state, `front.main` (`livi`, `projection`, `cluster`, `camera`), sent in `welcome` and as `patch` messages. There is no separate "projection visible" message [R]. |
| How does a UI ask to show or leave the projection? | `ToCore::Action { Action::Show { screen: main, front } }` [R]. |
| What does the phone's "car" (OEM) icon do? | The phone sends the command `requestUI`; core sets its wish for the main screen to `livi`, and `front.main` changes. Two log lines are printed [R]. |
| What happens to that today, headless? | Core flips `front.main` to `livi`, nothing on the screen changes (the video keeps playing on `fb4`), and from then on core drops the knob keys because the projection is "not in front". Nothing can ask for the projection again, so the controller is dead in CarPlay until core restarts [R+I]. Not observed on the unit. |
| Who moves video above or below the UI upstream? | The Wayland compositor, on `videoshow video 0/1` from core. Without the compositor that command goes nowhere [R]. |
| Does the P2000 need an ioctl for the switch? | No. The video layer is below the UI layer; zero pixels on `fb0` let it through [R, U]. The UI page that shows the phone already draws nothing; the framebuffer writer only has to stop forcing those pixels opaque [R]. |
| First stage | The existing framebuffer UI gets a `--core` mode: client of the running core, follows `front.main`, sends `Action::Show`, routes keys, writes holes. One new file and one changed example in the fork; no core, protocol, kernel or root filesystem change. |

## 1. How it works today

### 1.1 Messages [R]

- UI to core (`livi-core-proto/src/message.rs:13-23`): `Hello`, `Resync`, `Input`, `Action`, `Path`, `Spectrum`,
  `LinkSpeed`, `MapPreview`. Core to UI (`:27-52`): `Welcome { state }`, `Refused`, `Patch { ops }`, `Reply`,
  `Spectrum`, `OpenPage`.
- The state has `front: PerScreen<Front>` (`state.rs:16`), `Front = Livi | Projection | Cluster | Camera`
  (`state.rs:389-394`, lower case on the wire, test at `:449-458`), and `sessions.active` (null without a phone).
- `Action::Show { screen, front }` (`message.rs:60-63`) is the only request about what is in front. Core's server
  writes it into a watch channel (`livi-core/src/server.rs:162-165`); the projection task reads the channel
  (`projection.rs:691-696`) and calls `asked()`.
- Keys: `ToCore::Input { Input::Key { code, down } }` (`input.rs:12`, `server.rs:357`). Core accepts only clients
  with its own uid (`server.rs:303-305`) and protocol 11 (`livi-core-proto/src/lib.rs:17`).

### 1.2 Core's decision (`livi-core/src/projection/screens.rs`) [R]

- `wants.main` is what the UI last asked for. It starts as `projection` when the start page is `/`, the default
  (`projection.rs:363-373`).
- `front_main()` (`screens.rs:8-22`): the reversing camera wins; otherwise `projection` only while the active
  session has video, else `livi`. A call or Siri ("attention") forces `projection` for its duration.
- `asked()` (`:24-44`) copies a screen's wish into `wants` **only when it differs from the previous request** for
  that screen (`:29-31`). A change to `projection` sends the phone a knob "home" and asks for a key frame
  (`:37-42`), so returning to CarPlay lands on CarPlay's home screen.
- `host_ui()` (`:93-99`): `wants.main = livi`. Called for `CpEvent::HostUiRequested` (`projection/cp.rs:104-109`).
- `publish()` writes the result into the state (`projection/sessions.rs:306-345`); the hub sends the patch.
- Because of the "only when it differs" rule, a UI must echo every page change with `Action::Show`: after
  `host_ui()` core's `wants.main` is `livi` while the last *request* is still `projection`; a new request for
  `projection` would be ignored unless the UI first said `livi`. LIVI's UI does that echo
  (`livi-ui/src/main.rs:172-176` then `:264-274`).

### 1.3 The phone's OEM icon [R]

- Core advertises the icon whenever icons exist: `oemIconVisible`, `oemIconLabel`, `oemIcons`
  (`livi-cp/src/info.rs:350-368`). Default icons are built in (`livi-core/src/carplay.rs:16`, `:301-325`); the label
  is `oemName`, default "OpenP2000" (`carplay.rs:384-388`, `livi-core-proto/src/config.rs:500`). So the icon is
  offered on the unit today [R]; whether it is on the phone's screen there was not checked.
- A tap sends the command `requestUI` with a URL. `videoplayback:` is the phone's video player; anything else
  prints `[cpStack] requestUI <url> → host UI requested` and emits `StackEvent::HostUiRequested`
  (`livi-cp/src/stack/commands.rs:20-28`), which becomes `CpEvent::HostUiRequested` (`livi-cp/src/manager.rs:495`)
  and prints `[core] CarPlay asks for the car's own UI` (`projection/cp.rs:105`).
- Core tells the phone nothing in return: no `changeModes` outside the video-playback path
  (`livi-cp/src/video_playback.rs:81` is the only sender). The phone keeps streaming its screen [R+I].

### 1.4 What LIVI's UI does (`livi-ui/src/`) [R]

- `follow.rs:81-100`: `sessions.active` non-null is `PhoneState::Streaming`; a change of `front.main` is
  `Update::Front`.
- `main.rs:172-176`: `front = projection` opens the projection page; any other front while on the projection
  page opens Home. `main.rs:264-274` (`reported`): every page change sends `client.show(Screen::Main, front)` and
  `client.path(..)`.
- `ui/app.slint:136` window background transparent; `:99` hides the top bar on the projection page while
  streaming; `ui/projection.slint:18` the page itself is transparent while streaming. Nothing is drawn there.
- Keys (`livi-ui-model/src/keys.rs:125-135`): with the projection page streaming, every bound key goes to core
  (`Outcome::ToCore`); otherwise navigation keys drive the UI and media/voice keys still go to core. There is no
  key that leaves the projection: the phone's icon is the way out, and the mouse/touch on the top bar.

### 1.5 What the compositor does on Linux [R]

`follow_state` (`livi-core/src/services.rs:453-518`) mirrors `front.main` to the compositor:
`plane.set_visible(front == projection)` and `video.set_presented(..)` (`:495-498`), which are the control lines
`videoshow video 0|1` (`livi-media/src/planes.rs:144-146`, `livi-media/src/compositor.rs:341-344`). The task
runs with or without a compositor (`services.rs:251-257`); with `LIVI_NO_COMPOSITOR=1` no compositor is started
(`compositor.rs:139`) and the lines have no reader. `livi-gst-host`, and so the `arkfb` sink, is never told.

### 1.6 Headless mode and the OEM icon [R+I]

With `LIVI_NO_UI=1` (`resources.rs:63-67`) and `openp2000-keys` as the only client:

1. The phone sends `requestUI`; both log lines appear in core's log [R].
2. `wants.main` becomes `livi`, `front.main` becomes `livi`, a patch goes to every client; `openp2000-keys`
   only reads `config` [R].
3. The picture stays: the sink keeps showing frames on `fb4`, and `fb0` is still zeros [I].
4. Core now drops left/right/up/down/select/back/wheel, because `front_main() != projection` and those keys do
   not "work behind" (`projection/input.rs:96-98`, `projection.rs:272-285`). Home, media, phone and voice still
   pass [R].
5. Nothing sends `Action::Show { main, projection }`, so this lasts until core restarts [I].

So today the icon is a trap for the knob. It was not reported from the unit sessions; if the controller ever
"stopped working in CarPlay", look for the two log lines.

## 2. Design: a framebuffer UI that is a core client, no compositor

### 2.1 The layers [R unless marked]

- `fb0` is OSD1 with per-pixel alpha: alpha 0 made the whole UI invisible on the panel [U]
  (`openp2000_simulator.rs` comment in `write_rect`). The video layers are below OSD1 (priorities kept from the
  firmware; `video-display-dmabuf.md`, "Coexistence").
- OSD1 also has a black colour key, enabled in `set_par` (Limcet driver `ark1668_lcdfb.c:689-690`, value
  `(1<<24) | 0x10 0x80 0x80`, limited-range YCbCr black; the driver comment says "NOT YET HARDWARE-TESTED"). The
  vendor's own CarPlay window relies on it: it paints RGB black where video should show (same comment).
- Zero pixels on `fb0` are therefore transparent by both rules, and CarPlay was seen on the panel with `fb0`
  zeroed [U] (`carplay-bringup.md` step 3).
- Offered by the driver: `ARKFB_SHOW_WINDOW_REAL` / `ARKFB_HIDE_WINDOW_REAL` (enable bit of the layer the fd
  belongs to; on a video layer patch `0010` also drops the imported buffers on hide), `ARKFB_SET_BLEND`
  (`alpha_blend_en`, `per_pix_alpha_blend_en`, `blend_mode`, layer alpha, per layer), `ARKFB_SET_WINDOW_PRIORITY`
  (five priorities at once), `ARKFB_SET_REG_VALUE` (`ark_lcdc_common.h:229-318`, `ark1668_lcdc_funcs.c:1211-1234`,
  `:1341-1358`, `:1664-1694`; Limcet tree in the `p2000-k419-src` volume). The fork's `openp2000-arkfb/src/abi.rs`
  has only show/hide, init, vsync, layer id and the dmabuf pair. Patch `0010` adds no blend control; it counts
  opens of a video fb and hides the layer on the last close (`0010`, `ark1668_lcdfb_open/release`).

Decision: **no layer ioctl for the switch.** The UI owns `fb0`. Showing CarPlay = the UI draws its (empty)
projection page and writes those pixels as zeros. Leaving CarPlay = the UI draws an opaque page. The video layer
keeps running underneath, as upstream keeps the stream running behind its menus.

Two things this leaves open, both for the unit:

- **Black UI pixels.** If the colour key really matches, opaque pure-black UI pixels are holes too, and while
  CarPlay plays behind the home screen the video would show through them. Pure black is rare in the UI (the top
  bar ends at `#030306`; `#000000` appears as a 1 px border in `home.slint:132` and behind the simulator replay
  only), but anti-aliased or image pixels can be black [I]. If it shows: hide the video layer while the UI is in
  front (stage 3), or clear bit 24 of the colour-key register, since per-pixel alpha already does the job.
- **Cost of decoding behind the UI.** The phone keeps sending 30 frames a second and the sink keeps presenting
  them while the home screen is in front. It is what upstream does, but on one Cortex-A5 it competes with the
  UI's software rendering. Measured nowhere yet.

### 2.2 The UI process

The simulator example already has everything but the core connection: `FramebufferPlatform`,
`LinuxFramebuffer`, partial repaint, the P2000 art, the focus model (`openp2000_simulator.rs`). Stage 1 adds a
`--core` mode to it instead of a new binary; the move into `livi-ui/src` behind a feature is stage 2.

- **Connection.** `livi_core_client::Client` (already a dependency of `livi-ui`), socket from
  `LIVI_CORE_SOCKET` or `$XDG_RUNTIME_DIR/livi/core.sock`, retried for ever, again one second after a loss. With
  no core the UI is the stand-alone UI it is today, so it can be started first and core later (start-up time).
- **Following core** (as `main.rs:172-176`): `front.main` becoming `projection` opens the projection page; becoming
  anything else while on that page opens Home. `sessions.active` sets `PhoneState`. One addition over upstream:
  a session that starts brings the projection page up (a car shows CarPlay when the phone connects; upstream
  gets this from its start page).
- **Asking core.** After every event the UI compares its page with what it last told core and sends
  `Action::Show { main, projection | livi }` when they differ (the echo of section 1.2). It says nothing before
  it has applied the welcome state, so a UI that starts while CarPlay is in front adopts it instead of taking
  the screen away.
- **Holes.** With `--core`, pixels the renderer left at alpha 0 are written as `00 00 00 00`; all others
  `B G R ff` as before. Slint clears a changed region to (0,0,0,0) when the window background is transparent
  (`i-slint-renderer-software-1.18.1/lib.rs:669-685`, `draw_functions.rs:888-890`), and the projection page draws
  nothing while streaming, so the switch to that page writes a full screen of zeros.
- **Who starts it.** Stage 1: by hand. Later: the init, before core, so the home screen does not wait for the
  services; `LIVI_NO_UI=1` stays. Core's own `UiSupervisor` could start it (`LIVI_UI_CMD`, `ui.rs:56-83`; without
  a compositor it spawns the command at once with `LIVI_CORE_SOCKET` set, `services.rs:184-189`), but then core
  start-up delays the first picture and a clean UI exit stops core (`ui.rs:124-128`).

### 2.3 Keys

One reader per FIFO, and core does not pass keys on to clients, so the UI reads the listener's lines and
`openp2000-keys` does not run beside it (it stays for the headless mode).

| State | Key | Goes to |
| --- | --- | --- |
| Projection page, phone streaming | tilt, rotate, push, next, previous, voice | core, as the code the user's bindings give the action (the `openp2000-keys` mapping, wheel binding first, else direction) |
| same | Back, short | core, sent as press+release when the key is released |
| same | Back held 0.7 s, or a `Home`/`Menu` name | the UI: Home page, and `Show { main, livi }` |
| any other page | tilt, rotate, push, Back, Home | the UI's focus model (rotation = left/right) |
| any other page | next, previous, voice | core (core lets them through behind the UI) |

The listener's map has no Home/Menu code today (`initramfs/init:165`); the long Back is the way out until the
iDrive MENU code is captured and added as `..:Menu`. Back is sent on release because the listener does not
write the MCU's hold state; core acts on the press only for CarPlay, so nothing is lost but the press length.

Not in stage 1: the listener's `signal` lines (headlight to `nightMode`), which `openp2000-keys` handles with
`--headlight-night`. With the UI reading the FIFO they are ignored, so night mode does not follow the
headlights while the stage 1 UI runs.

## 3. Stages

Each is one short unit session on top of the proven bring-up (`carplay-612` to a CarPlay session).

| Stage | What | Files (fork unless marked) | Size | Unit test |
| --- | --- | --- | --- | --- |
| 1 | `--core` mode of the framebuffer UI: follow `front.main`, `Action::Show`, key routing, holes. Patch `ui-0001`. | new `livi-ui/examples/openp2000/core_link.rs` (320); `livi-ui/examples/openp2000_simulator.rs` (+248), `.md` (+22) | 3 files, +590 -8 lines, about 170 of them tests | Section 4 |
| 2 | Real model. Settings read core's state and write `Action::SetConfig` / other actions instead of the fake JSON; now playing, phone name, clock, dark/night look from `config`; media page actions. Headlight signal handled in the UI (or the listener given a second FIFO). | `openp2000_simulator.rs` (`Controller::change`, `state`), `core_link.rs`; `openp2000-keys/src/keys.rs` shared as a small lib or its 40 lines copied | 300-500 lines | Change a setting from the knob, see it in core's `config.json`; track title on the home tile while CarPlay plays behind |
| 3 | Start-up and packaging. Example becomes a binary behind a `livi-ui` feature (`fbdev`, no `desktop`); the init starts it before the services; `openp2000-carplay` stops starting `openp2000-keys` when the UI runs; rootfs lists the binary. | `livi-ui/Cargo.toml`, `livi-ui/src/fb/*` (moved code), `platform/p2000/build.sh`; this repo: `kernel-boot/k612/initramfs/init`, `rootfs/*.sh`, `unit.sh` | mostly moves; about 150 new lines | Cold boot: time to home screen, then phone connects and CarPlay appears without a command |
| 4 | Only if stage 1 shows the need: video layer off while the UI is in front (UI opens `fb4` for one `ARKFB_HIDE_WINDOW_REAL` / `SHOW_WINDOW_REAL`, or the `arkfb` sink stops presenting on a new host message), and/or the colour key off. | `openp2000-arkfb` (abi already has both ioctls), `core_link.rs`; or `livi-host-proto` + `livi-video-player/src/arkfb.rs`; kernel only for the colour key | 50-150 lines | Black areas of the home screen with CarPlay behind; UI frame times with and without video behind |
| 5 | Touch stays a flag: pointer events for cars with a touch panel go through the same client (`Input::Pointer`), from an evdev reader; knob cars never open it. | new input source next to the key thread | 150 lines | not on this car |

Upstream-facing: stages 1-3 touch only files the fork added (`examples/openp2000*`, `openp2000-keys`,
`platform/p2000`) plus one feature in `livi-ui/Cargo.toml` in stage 3. No change to `livi-core`,
`livi-core-proto` or `livi-cp` in any stage but the optional sink message of stage 4.

## 4. Stage 1 patch

`patches-proposed/ui-0001-openmmi-ui-core-client-and-projection-switch.patch`, `git format-patch` against
`c29073b9`; applies with `git am` or `git apply --index`.

- `examples/openp2000/core_link.rs` (new, in a subdirectory so cargo does not take it for an example): `Seen`
  (front, streaming) read from the state; `Keys::route` (the table of 2.3, pure); `connect` (socket thread with
  reconnect). Unit tests for the state reading and every routing rule.
- `examples/openp2000_simulator.rs`: `--core`; `run_with_core` (one channel for key lines and core events, then
  `Action::Show` echo, then the existing `snapshot` to draw); `follow_core`; `HOLES` in `write_rect` and a test.
  The other modes are byte-for-byte the old paths (`HOLES` off).
- `examples/openp2000_simulator.md`: the mode's description.

Check status: see section 5.

### Unit session for stage 1 [I: commands follow `unit.sh livi-ui` and `livi-key-bridge.md`, not run]

1. Bring-up to a CarPlay session as proven (`unit.sh up-612`, `carplay-612`), phone connected, CarPlay on screen.
2. Upload the UI built by `platform/p2000/build.sh ui` as `unit.sh livi-ui` does, but do not start it yet.
3. Stop the key bridge (`killall openp2000-keys` in the chroot); start the UI outside the chroot:
   `LIVI_CORE_SOCKET=/newroot/run/user/0/livi/core.sock ./openp2000-ui --width 1280 --height 480 --output /tmp/openp2000-ui/out --framebuffer /dev/fb0 --core <> /run/p2000-keys > /tmp/openp2000-ui/log 2>&1 &`
4. Expect, in order:
   - log `connected to core`; the screen still shows CarPlay (the UI adopted `front = projection` and wrote
     zeros); the knob still drives CarPlay; a short Back goes back inside CarPlay.
   - hold Back about one second and release: the home screen appears. Look at dark areas for video showing
     through. Core's log has no `requestUI` line for this.
   - select the CarPlay tile: CarPlay returns, on its own home screen.
   - with the knob, select the car icon in CarPlay: the home screen appears; core's log has
     `[cpStack] requestUI ... → host UI requested` and `[core] CarPlay asks for the car's own UI`.
   - next/previous on the steering wheel change track while the home screen is in front.
   - `killall livi-core`: the UI logs `core is gone`, shows Home, keeps working; after `carplay-612` again it
     logs `connected to core` and CarPlay comes up when the session starts.
5. To go back to the headless state: `killall openp2000-ui`, zero `fb0`, start `openp2000-keys` again.

## 5. Verified and not verified

Verified offline:

- Every statement marked [R] above, at the cited lines of `c29073b9` and of the Limcet driver tree.
- [B] The patch, on a scratch clone of `c29073b9`, in `mrlivi-builder:0.1` with no network, a private copy of
  the cargo registry and a private target directory (the shared caches and the fork were not written):
  `cargo test --offline -p livi-ui --example openp2000_simulator --no-default-features` builds without warnings
  and passes 8 tests (5 new routing/state tests, the new hole test, the 2 existing framebuffer tests). Host
  architecture (aarch64 Linux) only; the armv7 musl `embedded` build was not made. `git apply --check` of the
  patch against the fork passes.
- [B] `patches-proposed/ui-0001-smoke.py`: the built example with `--core --partial-repaint` against a fake
  core on a Unix socket (framing and message shapes from `livi-core-proto`, not the real core). 21 checks
  passed: no request before the welcome; a projection in front at start is adopted and echoed; keys reach core
  under the bindings; short Back is a tap, long Back asks for `livi`; no echo loop; only media keys pass behind
  the UI; the CarPlay tile asks for `projection`; a `front = livi` patch (what the OEM icon causes) opens Home
  and is echoed; reconnect after the socket closes; a starting session brings the projection up.
- [B] Rendered alpha, counted in the frame buffer of that run with a temporary print: the projection page
  while streaming is 614400 of 614400 pixels at alpha 0; Home and the idle projection page have none, and no
  pixel with partial alpha. So the hole rule writes a full screen of zeros for CarPlay and nothing but opaque
  pixels otherwise.

Not verified:

- Anything on the unit: that the UI process can connect to core's socket through the chroot path; that zeros
  written by `pwrite` on `fb0` show the video exactly as the zeroed `fb0` of the headless runs did; the colour-key
  behaviour of opaque black; UI responsiveness with CarPlay decoding behind it.
- That the phone shows the OEM icon on this single knob-only display and sends `requestUI` when it is selected
  with the knob; the log lines were not looked for in the unit sessions' logs.
- That the phone tolerates its stream being covered without being told (upstream does the same behind its own
  menus, with a compositor).
- The home-on-return (`Do::Home`, `screens.rs:37-40`) may not be wanted on a car where the user leaves CarPlay
  briefly; changing it means touching `livi-core`, not done.
- The auto-switch to CarPlay when a session starts also fires while the user is in Settings; a flag for it
  belongs to stage 2.
- Animations: the UI still runs on the simulator's stepped clock (`advance`, `settle`), so transitions are
  drawn in their final state, as on the unit today.

## 6. 2026-11-23, after the first unit session: five reported items, patches `ui-0002` to `ui-0006`

Offline work against fork commit `8b98110c` (stage 1 is in the fork as `11555ee0`). Nothing here was run on
the unit and nothing was applied to the fork. Labels as above. Line numbers are those of `8b98110c`, paths
under `native/crates/livi-ui/examples/` unless stated.

Patches in `patches-proposed/`, a series in this order (`git am`; each builds and passes its tests on its
own, but they touch the same loop and are not independent of each other):

| Patch | Item | What it does |
| --- | --- | --- |
| `ui-0002-openmmi-ui-first-frame-after-core-state.patch` | (c) | Writes nothing to `fb0` until core's state is there. |
| `ui-0003-openmmi-ui-no-video-line-seam-holes-colour-key.patch` | (d) | Seam row redrawn, holes only on the phone's page, near-black kept off the colour key. |
| `ui-0004-openmmi-ui-key-release-follows-press.patch` | found while testing (e) | First knob push after every return from CarPlay was ignored. |
| `ui-0005-openmmi-ui-headlight-night-mode.patch` | (b) | Headlight signal to core as `nightMode`. |
| `ui-0006-openmmi-ui-settings-and-status-from-core.patch` | (a) | Settings pages and home status from core's state. |
| `ui-0002-smoke.py` | all | Fake core, fake telemetry port, a file standing for `fb0`; 66 checks. |

No `Cargo.toml`, core, protocol or Slint file changes; `platform/p2000/build.sh ui` builds the result as it
is. New files: `examples/openp2000/night.rs`, `examples/openp2000/core_state.rs`,
`openp2000-keys/src/night.rs` (compiled by `openp2000-keys` and, through `#[path]`, by the UI example).

### 6.1 (c) One flicker of the UI at start-up [R, B]

Cause [R]: `main` opened the home page (`openp2000_simulator.rs:1390`), rendered it and wrote it to `fb0`
(`:1403`, the first `snapshot`) before `run_with_core` (`:1434`) had even connected to core (`:1560`). Core's
welcome then turned the page into the transparent one. With CarPlay playing that is one opaque home frame over
the video, for as long as the connection and the welcome take. There is no clear of `fb0` at start; the device
is only opened (`:1736-1798`).

Fix: the connection is started before the UI is built; frames are rendered into the UI's own buffer but not
written while a `Hold` lasts. The hold ends with core's first state, with a failed first connection attempt
(no core: the home page appears without delay), with a refusal, or after `--core-wait` ms (default 3000). The
first write is the whole frame as it then is. Also: a session that already runs behind the UI when the UI
starts (core says `front = livi`) no longer pulls the projection to the front; only a session that starts
later does.

### 6.2 (d) "One weird line with garbled pixels" [R, B]

Found, in the order of how well they fit the report:

1. **Seam at pixel row 49, full width** [B, reproduced]. The top bar is `62px * nbt-scale` high
   (`ui/app.slint:152`), and `nbt-scale` is 0.8 at 1280x480 (`ui/theme.slint:70`): 49.6 px. Slint's partial
   renderer clears the changed region rounded outwards to whole pixels and redraws only items that reach into
   the unrounded region (`i-slint-renderer-software-1.18.1/lib.rs:654-686`). When the page below the bar
   changes (Home to Media, Settings or the dashboard and back), row 49 is cleared to transparent and the bar is
   not drawn again. Stage 1 wrote transparent pixels as zeros (`openp2000_simulator.rs:1853-1859`), so that row
   was a 1280x1 hole: a line of the phone's video across the screen, until the bar was next fully redrawn (a
   switch to CarPlay and back repaints everything). Comparing the partial repaint with a whole-frame repaint of
   the same 53 key steps, this row was the only difference, at 28 of the steps. Fixed: rows and columns that a
   partial repaint leaves cleared are redrawn as whole pixels in the same frame (`seams`); after the fix the
   two runs are identical at every step.
2. **Opaque black is a hole too** [R for the key, B for the pixels]. OSD1's colour key is limited-range black
   (section 2.1). The home page has two 187 px lines of `#000000` at rows 248 and 434, x 172 to 358, and two
   1 px columns between them (the media tile's inner border, `ui/home.slint:131-132`), plus about 220 pixels
   in the roundel (31 rows around row 36). Fixed in the writer: with `--core`, opaque pixels with every channel below
   4 are written as (4, 4, 4) (`KEY_FLOOR`); `--keep-black` turns that off for a comparison on the unit.
3. **Any transparent pixel was a hole on any page** [R]. Now only the page that shows the phone has holes;
   other pages are written opaque as a whole, and a change between the two rewrites the whole frame.
4. Checked and found correct [R, B]: `write_rect`'s offset and stride arithmetic (`:1879-1881`), the clipping of
   Slint's rectangles (`:1035-1047`), the zero frame (614400 of 614400 pixels zero after every switch) and
   the return (byte-identical home frame after each of three round trips).
5. Not a UI matter, left open [I]: the rows are written with one `pwrite` each and not in step with the
   panel's refresh, so a switch can tear for one refresh; and whatever the video layer itself shows.

### 6.3 (e) and the ignored knob push [R, B]

Stage 1 already sends next, previous and voice to core from any page (`openp2000/core_link.rs:115-120`,
`:145-147`); the smoke run now checks all three from the home screen. While writing that check: selecting the
CarPlay tile changes sides between the press and the release of the knob; the release went to core
(`core_link.rs:132-164`), the UI's held-key set kept "Enter" (`openp2000_simulator.rs:853`) and the next push was
taken for a repeat and dropped (`:858`). So after every return from CarPlay the first push did nothing.
`ui-0004` sends each release where its press went.

### 6.4 (b) Night mode [R, B]

`openp2000-keys --headlight-night` (fork `c29073b9`) is not running beside the UI, and the UI skipped signal
lines (`openp2000_simulator.rs:1609-1612`). The UI now does what the bridge did: a change of
`{"signal":"headlight","on":bool}` is one POST of `{"nightMode":bool}` to `127.0.0.1:4000`
(`--telemetry HOST:PORT`), sent again after core has come back, on by default with `--core`,
`--no-headlight-night` to turn it off. The request runs on its own thread (newest state only, five tries two
seconds apart), so a telemetry port that is not up never holds up keys or drawing. The UI's own theme is not
switched: `Theme.dark` exists upstream, but the P2000 home page is drawn from artwork baked for the dark theme
only.

### 6.5 (a) Settings and status from core [R, B]

The settings pages are upstream's model (`livi_ui_model::settings`); upstream's desktop UI gives it core's
state and sends changes back (`livi-ui/src/settings_ui.rs:141-155`, `:631-636`, `follow.rs:171-176`). The
simulator gave it a constant (`openp2000_simulator.rs:569`, `"devices":[]`), also with `--core`. Now, while
connected, it gets the same top-level keys as upstream (`settings::STATE_READ`) from the client connection the
UI already has; the open page is redrawn when one of them changes (telemetry excepted); changes go to core as
upstream sends them. Settings > Devices shows each paired phone with protocol, transport, battery and
presence; choosing one that has a session sends `selectDevice` and shows the projection. The home page's track
title, artist and play state follow `nowPlaying`; `state.json` has `active_phone`, `paired_devices`,
`device_connected`, `phone`. None of the model code used pulls in winit or Wayland (it was already linked).

Note: a switch or a choice on a settings page now changes core's real configuration (`setConfig`), as on the
desktop UI. Before, it changed nothing.

### 6.6 Checks made [B]

In `mrlivi-builder:0.1`, no network, on a scratch clone with a private registry copy and target directory (the
fork and the shared caches were not written). Host architecture is aarch64 Linux.

- `cargo test -p livi-ui --example openp2000_simulator --no-default-features`: 25 tests pass (stage 1's 8
  plus 17 new), 40 runs in a row. `cargo test -p openp2000-keys`: 20 pass (18 plus the 2 for the moved
  request). `cargo test -p livi-core-proto`: 41 pass. Each of the five commits builds and passes on its own.
- `cargo clippy` on the example: no warnings from `ui-0003` on (the two at `8b98110c` are gone). `rustfmt
  --check`: no finding on any changed or new line; the files had findings before and keep those.
- `ui-0002-smoke.py` against the built example: 66 checks pass. Among them: nothing asked of core and not one
  byte of the display written before core's state; the first frame written is the zero frame; no core means the
  home page at once; a silent core means the home page after the limit; every page opaque and off the colour
  key over a running session; the display after each of 53 steps equal to a whole-frame repaint; three round
  trips to CarPlay byte-identical; next, previous and voice from the home screen; one POST per headlight
  change, again after a reconnect, none with the flag, keys not delayed without a telemetry port; the device
  list, a phone appearing while the page is open, `selectDevice`.
- `cargo build --target armv7-unknown-linux-musleabihf --profile embedded` of the example and of
  `openp2000-keys`, with `build.sh ui`'s environment and a private target directory: builds. The binary was not
  run.

### 6.7 On the unit, per item [I: not run]

Start as in section 4, step 3 (the command is unchanged; all new behaviour is on by default). The key bridge
`openp2000-keys` stays stopped.

- (c) With CarPlay on screen, start the UI several times (`killall openp2000-ui`, start again): the picture must
  not show the home screen at any moment. Log: `connected to core`, and no `no state from core yet`. Then stop
  core, start the UI: the home screen must appear as fast as before (no 3 s wait).
- (d) With a CarPlay session running, leave it (hold Back) and walk Home, Media, Home, Settings, a sub-page,
  Home, the dashboard tile, Home: no line at the bottom edge of the top bar (row 49), nothing moving inside
  the media tile's border (rows 248 and 434, x 172 to 358) or in the roundel. If a line is still seen, note its
  row and when it appears. For the colour key alone: start once with `--keep-black` and look at the media
  tile's border on the home page while the phone plays a video or scrolls a map; if nothing shows there, the
  colour key does not match on this panel and `KEY_FLOOR` is not needed.
- (e) From the home screen with music playing: next and previous on the steering wheel change the track, the
  voice button starts Siri (core then brings CarPlay to the front for its duration). Select the CarPlay tile,
  return with the phone's car icon, push the knob once on a tile: it must act on the first push.
- (b) Switch the headlights on and off. The UI's log shows `headlights on: nightMode true` / `off ... false`
  once per change, and CarPlay's map follows. `killall livi-core`, bring core and the session back with the
  lights on: one more `nightMode true` line after `connected to core`.
- (a) Settings > Devices lists the paired iPhone with the orange (active) dot while CarPlay runs; after the
  phone leaves (Bluetooth off) the row dims without leaving the page. The home page's media tile shows the
  playing track. Choose the phone's row: CarPlay comes to the front.

### 6.8 Not verified

- Everything on the unit: all of 6.7. In particular that row 49 is the line the user saw (it fits "one line"
  and "while switching", but the position was not reported), and that the colour key matches at all (the
  driver comment says it was never tested on hardware). The floor of 4 is derived from the usual integer BT.601
  matrices, not from the controller.
- Timing on the Cortex-A5: how long core's welcome takes beside 60 fps decoding (the 3 s limit is a guess),
  the cost of the hidden first render of the home page when CarPlay is in front (kept because it warms the
  fonts and images), and the extra pass over a seam strip (three pixel rows per page change).
- The seam fix finds rows and columns left transparent. An opaque seam inside a page (a neighbour not redrawn
  over the page's backdrop) would not be found; none occurred in the 53 steps compared, which cover Home, Media,
  Settings with sub-pages, the dashboard page and the projection page, not text entry, sliders or dialogs.
- The fake core is not the real one: the shape of `devices`, `nowPlaying` and the telemetry answer are taken
  from `livi-core-proto` and `openp2000-keys`, the real values on the unit were not seen. Whether core's telemetry
  port is up as soon as its socket answers is not known; the retries cover up to about 10 s.
- Settings beyond lists, switches, choices, numbers and the device rows: buttons with actions (restart, power
  off, update), the "delete device" tool, dialogs and the custom pages are still not wired.
- Tearing during a switch (6.2, point 5).
- Input type: nothing here assumes the knob. Keys still arrive by name through the FIFO and are mapped by the
  existing tables; a touch build would feed the same routes from another source. No touch path was added or
  tested.
