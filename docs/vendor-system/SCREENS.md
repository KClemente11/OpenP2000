# Launcher and UI screen atlas

This describes the unit's original firmware, as examined on one unit. It is kept
as research for reference. It does not describe OpenP2000, which contains no
vendor software.

This reference maps the original Box-P260 launcher, settings and application
routes at 800×480. It records native controls, configuration dependencies and
conditional behaviour.

## Reference map

| Reference | Coverage |
|---|---|
| [Launcher internals](LAUNCHER_CONTRACT.md) | Launcher classes, every recovered local implementation, icon construction and ordering, configuration branches, application/event IDs, plugin lifecycle, shared dialogs and status bar. |
| This atlas | Native screen map, observed values, entry routes and conditional behavior. |
| [Settings reference](SETTINGS.md) | Every identified built-in Settings, factory, admin, learning, calibration and maintenance panel; controls, defaults where recovered, persistence and visibility gates. |
| [Application reference](APPLICATIONS.md) | Media, Bluetooth, projection, camera, radio, vehicle information, help and screen-saver windows, including conditional screens. |
| [Vehicle and MCU reference](VEHICLE.md) | Current Car Setting rows, MCU-backed choices and persistence, plus product-specific vehicle and MCU windows. |
| [Core and recorder reference](CORE_RECORDER.md) | Core dialogs and calibration, packaged recorder menus, recording controls, playback and file operations. |

Generated `Ui_` setup classes, compiler helpers and constructor/destructor aliases are implementation details rather than additional user-visible screens.

## How to interpret coverage

- **Observed screen:** the original firmware rendered this view when run in a simulator. This establishes local appearance/navigation, not physical effects.
- **Observed restriction or launch attempt:** input reached the application, but a disconnected backend or missing device prevented the requested screen. A highlighted launcher tile is not evidence that its destination opened.
- **Static screen:** a screen, control or state is supported by symbols, Qt metadata, resources or decompiled code. The detailed reference identifies how strong that evidence is.
- **Conditional screen:** compiled into this image but hidden by this product profile, connection state, installed adapter or an access gate.
- **Hardware-dependent:** capture, playback, calls, phone projection, camera, MCU/CAN and vehicle effects need separate tests with those devices.

Observed and conditional pages are distinguished below. Unvisited hardware-only screens remain static descriptions. Phone-rendered CarPlay/Android Auto apps, external tuner firmware and every possible hardware-generated error are outside the local launcher screen catalogue.

## Native navigation map

```text
Main
├─ Page 1
│  ├─ Music → media host / playlist / EQ routes
│  ├─ CarPlay → connection instructions → connected phone surface
│  ├─ CarLife → connection instructions → connected phone surface
│  └─ Mirroring → iPhone/Android selector → connection or failure state
├─ Page 2
│  ├─ Bluetooth → Settings while disconnected
│  │  └─ Connected only: contacts, history, dial, music, call overlays
│  ├─ Video → video host / playlist / full-screen / driving restriction
│  ├─ AV in → external source / signal detection
│  └─ Settings
│     ├─ General
│     ├─ Car Setting → six MCU-backed option rows
│     ├─ Display
│     ├─ Language
│     └─ System
│        ├─ Factory reset → confirmation → persistent reset/reboot
│        └─ Factory Mode
│           ├─ Echo Cancellation → calibration instructions and Start
│           ├─ Advanced setting → password keypad → admin functions
│           ├─ Phone Link setting → editable selectors/flags and Apply
│           ├─ Reboot
│           ├─ Protocol Capture → capture/record controls
│           ├─ Reversing Camera mode → mode choice dialog
│           └─ MCU Setup → raw MCU configuration panel
└─ Shared or event-driven UI
   ├─ Status bar, volume, choices, tips and loading overlays
   ├─ Updates, version/configuration/calibration dialogs
   ├─ Incoming calls, reverse/radar/air-conditioning overlays
   └─ Optional product-specific media, recorder and vehicle screens
```

Home and Back belong to the shared application/window framework. Their destinations depend on the active window. They do not implement a universal nested history: Back from a Phone Link settings subview returned to the factory menu, whereas Back from the separate Echo Cancellation and Protocol Capture windows returned to Main in simulator navigation.

## Main launcher

### Page 1

The original home shows four tiles at once. The selected/focused tile uses the orange/red highlighted icon. The title is **Main**. The top bar has Home, USB/phone/Bluetooth status indicators and Back. Swiping left reveals the next four tiles; a swipe moves the existing list rather than opening another application.

| Tile | Application ID | Purpose and current observation |
|---|---|---|
| Music | `2` | Local music player. The plugin loads in simulation; successful playback remains hardware/media-dependent. |
| CarPlay | `4` | Opens the local iPhone projection host. Its disconnected connection screen was observed. |
| CarLife | `5` | Opens the local CarLife host. Its disconnected Android-phone instructions were observed. This tile should not be renamed Android Auto without checking the selected backend. |
| Mirroring | `11` | Opens phone-type selection and screen-mirroring status. The current iPhone path displayed an initialization failure in the simulator. |

### Page 2

| Tile | Application ID | Purpose and current observation |
|---|---|---|
| Bluetooth | `3` | Telephone/media application. Only its Settings panel is accessible while the adapter is disconnected. |
| Video | `7` | Local video player. Playback/display initialization depends on audio and video devices unavailable in the disconnected simulator. |
| AV in | `9` | External audio/video input host. Its routing and video signal require physical capture hardware; see the application reference. |
| Settings | `8` | Opens the settings container described below. |

The launcher can append/remove tiles and change ordering through framework events. The eight tiles shown here are a profile/runtime result, not an exhaustive list of all applications shipped in the image. The internals reference records the other icon-map IDs and variant branches.

## Phone connection screens

### CarPlay

The observed view says **Please connect iphone Bluetooth!** with a disconnected-phone icon. It is the host's connection screen, not a connected CarPlay session. Home/Back return to the existing shell. USB/wireless mode, reconnect and connection-state callbacks are documented in the application reference; working Bluetooth pairing and video projection remain hardware-dependent.

### CarLife

The observed view says **Please insert the Android Phone !**. It contains no local list of phone applications. The connected phone surface and input forwarding appear after a supported link succeeds. Back returns to Main in the tested disconnected navigation.

### Mirroring

The local view provides **iPhone** and **Android** selectors. iPhone was selected; the central message was **Failed to initiate screen mirroring!**. The footer gives wireless connection instructions, naming an advertised SSID and passphrase. These are displayed firmware values, not evidence of an active network. The connection-error graphic and phone selector are local Qt UI; the eventual mirrored phone display is external.

## Bluetooth while disconnected

The observed Settings panel shows **Bluetooth is not connected**, device name **Car_Audio**, **Auto Connect** checked and **Auto Answer** unchecked. The right-hand paired-device area is empty. Its top controls are connection/list handling and clear-pairing-list; the latter also clears the CarPlay pairing list in the recovered code.

The bottom five navigation icons are Contacts, History, Dial, Music and Settings. Attempts to open Dial or Contacts while disconnected left this panel visible. Decompiled `BtMainWindow::setCurrentView()` confirms this is intentional: only `btnSetting` is accepted when `isConnected()` is false. The application reference documents the inaccessible panels, incoming-call overlay, contact details and their controls statically.

The Dial panel's microphone action is **mute**, not gain. It is distinct from CarPlay capture and from the AEC screen's input-level meter.

## Settings container

The current left menu is **General**, **Car Setting**, **Display**, **Language**, **System**. Car Setting is provided by the vehicle/MCU path rather than a built-in `libSetting.so` panel. Sound/EQ, clock, wallpaper and audio transmitter panels exist for other configurations but are not exposed as current left-menu tabs.

### General

| Visible control | Value displayed in this session | Function |
|---|---|---|
| Volume | `30` | Main logical playback-volume level; no dB meaning is inferred. |
| Navigation Volume | `25` | Navigation audio level, separate from the main channel. |
| Auto start phone link app | Checked | Controls automatic phone-link startup. |

These are observed values, not independently proven factory defaults or complete slider ranges. Other compiled General controls include mute, beep, speed-based volume and driving-video policy, with profile-specific visibility. The Settings reference records their keys and conditions.

### Car Setting

| Visible row | Observed selection | Function |
|---|---|---|
| Reverse camera | After loading Track | Chooses camera/source policy. This English translation corresponds to the code's **AfterMarket Camera** option; it is not a separate track-loading operation. |
| Reverse condition | Parking Key | Chooses the vehicle trigger/source used to identify reverse. |
| Front camera time out | `0S` | Front-camera timeout; code offers 0–30 seconds in five-second steps. |
| Dedicated right view | Off | Selects right-camera activation policy. |
| Reverse Guidelines | On | Controls the reverse-guideline policy. |
| Reverse radar | On | Controls reverse radar-overlay policy. |

The choice dialog has a title, a scrollable option list, a selected-row highlight and **Cancel**. The choices are **None**, **After loading Track**, **OE Camera**, and **AfterMarket 360**. Complete choices, current-profile conditions, item IDs, `carsetting.ini` keys and MCU synchronization are in the vehicle/MCU reference. Opening a selector was observed; physical camera and CAN effects were not tested.

### Display

Three sliders control **Brightness**, **Contrast** and **Saturation**. **Default** restores image defaults, rather than performing a factory reset. No numeric values are printed in this skin. Day/night backlight and automatic-backlight controls exist in a conditional view; their presence in the binary does not make them visible on this profile. A changing virtual slider is not proof that the physical display controller accepts the setting.

### Language

The list highlights the selected language, **English**, and scrolls using its right-hand control/gestures. Visible entries include simplified Chinese, traditional Chinese, Brazilian Portuguese, Korean and Spanish; Danish is partly visible below. Selection changes the UI language without a separate Apply button. Installed translation assets are listed in the Settings reference.  numeric mappings should not be inferred from list order.

### System

Observed fields:

- Software: `Box-P260 V3.22.1.2025-11-21`.
- Hardware: `02-0010-05-00-00-00-00`.
- System: `Linux_3.4.0_`.

The System label is a firmware-reported version string.

**Factory reset** opens a confirmation and, if accepted, requests persistent reset and reboot. It was not accepted. **Factory Mode** opens the maintenance menu. Conditional system entries also include steering-wheel learning and fault query. Missing MCU/Bluetooth/CAN replies can leave optional version fields absent.

## Factory and engineering screens

### Factory menu

The current menu contains **Echo Cancellation**, **Advanced setting**, **Phone Link setting**, **Reboot**, **Protocol Capture**, **Reversing Camera mode** and **MCU Setup**. Ordinary Factory Mode opened directly in simulator navigation. This does not mean its Advanced setting route is unprotected.

Menu placement depends on `AdminSetItems`, profile flags and the available hardware adapter. Advanced/admin actions include boot-logo selection, factory configuration, LCD test, touch calibration and screenshot capture. Other builds expose key-learning functions. Each destination and its action boundary is described in the Settings reference.

### Advanced setting keypad

The keypad has digits **0–9**, **Backspace**, **Clear**, **Ok** and a text field. Code limits entry to eight characters and compares configured/compiled access values. The recovered comparisons and defaults are documented in the Settings reference.

The access check is native: an invalid code is rejected and the compiled code opens the advanced menu.

### Echo Cancellation

The screen describes an **echo cancellation delay automatic correction procedure**, asks for quiet surroundings and sufficient volume, and has **Start**. The thin input-level area belongs to the calibration display.

**This is not a microphone-volume control.** Decompiled capture code computes sample amplitude and emits `micVolumeChange(int)` to a progress bar. A successful calibration can save `AECDelay`; the Settings reference describes that sequence. The active audio configuration uses `dsnoop` capture and has no `MicBoost` stage or recovered microphone-gain control.

Simulator execution reaches a native failure result without audio hardware. Successful calibration, physical capture/playback, delay accuracy and persistence remain unverified on hardware.

### Phone Link setting

| Visible row | Displayed selection/state | Purpose |
|---|---|---|
| Android Link Type | USB CarLife | Selects the Android connection backend/mode. |
| IPhone Link Type | Wireless CarPlay | Selects the iPhone connection mode. |
| Mirroring Link Type | Wireless Mirroring | Selects mirroring connection mode. |
| Android auto use touch | Checked | Advertises/permits the configured Android Auto touch policy. |
| Right hand car driver | Unchecked | Configures driver-side policy. |
| Disable phone link audio | Unchecked | Configures phone-link audio policy. |

**Apply** saves edited configuration and reports that it becomes effective after restart. The generic table is reused for factory and CAN settings; those modes can expose different selectors and flags. Exact configuration-file spellings include inconsistencies such as `AndroidLinkTpye` versus `AndroidLinkType`; the detailed references preserve them rather than silently correcting them.

### Protocol Capture

The initial screen has **MCU** checked, **CanBus** unchecked, **Start Capture**, **Start Record** and an empty data area. Capture and recording are separate actions. The reference documents stream selection, start/stop, recording paths and error conditions. Capture Start/Stop was exercised through the native callbacks; recording without storage reported the native missing-storage message. Physical collection and recording require hardware/media.

### Other engineering destinations

MCU Setup visibly exposes banks **A**, **B**, **C** with bit columns **0–7**, plus a **D** slider/value and checkbox. The observed numeric value was `0`. The control handlers assemble, save and synchronize bytes; there is no separate visible Apply button in this skin. This does not verify physical MCU effects.

The separate video-mode chooser offers **Auto** and supported CVBS/AHD formats, plus **Cancel**. Complete choices and selector mapping are in the Settings reference. Cancellation was exercised; camera format switching requires hardware.

| Screen or action | Coverage and operating boundary |
|---|---|
| Reversing Camera mode | Observed chooser including Auto and supported CVBS/AHD formats; changes video input mode rather than the six Car Setting policies. |
| MCU Setup | Observed raw MCU bitfield/numeric editor; handlers persist and synchronize bytes. Actual replies and bit meanings depend on the connected MCU. |
| Factory setting / CAN setting | Reusable configuration table, selectors, booleans, Apply, Export and Sync. Sync modifies system defaults and is distinct from Apply. |
| Steering-wheel / panel / virtual / IR learning | Separate learning modes, target action buttons, sampling/status feedback, clear/apply operations and physical key dependencies. |
| Boot Logo | Asset selection and installation workflow; conditional storage/resources. |
| LCD Test | External `LCDTest -qws` application launched from the menu; not an ordinary launcher tile. |
| Touch calibration | Core calibration overlay and `ts_calibrate` process; actual touchscreen calibration changes were not performed. |
| Screenshot | Shared capture/save dialog with destination/storage dependencies. |
| Radio region, sound/EQ, audio transmitter, wallpaper, date/time | Compiled Settings panels whose current visibility is conditional; complete controls are in the Settings reference. |

## Screens that require other states or devices

The application reference covers local Music/Video/Photo controls, playlist routes, Bluetooth contacts/history/dial/music/call overlays, CarPlay/CarLife/Android Auto/ECLink/HiCar connection hosts, mirroring tools, AV/camera/DVR/TV/radio, document/help, vehicle information and screen saver. The core/recorder reference adds the shipped recorder's live view, recording/settings, file list, playback, indicators and confirmations. The vehicle reference adds other adapter/product-specific panels.

Shared choice, playlist, tips, loading, volume, air-conditioning and update dialogs are documented with their entry points and controls in the launcher internals reference. They are separate from the launcher's icon list. Their static documentation does not imply that every corresponding device or event is available in QEMU.

Media playback, connected Bluetooth/phone surfaces and vehicle overlays require real inputs; they are not qualified by disconnected navigation.

## Limits

The references are a map of recovered native behavior, not original buildable
source. Numerical ranges, enum meanings and persistence are stated only where
supported by code or observed UI. Destructive reset, Sync, pairing deletion,
calibration acceptance and physical camera/MCU effects are not implied by
opening their screens.
