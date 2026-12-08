# CarPlay and the iDrive controller: stock vs LIVI input set-up

2026-12-06. Static analysis only; nothing was run on the unit. Labels: **[V]** verified in code or binary (path:line
for the fork at `codex/mrlivi-p2000` 2d464d73, paths below `native/crates/`; rootfs path + offset for stock),
**[I]** inferred, **[U]** unknown, **[P]** public Apple material.

Problem (user, on the unit): in CarPlay some on-screen buttons cannot be reached with the iDrive controller.
Stock CarPlay works with the same controller.

## Result

**Root cause [V+I]:** on the unit, turning the controller never reaches CarPlay's **Wheel**. LIVI sends rotation as
a sideways **nudge**: an X deflection of ±127 on the knob HID. CarPlay's focus engine treats a nudge as
"move to the nearest element in that direction". Elements not lying left or right of the current one, or behind
another focus area, cannot be reached that way. Stock sends every controller step as a relative Wheel ±1, and
rotation moves focus through the elements one by one [P, see below].

- **Why rotation is a nudge.** The UI (`livi-ui/examples/openp2000/core_link.rs:152-153`) and `openp2000-keys`
  (`openp2000-keys/src/keys.rs:177-178`) send `RotateLeft`/`RotateRight` with the `knobLeft`/`knobRight` binding.
  When that binding is empty, they fall back to `left`/`right` (`ArrowLeft`/`ArrowRight`).
- **The wheel binding is empty by default.** Stock LIVI leaves `knobLeft`/`knobRight` empty
  (`livi-core-proto/src/config.rs:604-605`), and `p2000_defaults()` (`:578-592`) does not bind them either.
- **Nothing on the unit binds it.** The unit's `config.json` is written once by `rootfs/outer/carplay-config.sh`,
  with no `bindings`. Core then fills them from the defaults and saves (`livi-core/src/config_file.rs:72-84`).
  The only thing that ever bound the wheel was `openp2000-keys --bind-rotation` (`openp2000-carplay:31`). That bridge
  no longer runs, because the OpenP2000 UI now reads the keys (`openp2000-carplay:105-112`, `p2000-autostart` step 9).
- **This explains the history [I].** On 2026-11-22 "this map worked in CarPlay through the key bridge"
  (`initramfs/init:175-176`, `build/k612/logs/keys-first-run.txt:9`: "binding them (--bind-rotation)"). The
  regression came with the switch to the UI.
- **What core does with it.** Core turns `ArrowLeft` into `Key::Left` and sends knob `x=-127` then 0
  (`livi-core/src/projection/input.rs:132-135`, `livi-cp/src/stack/commands.rs:167-173`).
- **Still to confirm on the unit [U]:** that the unit's `config.json` really holds `"knobLeft": ""`. See the test
  plan.

The HID descriptor is **not** the problem: LIVI's knob descriptor is byte-identical to stock's.

## Stock implementation [V]

How the pieces connect:

1. The Qt plugin `usr/lib/libMsnCarPlay.so` (`CarPlayWindow::keyPressEvent` @0xc96c) calls the D-Bus service
   `com.arkmicro.carplay` (`requestWheelStatus`, `requestKeyValue`, `requestTouchStatus`).
2. `usr/bin/carplay` (unstripped) receives those calls.
3. `usr/lib/libcarplay.so` (Apple PlatformPOSIX `HIDKnob.c` / `HIDTouchScreen.c` code) builds the reports.
4. `usr/lib/libAirPlay.so` builds the dictionaries.

`usr/bin/airplay` is screen mirroring, not CarPlay.

Hashes, stock vs the r10 package:

- `carplay`, `libcarplay.so` and `libAirPlay.so` are the same in both.
- `libMsnCarPlay.so` differs. Stock is `7cf3c44b…da25`; r10 is `819b494d…4a91`, the opt-in CIC swipe hook at
  0xc96c, which branches to added code at 0x10850.

Configuration comes from `/etc/profile` environment variables, read in `Util::init_var` (`carplay`
0x18354-0x1874c):

- `CARPLAY_HAVE_KNOB=1`
- `CARPLAY_HIFI_TOUCH=1`
- `CARPLAY_LOFI_TOUCH=0`
- `FPS=30`
- `SCREEN_WIDTH_MM=154`, `SCREEN_HEIGHT_MM=87`
- `CARPLAY_DISABLE_TS` removes touch.

None of these depends on `IPhoneLinkType`, `CanType` or `CarType`. Stock analysis offsets are from a delegated
static pass over the extracted vendor rootfs (trees deleted afterwards).

## Side by side: what the phone is told

| Item | Stock (`libcarplay.so` / `libAirPlay.so`) | LIVI fork, P2000 knob profile |
|---|---|---|
| Display `features` | 0x0A (knob 0x02, hi-fi touch 0x08), `carplay_plugin_set_info` @0x6158-0x6180 | 0x02 (knob only) when `carPlayPrimaryInput=knob` (`livi-cp/src/info.rs:217-219`, `display()` `:221`); 0x0A with `touch` |
| `primaryInputDevice` | 1, hard-coded (`mov r3,#1` @0x61ac) | 3 with knob, 1 with touch (`livi-core/src/carplay.rs:406`, `info.rs:12-13`) |
| Other display keys | uuid, maxFPS, width/heightPixels, width/heightPhysical only (`AirPlayInfoArrayAddScreenDisplay`, libAirPlay 0x1ebe4) | plus `type`, `cornerMasks=false`, `adjacentViewAreas=[]`, appearance modes (`info.rs:221-268`) |
| `viewAreas`, `viewAreaSupportsFocusTransfer`, `initialViewArea` | absent; no such string in the rootfs | only when view-area insets are set (`info.rs:179-208,262-265`); then `focusTransfer=false`. `carplay-config.sh` defaults to 0,0,0,0 [I: none sent] |
| `extendedFeatures` | `["vocoderInfo"]`; `enhancedRequestCarUI` only with `CARPLAY_HAVE_ENHANCED_REQCARUI=1`, stock 0 (@0x66d8-0x6704) | `["vocoderInfo","enhancedRequestCarUI"]` (`info.rs:325-331`) |
| Touch HID | "Touch Screen", uuid "0", VID/PID 0x0525/0xA4A1, single contact, 5-byte report (@0xb1e5) | 2-contact multitouch, declared only in touch mode (`info.rs:334-340`, `hid.rs:16-34`) |
| Knob HID | "Knob & Buttons", uuid "1", 0x0526/0xA4A2, descriptor @0xb35c | "LIVI Knob", uuid 2a2a2a2b, VID/PID 2/1, `hid.rs:36-42`. **Same 70 bytes as stock.** |
| Media HID | uuid "3", 5 usages (@0xb4fb) | 6 usages, plus 0x029E (`hid.rs:44-48`) |
| Telephony HID | uuid "2" (@0xb439) | byte-identical (`hid.rs:50-55`) |
| `hidCountryCode` | 33 | 0 (`hid.rs:61`) |
| `displayUUID` of the HIDs | the main display GUUID | the main display UUID |

### Knob descriptor (both sides)

```
05 01 09 08 a1 01 05 09 09 01 15 00 25 01 75 01 95 01 81 02 05 0c 0a 23 02 0a 24 02
95 02 81 02 95 05 81 01 05 01 09 01 a1 00 09 30 09 31 15 81 25 7f 75 08 95 02 81 02
c0 09 38 15 81 25 7f 75 08 95 01 81 06 c0
```

Generic Desktop / Multi-axis Controller, Application collection, no report ID. The report is 4 bytes:

| Byte | Field | Range / flags |
|---|---|---|
| 0, bit 0 | Button 1 (select) | 0..1, Data Var Abs |
| 0, bit 1 | Consumer AC Home (0x223) | Abs |
| 0, bit 2 | Consumer AC Back (0x224) | Abs |
| 0, bits 3-7 | padding | Const |
| 1 | X | −127..127, **Abs** (the nudge) |
| 2 | Y | −127..127, **Abs** (the nudge) |
| 3 | Wheel 0x38 | −127..127, **Rel** (the rotation) |

The fill functions are `HIDKnobFillReport` @0x9450 (stock) and `hid::knob_report` (`hid.rs:178-181`).

### Touch descriptor

Stock touch @0xb1e5 is 62 bytes: Digitizer / Touch Screen, Finger collection with one Tip Switch bit, 7 bits of
padding, then X and Y as u16 Abs. The logical maxima are patched to width and height at bytes 0x27/0x34 at run
time (@0x9248).

## Key-to-HID mapping

The stock column is `CarPlayWindow::keyPressEvent` (libMsnCarPlay @0xc96c; auto-repeat dropped). The stock
launcher key map (`libMcuCenter.so` @0x26a54) gives rotation → Qt Left/Right and tilt up/down → Qt Up/Down
[I: not traced from the raw MCU codes; consistent with the swipe hook treating Up/Down/0xa7/0xa8 as the four
nudges].

| Control (MCU code) | Stock sends | LIVI on the unit today | LIVI with knob-0001 |
|---|---|---|---|
| Rotate left/right (03/04) | **Wheel −1/+1**, one report (@0xcb14 / @0xcab0) | **X −127/+127 then 0** (fallback to `left`/`right`) | **Wheel −1/+1** then 0 (`input.rs:152-156`) |
| Tilt up/down (01/02) | Wheel −1/+1 (same as rotation) [I] | Y −127/+127 then 0 | unchanged (Y nudge) |
| Tilt left/right (0c/0d) | Qt 0xa7/0xa8: not handled, dropped (@0xca94) | X −127/+127 then 0 | unchanged (X nudge) |
| Push (05) | Button 1 = 1 on press, 0 on the real release (@0xcbd0) | Button 1 on press, auto-release after 200 ms (`input.rs:148,170-176`) | unchanged |
| Back (06) | AC Back, press + release (`carplay` @0x1a204) | short: AC Back press+release, sent on key release; held 0.7 s: back to OpenP2000 (`core_link.rs:29`) | unchanged |
| Home | AC Home, press + release (launcher Home key; the BMW controller has no MCU code for it) | no MCU code; Home/Menu names leave to OpenP2000 | unchanged |
| Next/Prev (09/08) | Media index 4/5 (sent twice), then 0 | Media NEXT/PREV, then 0 | unchanged |
| Voice (17) | Siri ButtonDown, 100 ms, ButtonUp | `requestSiri` 2 then 3 (`commands.rs:235-245`) | unchanged |

**Stock never uses the X/Y axes** [V]: `requestKnobStatus` exists in `carplay` but the plugin never calls it. All
navigation is linear wheel steps. Stock tilt left/right does nothing [I].

## Apple's model and what each fact rests on

- **[P]** Apple's CarPlay Human Interface Guidelines describe a focus model: rotating a knob moves focus from
  element to element, and pressing activates. UIKit has linear focus headings (`UIFocusHeading.next` /
  `.previous`) in addition to the directional ones. This was not fetched in full this session (the HIG page did
  not render). Treat it as orientation, not a quote.
- **[P]** WWDC23 session 10150 covers focus transfer: handing focus between CarPlay and the car's own UI on a
  shared screen, with heading and position. That is `viewAreaSupportsFocusTransfer`. It concerns leaving CarPlay
  for OEM UI, not reaching CarPlay's own buttons. Stock does not declare it at all.
- **[P]** An Apple engineer on the developer forums says CarPlay apps cannot control the flow of focus. Knob focus
  is the system's job, driven by the HID events the car sends.
- **[I]** Rotation (Wheel, Rel) is the linear "next/previous" input that reaches every focusable element. X/Y
  (Abs) is the directional nudge. Mapping rotation to X makes every turn a sideways nudge, so elements without a
  left/right neighbour cannot be reached. This fits the user's report and the fact that stock (wheel only) works.
- **[U]** Whether `primaryInputDevice` 3 with no touch HID (ours) versus 1 with touch+knob (stock) changes which
  elements are focusable. Apple's enumeration is not public; the fork names 1 = touch and 3 = knobs from LIVI's
  constants. The patch does not touch this. It stays the `carPlayPrimaryInput` flag, and `touch` reproduces the
  stock declaration, with the knob HID still declared.
- **[I] Minor differences, not reachability causes:**
  - country code 0 vs 33
  - VID/PID
  - `enhancedRequestCarUI`
  - the 200 ms auto-release of select. A long press on select is not possible in our path; stock holds until the
    real release.

## The fix: `patches-proposed/knob-0001-carplay-knob-rotation-on-the-wheel.patch`

Two files, 155 added lines, no protocol, HID or `/info` change.

- **`livi-core-proto/src/config.rs`:**
  - adds `KNOB_WHEEL_CODES = ["BracketLeft","BracketRight"]`. These are the codes `openp2000-keys --bind-rotation`
    already uses, and no default binding uses them.
  - adds `Config::bind_knob_wheel()`. It binds the wheel only if `carPlayPrimaryInput == knob`, both wheel
    bindings are empty, and the codes are free.
  - `p2000_defaults()` calls it.
- **`livi-core/src/config_file.rs`:** with the `p2000` profile, `load()` applies it to a file without a wheel
  binding (the unit's case) and saves the file. It logs
  `[core] knob input: rotation bound to the CarPlay wheel (knobLeft/knobRight)`.
- **The input type stays a flag:**
  - touch configurations are untouched;
  - builds without the profile are untouched;
  - a binding that is already set is kept.
  - To keep the old sideways nudge, set `knobLeft`/`knobRight` to `ArrowLeft`/`ArrowRight`.
- **No UI or bridge change is needed:** both read `config.bindings` from core and already prefer `knobLeft`/`knobRight`.

Tests:

- `git apply --check` passes on 2d464d73 (a temporary worktree, removed afterwards).
- Run in `mrlivi-builder:0.1` (host arch, offline):

| Check | Result |
|---|---|
| `livi-core-proto` | 42 passed, including the new `the_knob_profile_puts_rotation_on_the_carplay_wheel` |
| `livi-core` `config_file` | 13 passed with and without `p2000`, including the new `a_knob_file_with_an_unbound_wheel_gets_the_wheel_and_keeps_it` |
| `openp2000-keys` | 20 passed |
| clippy `--all-targets` on both crates | clean |
| rustfmt `--check` | clean |

Full `livi-core` has one failure, which **also fails on unchanged 2d464d73**:
`carplay::tests::the_p2000_profile_advertises_one_knob_driven_h264_display` expects fps 30, but `p2000_defaults`
keeps 60.

### Mapping choices (judgement calls)

| Control | Options | Recommendation |
|---|---|---|
| Rotation | (a) Wheel ±1 (stock, Apple's linear focus); (b) X nudge (today) | **(a)**, done by the patch |
| Tilt up/down | (a) Y nudge (today; Apple's directional move, e.g. into the dock or status bar); (b) Wheel ±1 like stock; (c) nothing | **(a)**. Option (b) needs code in `cp_key` (a binding cannot do it, because `bound()` matches `up` first), so try it only if (a) proves confusing |
| Tilt left/right | (a) X nudge (today); (b) dropped like stock | **(a)**. It adds reach that stock lacks |
| Back | short = AC Back, long 0.7 s = OpenP2000 (today) | keep |
| Home | none on this controller; long Back / Menu leaves to OpenP2000 | keep. If a Menu code is captured, map it to `Menu` (OpenP2000) and leave CarPlay's own home to the dock |
| Push | press + 200 ms auto-release (today) vs real release (stock) | keep for now. Forward the real release later if long-press actions are wanted |

## On-unit test plan (for the operator; not done here)

1. **Confirm the diagnosis.** In the stick root's `/root/.config/LIVI/config.json`, look at the two values
   **without printing the file** (it holds the Wi-Fi passphrase):
   `grep -o '"knob\(Left\|Right\)": "[^"]*"' /root/.config/LIVI/config.json`.
   Expected today: both `""`.
2. **Config-only check, no rebuild.**
   - Edit in place: `sed -i 's/"knobLeft": ""/"knobLeft": "BracketLeft"/; s/"knobRight": ""/"knobRight": "BracketRight"/'`
     on that file.
   - Then run `openp2000-carplay restart`. The UI takes the bindings from core's state.
   - This alone should fix it. If it does, the diagnosis is proven before any new binary.
3. **Patched core.** Restore the old file (or keep one with empty values), install a `livi-core` built with
   knob-0001 (`platform/p2000/build.sh app`), and start it once.
   - `/tmp/livi-core.log` shows the `knob input: rotation bound…` line once.
   - Step 1's grep then shows `BracketLeft`/`BracketRight`.
   - A second start does not log it again.
4. **Behaviour in CarPlay.** Before step 2, note which buttons could not be reached. Then check:
   - each detent moves the focus highlight exactly one element;
   - turning right then left returns to the same element;
   - turning reaches every element on the home grid, the dock (including CarPlay's home button), the Now Playing
     controls, Maps buttons and list rows, including the ones that were unreachable;
   - tilt still jumps spatially;
   - push selects, short Back goes back, and long Back returns to OpenP2000.
5. **Regression.** With `CP_INPUT=touch` (a fresh `config.json`), the phone gets touch + knob as before, and the
   wheel binding comes only from the profile defaults.
6. **If some element is still unreachable by turning,** A/B `carPlayPrimaryInput` `touch` (the stock-identical
   declaration) against `knob`. That isolates the remaining [U].
