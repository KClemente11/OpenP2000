# LIVI CarPlay capability declaration: codec and display count

Read-only investigation. Sources: `<upstream LIVI checkout>` (call it MAIN) and the fork
`.local/mrlivi` (call it FORK). All paths are relative to
`native/crates/` in the respective tree unless stated. "Verified" = read in code; "Inferred" = my reasoning.

## Verdict on the owner's understanding

Partly wrong, in a useful direction.

- LIVI does not run a fixed "multi-screen + H.265" variant. Both are conditional.
  - HEVC is offered only when a runtime decoder probe says so. It starts off and stays off if the probe fails.
  - A second (cluster) display is offered by default, because two default config values enable it. It is a config change, not code.
- Two traps for this unit (details below):
  1. The HEVC rule can turn HEVC on when there is no hardware H.264 GStreamer decoder but a software HEVC decoder exists. The Hantro/ARK path is not a GStreamer element, so this could happen on the P2000 (inferred).
  2. Even with the cluster display off, `/info` still carries an `displayPanels` entry for a virtual instrument cluster and a `vehicleStateProtocolInfo` block (verified, section 1.4).

## 1. Where the capabilities are declared

### 1.1 Session flow (verified)

Wired and wireless CarPlay go through the same AirPlay-style control connection. It is handled by `livi-cp/src/stack.rs` `run()`, with these handlers:

- `GET /info` in `livi-cp/src/stack/control.rs:171-217`. It calls `info::build()` at `:187`.
- `SETUP` in `livi-cp/src/stack/setup.rs`. The session SETUP is `:49-153`, per-stream SETUP is `:16-47`, and screen SETUP is `setup_screen` at `:164-211`.

### 1.2 `/info` response: `livi-cp/src/info.rs`

Fields declared, with the constants and code that set them:

| Field | Value | Line |
| --- | --- | --- |
| `features` | `CARPLAY_FEATURES = 0x61_5653_aee2` (opaque bitmask, no named bits in code); audio bits `0x100_0454_0a00` masked out when `disable_audio_output` | `:16-17`, `:280-291` |
| `extendedFeatures` | `["vocoderInfo","enhancedRequestCarUI"]` | `:316-322` |
| `displays[]` | main entry with `type` 110 (`STREAM_TYPE_MAIN_SCREEN`); a second entry with `type` 111 (`STREAM_TYPE_ALT_SCREEN`) only `if let Some(cluster) = &cfg.cluster` | `:276-279`, `:8-9` |
| `hevcInfo` | empty dict, pushed only `if cfg.hevc` | `:358-360` |
| `hidDevices` | touchscreen, knob, media, telephony; a "cluster knob" only when a theme and a cluster both exist | `:324-337` |
| `audioLatencies`, `audioFormats` | only when `!disable_audio_output` | `:309-315`, `:116-176` |
| `oemIcons`, `rightHandDrive`, `keepAliveLowPower`, `modes` | misc | `:286-357` |

Per-display entry, `display()` `:216-261`:

- `maxFPS` = `d.fps` or 60 (`:227`)
- `widthPixels`, `heightPixels`
- `widthPhysical`, `heightPhysical` (`:217-223`)
- `features` = `DISPLAY_FEATURE_HIGH_FIDELITY_TOUCH (0x08) | DISPLAY_FEATURE_KNOBS (0x02)`, hard-coded (`:232-235`)
- `primaryInputDevice` = `d.primary_input_device`, else `PRIMARY_INPUT_KNOBS = 3` (`:236-239`, `:12`)
- `cornerMasks=false`, `adjacentViewAreas=[]` (`:240-241`)
- `uiAppearanceMode` and `mapAppearanceMode` = dark (1), setting = automatic (0) (`:242-251`)
- `viewAreas[]` and `initialViewArea`, only if view-area insets are set (`:253-256`, `area()` `:178-208`). It contains `safeArea`, `viewAreaStatusBarEdge`, `viewAreaTransitionControl=false` and `viewAreaSupportsFocusTransfer=false`.

There is no bitrate, H.264 profile/level, or `videoFormat` field anywhere in `/info` or in the SETUP response (verified by reading `info.rs` and `setup.rs`). The phone chooses bitrate and level itself.

### 1.3 Codec selection (the only place it is decided)

Two uses of one boolean `InfoConfig.hevc` (`info.rs:65`):

- `/info` adds `hevcInfo` (`info.rs:358`).
- Session SETUP response advertises `"hevc"` in `enabledFeatures` (`setup.rs:125-127`).
- Per-screen SETUP then labels the stream: `codec = if info.hevc {H265} else {H264}` (`setup.rs:171-175`). This is only a label for the local decoder. Nothing in the stream SETUP reply carries a codec field (`setup.rs:21-29`).
- Without `hevc`, nothing says HEVC, so the phone sends H.264. That is the only H.264 selector, and it is purely negative (inferred from the phone side, verified on the accessory side).

The hevc flag comes from `livi-core/src/carplay.rs`:

- `stack_config(..., hevc: bool, ...)` at `:330-337`; `hevc` is placed in `InfoConfig` at `:394`.
- `ConfigSource::new` builds the first config with `hevc = false` (`:608-615`).
- `refresh()` uses `codecs.hevc` from a `Mutex<Codecs>` (`:678-686`), which is `Codecs::default()` (all false) until `set_codecs` runs (`:624`, `:701-707`).
- `set_codecs` is called from `livi-core/src/services.rs:325-333`. It runs `gst-host --probe` (`livi-media/src/gst_host.rs:679-695`, 10 s timeout) and feeds the JSON through `android_auto::codecs()` (`livi-core/src/android_auto.rs:27-34`).
- The decision rule is `offers_hevc()` (`carplay.rs:511-514`):

```rust
flag("h265","hw") || (flag("h265","sw") && !flag("h264","hw"))
```

- The probe itself: `livi-gst-host/src/gst.rs:260-272` calls `livi_video_player::probe(codec)` (`livi-video-player/src/lib.rs:555-572`). It looks for the best usable GStreamer decoder element (`candidates()` / `usable()`), and counts it as hardware unless the name starts with `avdec_` or is `vp9dec|vp8dec|dav1ddec|openh264dec` (`livi-video/src/codec.rs:42-50`). "sw" means the libav software decoder element exists.
- There is no config.json key, env var or cargo feature to force HEVC on or off. It is a pure function of the probe (verified by grep for `hevc` in `livi-core-proto/src/config.rs`, `livi-ui-model` and the other crates: no hits besides the above).

### 1.4 Number of displays: what really switches the cluster stream on

- `info.cluster` is built in `livi-core/src/carplay.rs:351-374`, only `cluster_displayed(cfg).then(...)`.
- `cluster_displayed` (`:242-245`) is `cfg.car_play_nav_tile || dashboard.main || dashboard.cluster || dashboard.aux`.
- Defaults (`livi-core-proto/src/config.rs`):
  - `car_play_nav_tile: true` at `:445` (FORK has the same via `nav_tile_default()` returning true, `:38`, `:393-395`)
  - `dashboard: main_only` = `{main:true, cluster:false, aux:false}` at `:541`
  - So with the stock config the cluster IS declared: `displays` has a second entry with type 111, and the session features include `"altScreen"` (`setup.rs:130-132`).
- Cluster geometry defaults: `cluster_width 1280`, `cluster_height 720`, `cluster_fps 60`, safe-area top/bottom/left/right 60/10/300/300 (`config.rs:470-481`).
- The cluster stream gets its own SETUP (`setup.rs:21-22`) and `open_screen(cluster=true)` (`:176`). A second video decoder session is created for it.
- Always-on regardless of the cluster setting:
  - `/info` calls `info::add_display_panels()` whenever the connection has vehicle state (`control.rs:199-204`), and `run()` always creates one (`stack.rs:527-535`).
  - In `add_display_panels` (`info.rs:364-445`), when there is no themed cluster it appends a virtual "instrument cluster" panel (`CLUSTER_UID-panel`, `showsInstruments`, no video streams) sized from the main display (`:429-441`). It also appends `vehicleStateProtocolInfo` (`vehicle_state.rs:703-719`).
  - This virtual panel has no video stream (`initialVideoStreams` empty), so no second decoder is opened for it. But the phone is still told a cluster exists. Whether the phone then asks for a cluster stream is unknown from code. The SETUP handler only opens a screen if the phone requests type 111, and `altScreen` is not advertised without `cfg.cluster` (`setup.rs:130`).
- Theme (nextgen multi-display) path: `theme_displays()` (`carplay.rs:445-460`) returns `None` while `car_play_theme` is empty. Default is empty (`config.rs:449`), so named displays, `ui_sync` (`setup.rs:85-86`) and the cluster knob HID (`info.rs:334-336`) are all off by default.
- Verified: only `type 110/111` screens exist in code. There is no third display type and no `ultra`, `nextGen`, `cornerMask` toggle (cornerMasks is hard-coded false).

### 1.5 iAP2 identification (Bluetooth side)

`livi-runtime/src/ident.rs:69-213` builds `IdentificationInformation`:

- Wired: `usb_host_transport_component` with `supports_car_play: true` and `car_play_interface_number` from `LIVI_CP_USB_IFACE` env var or 3 (`:107-123`); `power_providing_capability: Advanced`, plus message `0xAE03`.
- Wireless: `bluetooth_transport_component` and `wireless_car_play_transport_component` with `supports_car_play: true` (`:124-133`, `:186-196`).
- Same function for both, branching only on `Transport` (`:75`). It declares no video codec, no display and no cluster count.
- Droppable components: location, vehicle information, vehicle status and route guidance (`DROPPABLE`, `:62-67`) can be excluded through the `exclude` list. `route_guidance_display_component` is the only identification item related to cluster/guidance content (name `id.name`, text length limits 128).
- Wired vs wireless AirPlay capability: both use the same `/info` and `info::build()`. There is no transport check in `info.rs` or `setup.rs` (verified by grep).

## 2. Runtime-controllable versus hard-coded

Config file: `~/.config/LIVI/config.json` under the user-data dir (`livi-core/src/paths.rs:24`). Keys are camelCase (`config.rs:12-13`). The same file is edited from the settings UI.

| Item | Control | Default |
| --- | --- | --- |
| HEVC advertised | derived from GStreamer probe, no key | off until probe finishes, then per rule above |
| Cluster display | `carPlayNavTile`, `dashboard.{main,cluster,aux}` | `true`, `{main:true,cluster:false,aux:false}` |
| Theme / named displays | `carPlayTheme` | `""` (off) |
| Main width/height | `projectionWidth`, `projectionHeight` (rounded down to even, `carplay.rs:238-240`, `:339-342`) | 1280, 720 (`config.rs:457-458`; code fallback 1920x1080 if 0) |
| Main maxFPS | `projectionFps` (UI range 20-60, `livi-ui-model/src/settings/schemas/video.rs:11-12`) | 60 |
| Physical size | `projectionDpi`, else panel mm, else screen mm, else 200 dpi | 0 -> fallback (see 5) |
| View/safe area | `projectionViewArea*`, `projectionSafeArea*`, `projectionSafeAreaDrawOutside` | all 0, outside=true |
| Audio rate | `samplingFrequency` (1 = 48000, else 44100) | 1 |
| Audio off | `disableAudioOutput` | false |
| HLS video | `carPlayHlsVideo` | `true` (`config.rs:441`) |
| Dock | `carPlayDockPosition` | Bottom |
| Hard-coded | `features` bitmask, `extendedFeatures`, per-display `features` (touch+knobs), `cornerMasks`, `uiAppearanceMode` dark, `primaryInputDevice` for main = 1, HID devices | see section 5 |

Changing `carPlayNavTile`, `carPlayTheme`, `projection*` and `carPlayHlsVideo` requires a restart (`livi-ui-model/src/settings/restart.rs:9-30`). `ConfigSource::follow` also re-runs `refresh()` when config changes (`carplay.rs:709-747`), and `/info` re-calls `refresh` per request (`control.rs:183-185`).

## 3. What happens when no HEVC decoder is available

Verified:

- Default state is H.264 only. `hevc` starts false (`carplay.rs:608-615`, `:624`).
- If `gst-host --probe` fails, times out or returns nothing, `set_codecs` is never called and HEVC stays off (`services.rs:327-329`).
- If the probe says no HW HEVC and no SW HEVC, `offers_hevc` is false (`carplay.rs:511-514`, test `:1039-1044`).

The fallback is sound in that case. The failure case is the opposite one:

- `offers_hevc` returns true when `h265.sw` is true, `h265.hw` is false and `h264.hw` is false (test line `carplay.rs:1043`: `probe(false,false,true)`). That is deliberate for machines without any hardware decoder, where HEVC compresses better for the same CPU.
- On the P2000 this is not a safe rule (inferred). `openp2000-ark-video` is a standalone H.264 ingress, "independent of GStreamer" (FORK `crates/openp2000-ark-video/src/lib.rs:5`). So a GStreamer probe on the unit would report `h264.hw=false`. If any `avdec_h265` plugin is installed, HEVC would be offered.
- A software HEVC decode on a single Cortex-A5 would be unusable.
- FORK has not changed this: the fork's `carplay.rs` differs from MAIN only in the audio-device lines (diff: lines 605/636/726/750), and `android_auto.rs`/`gst.rs` differ in audio/voice only. `gst-host` is not used by the fork's UI executable yet (`docs/OPENP2000.md`: "full native phone/core lifecycle is not yet connected").
- Therefore the safest design is to not depend on the probe on this unit (section 4).

## 4. Smallest change for one main display, H.264 only, 1280x480

### 4.1 Pure configuration (no code)

Gets you single display, 1280x480, and 30 fps. It does not by itself pin H.264 (see 4.2).

```json
{
  "projectionWidth": 1280,
  "projectionHeight": 480,
  "projectionFps": 30,
  "projectionDpi": 154,
  "carPlayNavTile": false,
  "dashboard": { "main": false, "cluster": false, "aux": false },
  "carPlayTheme": "",
  "carPlayHlsVideo": false
}
```

Rationale per key (all verified as consumed in `carplay.rs`):

- `carPlayNavTile=false` and `dashboard.*=false` make `cluster_displayed()` false, so no second display entry, no `altScreen` feature, no cluster stream (`carplay.rs:242-245`, `:351`; `info.rs:277`; `setup.rs:130`).
- `projectionHeight=480` gives 1280x480, both even.
- `projectionFps`: the field is `maxFPS` (`info.rs:227`). UI allows 20 to 60. I would use 30 for a single slow A5 and a G1 decoder (my recommendation, not from the code). The AA stack maps it to 60 or 30 only (`livi-aa-stack/src/config.rs:210`).
- `carPlayHlsVideo=false` stops the phone being offered the HLS "video playback" feature (`setup.rs:76`, `:133-135`, `control.rs:188-193`), which would otherwise bring in the software URL player and its own decoders.
- `projectionDpi`: see section 5 (physical size).
- No bitrate, level or profile field exists to set.

### 4.2 Code change needed to guarantee H.264 and no virtual cluster

Smallest clean change, about 3 lines in one place:

- Pin the codec. File `livi-core/src/carplay.rs`, function `offers_hevc` (`:511-514`): return the result of the probe only when there is a hardware HEVC decoder, i.e. drop the software-fallback branch:

```rust
flag("h265","hw")        // instead of  flag("h265","hw") || (flag("h265","sw") && !flag("h264","hw"))
```

  This also drives Android Auto (`android_auto.rs:30`), and the AA tier rule that treats `!hevc` as H.264-only (`livi-aa-stack/src/config.rs:170`). The matching unit test at `carplay.rs:1039-1044` must change too (the third assertion).
- Alternative that is cleaner for a port: in the fork, make `ConfigSource::refresh` (`carplay.rs:678-686`) pass `false` instead of `codecs.hevc`, or never call `set_codecs`. `stack_config` already takes `hevc` as a parameter, so a platform build can hard-wire it. Because `hevc` starts false, simply not running the GStreamer probe on the P2000 also yields H.264 only (`services.rs:325-333` is the only caller).
- Remove the virtual cluster panel (optional): in `livi-cp/src/stack/control.rs:199-204`, skip `info::add_display_panels(...)` and the `vehicle_state.info_entry()` when `cfg.cluster.is_none()` and `cfg.theme_displays.is_none()`, or equivalently return early in `add_display_panels` when no display of type 111 exists (`info.rs:429-441`). Not verified whether the phone requests a cluster stream because of that panel; with `altScreen` absent it should not (inferred). Disabling it also drops the vehicle-state data stream (climate, cluster content), which this unit likely does not use. I would test with it left in place first.

Existing tests assert `hevc: true` in the default test config (`info.rs:457`, `carplay.rs:805`), and `manager.rs:1379` uses `ScreenCodec::H265` in a test; update when changing.

## 5. Other things the phone is told that matter on this unit

All verified unless marked.

- Input. The accessory declares a touchscreen HID anyway, sized to the main display (`info.rs:325-329`, `hid.rs:69-76`, multitouch descriptor with 2 contacts). Each display advertises features `0x08|0x02` = high-fidelity touch plus knobs (`info.rs:232-235`). `primaryInputDevice` for the main display is hard-coded to 1 in `stack_config` (`carplay.rs:401`); the info.rs default would be 3 ("knobs", `info.rs:12`). I cannot tell from this code what value 1 means to the phone (inferred: touch). For a unit with no touchscreen, `primaryInputDevice: Some(1)` and the touch HID are wrong. Change point: `carplay.rs:401` (to `None` to get the knob default 3, or a literal) and drop `hid::touch_device` from `hidDevices` (`info.rs:325-329`). The knob HID is already present: buttons select/home/back plus X/Y and wheel axes, signed 8-bit (`hid.rs:42-48`, `:164-180`). Tilt maps to X/Y, rotation to the wheel, push to select. That fits an iDrive controller.
- Night mode. Displays are declared `uiAppearanceMode` dark with setting automatic (`info.rs:242-251`). The stack sends `setNightMode`/appearance updates on `StackCmd::NightMode` (`stack/events.rs:110-135`, `commands.rs:261-266`), driven from `config.appearanceMode` (`AppearanceMode::night_mode`, `config.rs:229`). Night mode must be fed from the unit's day/night signal.
- Physical size. `widthPhysical` and `heightPhysical` come from `projectionDpi` first (`dpi_mm`, `carplay.rs:280-285`, `:343`), then a panel config, then the screen's mm size scaled to the aspect (`fullscreen_mm`, `:270-278`), else 200 dpi (`info.rs:210`, `:217-223`). At 200 dpi, 1280 px gives 163 mm and 480 px gives 61 mm. The BMW CIC panel is likely nearer 8.8 in; at `projectionDpi=154` this yields about 211 x 79 mm (my arithmetic and assumption about the panel; confirm the real size). Pixel size, not millimetres, is what limits UI layout on the phone, but millimetres set the touch/knob scale.
- Audio. Formats at `info.rs:141-176`: PCM variants 8-48 kHz, Opus mono, AAC-LC (44.1 or 48 kHz by `samplingFrequency`). `inputLatencyMicros` and `outputLatencyMicros` are declared 0 for every stream (`info.rs:116-139`). The phone then states `audioLatencyMs`; the stack uses it, defaulting to 1000 ms if absent (`setup.rs:223`, `:262`). Opus and AAC decode costs on the A5 are not addressed here (the owner's priorities exclude call audio). Setting `disableAudioOutput: true` removes `audioFormats`/`audioLatencies` and the audio feature bits entirely (`info.rs:280-315`).
- Wired versus wireless. Same `/info`, same SETUP. Only the iAP2 identification differs (section 1.5). On a wireless session, the wireless component needs the SSID (`id.ssid`); not relevant for a wired-only build.
- Hard-coded `sourceVersion` default `"950.7.1"` (`config.rs:437`, key `carPlaySourceVersion`) is the AirPlay version string sent in `/info`. It is a config key, so it can be tuned if a phone refuses features.

## 6. Android Auto, for comparison (verified)

- Codec. `livi-aa-stack/src/discovery.rs:55-61` `VideoCodec::for_display`: H.265 if `cfg.hevc_supported`, else H.264. Only one codec is advertised (`:249-258`). `hevc_supported` = `codecs.hevc` (`config.rs:247`), the same probe-derived `offers_hevc` (`android_auto.rs:27-34`). VP9 and AV1 are advertised only with a hardware decoder (`config.rs:248-249`).
- Resolution. When none of HEVC/VP9/AV1 is on, `h264_only` is true (`config.rs:170`) and the tier width is capped at 1920 (`:82`, `:99-119`). Tiers are 800x480, 1280x720, 1920x1080, 2560x1440, 3840x2160 (`:75-81`). 1280x480 would pick a tier by `fitting_tier` with a 1.2x upscale tolerance. Frame rate is 60 only when `projectionFps == 60`, else 30 (`:210`).
- Displays. `cluster_displayed` is `dashboard.main || .cluster || .aux` (`config.rs:159-162`); it does not include `carPlayNavTile`. Default `dashboard.main = true` means AA also enables the cluster by default; `dashboard` all false disables it. `cluster_enabled` at `:251`.
- Same trap: with no hardware H.264 GStreamer decoder but a software HEVC one, AA would advertise H.265.

## Summary of keys and code points

- Config only: `carPlayNavTile=false`, `dashboard={main:false,cluster:false,aux:false}`, `projectionWidth=1280`, `projectionHeight=480`, `projectionFps=30`, `projectionDpi=154` (assumed), `carPlayHlsVideo=false`.
- Code, to guarantee H.264: `livi-core/src/carplay.rs` `offers_hevc` (`:511-514`) keep only the hardware branch, or leave `set_codecs` uncalled / pass `hevc=false` in `refresh` (`:678-686`). Update tests at `carplay.rs:1039-1044` and `:805`, and `info.rs:457`.
- Code, for the knob-only unit: `carplay.rs:401` `primary_input_device`, and `info.rs:325-329` touch HID.
- Code, optional: skip the virtual cluster panel and vehicle-state entry (`control.rs:199-204`).
