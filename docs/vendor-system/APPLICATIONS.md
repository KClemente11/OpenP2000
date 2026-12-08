# Applications opened from the launcher: screens and functions

This describes the unit's original firmware, as examined on one unit. It is kept
as research for reference. It does not describe OpenP2000, which contains no
vendor software.

This is the native application reference
for the launcher and Settings documentation. It covers the local media,
Bluetooth, phone projection, camera/video, radio, help and vehicle applications
that are present in this firmware. Presence in the image does **not** mean an
icon is enabled in the Box-P260 product profile.

## Interpretation and limits

- **Observed**: the original firmware's disconnected UI/navigation was exercised in a simulator.
  This does not establish working playback, projection or physical effects.
- **Static**: the screen/control is identified by symbols, Qt metadata, resources,
  translations or recovered handlers; it has not necessarily been opened.
- **Hardware-dependent**: a phone, storage/media, Bluetooth, capture, tuner, CAN or
  MCU is required. Presence in the image does not prove current-profile support.

This reference describes the original application contracts, not complete
runtime coverage of every branch.

All app windows expose lifecycle and navigation hooks such as `onLoadUiSkin`,
`onVisibleChange`, `onHomeEvent`, `onBackEvent`, `msnAppNotify`,
`msnAppStateChange` and/or `msnAudioFocusChange`. Their presence should not be read as identical Home/Back
semantics in every application. The simulator's original Back returns from
CarLife, Mirroring and Music to Main; full-screen media and modal dialogs may
have an intermediate close/full-screen-exit step that still needs interaction
testing.

## Product profile and reachability

`MsnProductInfo.ini` identifies `ProductId=Box-P260`, `ResourceName=Box-P260`,
`ProductType=2`, `ScreenType=1`, `ResolutionType=1`, `McuType=16`,
`BlueToothType=5`, `RadioType=0`, `CanType=0`, `SoundType=0`.

`FactoryConfig.ini` contains these related declarations:

| Key | Value in the extracted file | Meaning supported by evidence |
|---|---|---|
| `AutoStartCarLink` | `1` | Factory configuration declares automatic phone-link startup. Actual active value may be overridden by persistent user configuration. |
| `AutoStartMedia` | `1` | Factory configuration declares automatic media startup. |
| `EnableAvin` | `1` | AV input is declared enabled. Physical source routing is still product-dependent. |
| `IPhoneLinkType` | `2` | Connection selector consumed by CarPlay; numeric enum meaning requires the core/settings mapping. |
| `AndroidLinkTpye` | `3` | **Exact spelling in the file.** The CarLife/Android Auto binaries refer to `AndroidLinkType`. This report does not assume those strings are interchangeable or that the misspelled declaration is effective. |
| `MirroringLinkType` | `2` | Mirroring connection selector; enum semantics require the core/settings mapping. |
| `EnableDVRView` | `0` | The DVRView app is explicitly disabled in this factory file. |
| `EnableBackToCar` | `0` | Back-to-car visibility/behavior is disabled by this declaration. |
| Bluetooth `DeviceName`, `PairCode`, `AutoConnect` | `Car_Audio`, a four-digit code, `1` | Factory identity, pairing code and autoconnect declaration, not a readback from the running Bluetooth hardware. |

The native home includes Music, CarPlay, CarLife, Mirroring, Bluetooth, Video,
AV in and Settings. Do not infer that radio, digital TV, vehicle info, ECLink
or HiCar are enabled solely because their libraries/skins are shipped.
`RadioType=0` and `CanType=0` are especially relevant to optional
radio and vehicle applications, but this reference does not assign undocumented
enum meanings to `0`.

## Local media

### Music — `libMusicPlayer.so`, `MusicPlayerWindow`

**Observed:** plugin loading and Back navigation were exercised. Empty/disconnected UI is testable locally;
real file playback, ALSA output and metadata decoding need media/audio testing.

| Screen element/action | Function or static evidence | Result / qualification |
|---|---|---|
| Track display | `refreshMetaInfo`, `resetMetaInfo`, `onMetaInfoChange`; `txtMusicName`, artist and album objects | Current track name, artist, album, count and cover image. `Unkown` is the firmware fallback spelling. |
| Cover art | `ExtractID3`, `ExtractFLAC`, `ExtractMP4`, `ExtractASF`, `ExtractAPE`, `GetEmbedded`, `WriteCover` symbols | Embedded artwork helpers exist for multiple tagging families; this is not a tested file-format compatibility list. |
| Play/pause | `on_btnPlayOrPause_clicked`, `onPlayOrPause`, `onPlayStateChange` | Toggle playback and update button state. |
| Previous/next | `on_btnPre_clicked`, `on_btnNext_clicked` | Select neighboring track; random-selection helper exists. |
| Position slider | `on_sliderPlayed_sliderPressed`, `...valueChanged`, `...sliderReleased`, `onPlayTimeChange` | Seek and show elapsed/total time. |
| Playback mode | `on_btnPlayMode_clicked`, `onSwitchPlayMode`, `setPlayMode`, `getPlayMode`, `updatePlayModeBtn` | Resource states identify shuffle, ordered, repeat-one and loop modes. Exact cycle order and end-of-list semantics are untested. |
| Playlist/files | `on_btnPlayList_clicked`, `onPlayListItemSelected`, `onPlayListInited` | Open shared playlist UI and play selected index. Shared browser behavior belongs to the common UI reference. |
| EQ | `on_btnEqSet_clicked` | Entry to sound/EQ configuration; not a separate equalizer implemented in this library. |
| Video | `on_btnVideo_clicked` | Navigate to local Video app. |
| Bluetooth / USB music | `on_btnBtMusic_clicked`, `btnBtMusic`, `btnUSBMusic` | Alternate `Car-A318` generated UI has source tabs. Presence does not prove those controls are visible on Box-P260. |
| Resume/removable storage | `playRecordMusicFile`, `playMusicFromFile`, `playMusicFromIndex`, `onDiskDeviceStatusChange` | Remembered selection and storage-arrival/removal paths exist. |

Configuration strings: `MusicPlayer.config`, `PlayMode`, `PlayedTimes`,
`PlayFilePath`, `PlayTotolTime`, `PlayState`, `EnableMediaMode`,
`ResourceName`. The exact persisted value encoding, defaults and save timing
are not established by strings alone. `onSaveConfig` is only four bytes in
the ELF; persistence must not be assumed to happen in that hook.

### Video — `libVideoPlayer.so`, `VideoPlayerWindow`

**Static; media/video-dependent:** the disconnected simulator lacks the ALSA
control and `/dev/ark_display` devices needed for playback/display initialization.
Successful video playback remains unverified.
Controls identified statically are play/pause, previous, next,
playlist, elapsed/total-time seek slider, aspect-ratio switch and Music return.
`onShowFullScreen`, `onShowNomalScreen`, `onToggleScreen`,
`onFullScreenTimeout` identify full-screen and control-panel modes.
Ratio resources identify stretch, full screen, 16:9, 4:3 and 1:1 states;
`refreshSwitchVideoRationButton` and `on_btnSwitchRatio0_clicked` implement the
ratio-selection path. Exact cycle order is unverified.

The same window has a **driving-prohibition state**, not a separately exported
screen class: `checkHandBreakOrAllowVideoPlay`, `setWarningTipsDlgVisible`,
`isWarningTipsDlgVisible`, `msnAppStateChange`, the warning icon and
`Prohibit watching video when driving` source text. The English catalog renders
it as “Watching videos is prohibited when driving”. It depends on vehicle
state/configuration; the simulator does not verify the actual interlock.

Playback/resume handlers are `playVideoFromFile`, `playVideoFromIndex`,
`playRecordVideoFile`, `onPlayListInited`, `onPlayListItemSelected`,
`onPlayStateChange`, `onPlayTimeChange`, `onDiskDeviceStatusChange` and audio
focus/timer hooks. Configuration strings: `VideoPlayer.config`, `PlayState`,
`PlayFilePath`, `PlayedTimes`, `VideoRatio`, `EnableMediaMode`,
`EnableVideoWithSpeed`. These are not evidence that a user may change every
key from this screen.

### Gallery — `libPhoto.so`, `ImageViewerWindow`

**Static; file-dependent.** One main image-viewing screen has these functions:

| Control/state | Behavior supported by names/objects |
|---|---|
| Previous/next | `on_btnPre_clicked`, `on_btnNext_clicked`, `playImageFromIndex`. |
| Play/pause | `on_btnPlayOrPause_clicked(bool)`, `onPlayTimer`: automatic slideshow path. Interval is not established. |
| Rotate | `on_btnRotate_clicked`, `rotateImage(int)`. Rotation step is not established here. |
| Zoom/pan | `on_btnZoomOut_clicked`, `on_btnZoomIn_clicked`, `resetScaleSteps`, `getScaleFromIndex`, `checkTranslatePoint`, mouse handlers. Icon filenames appear swapped relative to zoom object names; verify actual direction interactively. |
| Playlist | `on_btnPlayList_clicked`, `onPlayListItemSelected`, `onPlayListInited`: shared file browser. |
| Set wallpaper | `on_btnSetWallpaper_clicked`, `EnablePhotoWallpaper`, success text `Set wallpaper successfully`. Availability is conditional. |
| Full-screen / normal | `onShowFullScreen`, `onShowNomalScreen`, `onToggleScreen`, `onFullScreenTimeout`. |
| Loading/error | `Loadding photo ...`, `Unsupported file format or photo is too large!`, `Load Image Failed:`. These are states/tips, not separately identified application classes. |

Configuration strings: `Photo.config`, `PlayFilePath`, `PlayIndex`,
`IsAutoPlay`, `EnablePhotoWallpaper`. `loadImage`, disk-device change,
remembered-image and configuration hooks are present. Maximum image dimensions,
format coverage and restart persistence require further tests.

## Bluetooth — `libBlueTooth.so`

**Observed:** the disconnected Bluetooth app opens Settings; other panels remain
native-gated and statically described below. Bluetooth/call/audio behavior is
hardware-dependent. This library
contains much more than a launcher button: a multi-panel telephone app, a
separate optional BT Music window, dialogs and three named adapter backends
(`BlueToothAdapter_SD851`, `...Blueware`, `...HD6956`). The shipped adapter
classes do not prove which backend is selected by `BlueToothType=5`.

The disconnected navigation restriction is confirmed in code:
`BtMainWindow::setCurrentView` first checks `isConnected()`. If disconnected,
it accepts only the requested object name **`btnSetting`**, and returns before
creating/showing other panels. Every tab's click handler delegates to
`onSelectChange`; `showContactView` and `showHistoryView` also check the
connection. Disconnected taps on Dial/Contacts/Music remaining on Settings are expected behavior; the compared object-name string is `btnSetting`.

### Telephone container and panels

| Screen class and entry | Controls, functions and states |
|---|---|
| `BtMainWindow` — Bluetooth application | Tabs/buttons `btnDial`, `btnContact`, `btnHistory`, `btnMusic`, `btnSetting`, each with a matching handler. `setCurrentView`, `getCurrentViewName`, `showContactView`, `showHistoryView`, `onShowDialPanle` manage panels. Container handles HFP/A2DP state, incoming/outgoing/talking events, contacts/favorites/history loading and saving, UUID/phone identity and CarPlay pairing interactions. |
| `BtDialPanel` — Dial tab | Number keys, backspace, call, hang up, `btnMicMute`, `btnSpeekSwitch`, name/number/time display. Matching callbacks include `onInputChar`, `on_btnCall_clicked`, `on_btnHandup_clicked`, `on_btnBackSpace_clicked`, `on_btnMicMute_clicked(bool)`, `on_btnSpeekSwitch_clicked(bool)`. Has incoming/dialing/talking states, answer/reject paths, call timer and zero-click/zero-long-press handlers. The meaning of long-press zero is not established by the name. |
| `BtContactPanel` — Contacts tab | Contact list, Sync Contacts button, Favorite filter. `onClickItem`, `on_btnSyncContacts_clicked`, `on_btnFavorite_clicked`, `onUpdateContacts`, `onUpdateFavorite` identify list and filter behavior. |
| `ContactDialog` — selected contact | Name and number, Call, Favorite checkbox, Close. `setContactData`, `getContactIndex`, `isFavorite`, `on_btnCall_clicked`, `on_chkFavorite_clicked`, `on_btnClose_clicked`; emits `callNumber` and `favoriteChange`. |
| `BtHistoryPanel` — History tab | Incoming/answered (`chkAnswer`), outgoing (`chkOutgoing`), missed (`chkMissCall`) filters; history list; Sync History. `onUpdateCallHistory_Incoming/Outgoing/Missed`, `onClickItem`, `on_btnSyncHistory_clicked` implement those paths. A `btnClearHistory` object exists, but no matching named slot survives: its actual wiring/visibility is unresolved and it is not recorded as verified functionality. |
| `BtMusicPanel` — Music tab inside telephone app | Track/artist/album metadata, previous, play/pause, next; `onMusicMetaChange`, `onPlayOrPause(bool)`, `onA2DPStatusChange`, `onBluetoothDisconneted`. Actual Bluetooth media transport is external. |
| `BtMusicWindow` — separate optional BT Music app | Separate music screen with metadata, previous/play-pause/next, EQ and USB Music. `on_btnEqSet_clicked`, `on_btnUSBMusic_clicked`, `onMusicMetaChange`, `onPlayTimeChange`, `onPlayStateChange`. Identified `Ui_BtMusicWindow_CarA318` is product-specific; `EnableBTMusicApp` controls the separate-app path. |

**Microphone control distinction:** the telephone Dial panel has a microphone
**mute** action. The selected decompilation dispatches the callback to a
Bluetooth-adapter virtual method; adapter strings include `MICMUTE=%1`.
This does not establish microphone gain control, nor control over CarPlay's
capture path. No microphone-gain slider was identified in these application
UI classes. The Settings echo-cancellation screen also has **no recovered
microphone-gain slider**: its `micVolumeChange(int)` is an amplitude-meter
signal connected to a progress bar, not a gain setter. See the
[Settings microphone correction](SETTINGS.md#echo-cancellation-echocancellationwindow).

### Bluetooth settings panel — `BtSettingPanel`

**Observed:** initial visible panel when opening Bluetooth while disconnected.
Only appearance/navigation is verified; the virtual machine has no functioning
Bluetooth adapter or connected phone.

| Setting/action | UI/implementation | Qualification |
|---|---|---|
| Bluetooth power | `chkBTPower`, `on_chkBTPower_clicked(bool)` | Selected pseudocode calls adapter, starts/stops autoconnect timer and invokes configuration save. |
| Auto Connect | `chkAutoConnect`, `on_chkAutoConnect_clicked(bool)`, `onAutoConnectTimer`, `onConnectTimer` | Enables/disables autoconnect state/timing. Device choice and retries depend on adapter and existing list. |
| Auto Answer | `chkAutoAnswer`, `on_chkAutoAnswer_clicked(bool)`, `onSetAutoAnswer(bool)` | Boolean automatic-answer setting. Delay/default not established. |
| Device connection | Paired-device `listView`, `on_listView_clicked`, `onRecvPariedDevice`, `onScanDeviceResult` | List selection plus scanning/paired-device state callbacks exist; no standalone Scan button is identified in this UI. |
| Disconnect | `btnDisconnet`, `on_btnDisconnet_clicked` | Stops timer and dispatches adapter disconnection. |
| Clear paired list | `btnClearPairedList`, `on_btnClearPairedList_clicked` | **Also invokes `BtMainWindow::clearCarplayPairList`** before clearing adapter/list state. This action is broader than hiding device rows. |
| Identity | Device-name and pair-code labels; `onRecvDeviceName`, `onRecvPairCode`, `onRecvLocAddress` | Shows identity. No editor for these fields is established in this app panel; factory/default config supplies identity. |
| Connection tips | `refreshConnectDeviceTips`, `refreshDiscConnectedState`, `setCarPlayLinkTipsDialog` | Disconnected, connecting, failed, connected and “CarPlay is linked, Bluetooth is disable” states. Whether that restriction applies depends on the active projection/configuration. |

Settings/config strings: `BlueTooth.config`, `AutoConnect`, `AutoAnswer`,
`DeviceName`, `PairCode`, `BTPower`, `EnableMultipleConnect`,
`Auto ConnectTime`, `EnableBTMusicApp`, `DisablePhoneLinkAudio`,
`DisableAAutoBluetooth`, `CarPlayPairList`, `Contact-%1.cfg`,
`CallHistory-%1.cfg`, `Favorite-%1.cfg`. Some are factory policy/backend keys,
not controls exposed in this panel. Current values and enum meanings are not
inferred from names. Factory defaults are recorded earlier.

### Calling and synchronization dialogs

`CallingDialog` is the incoming/active-call overlay. Its generated form is
named `Ui_IncomingDialog`, which does **not** establish a second separately
implemented `IncomingDialog` class. It shows caller number/time and has Answer,
Reject and Show Bluetooth Window actions. Methods include `init`, `setStatus`,
`updateNumber`, `updateTimeString`, `on_btnAnswer_clicked`,
`on_btnReject_clicked`, `on_btnShowBtWnd_clicked`, `onCallTimer`,
`onVisibleTimer`, `answerCall`, `rejectCall`.

The container also creates common `TipsDialog` instances for “Syncing contacts
(%1) ...”, “Syncing call history...” and disconnected/link restrictions;
`showSyncDialog` / `closeSyncDialog` expose those states. They are shared
dialogs rather than extra screen classes defined by this library.

`BlueToothPlugin::createMainWindow` first asks the base plugin for its existing
main window, creating `BtMainWindow` only when needed. It additionally creates
`BtMusicWindow` when the relevant factory selector is `1`.
`BlueToothPlugin::customEvent` has separate routes for the main phone app and
the optional music app, handles shortcuts to contact/history views, and turns
some framework events into key press/release events for the music window.
These are concrete reasons to keep the original plugin registered when
replacing only the launcher. Constructing a visually similar phone panel
would omit its adapter/event/secondary-window responsibilities.

## Phone projection

These are local connection/host windows. A successfully connected phone
renders its own CarPlay, Android Auto, CarLife or mirrored screen content.
Those remote screens and app settings cannot be enumerated from the launcher's
Qt symbols. All hosts have touchscreen translation and app visibility/state
handling. Actual projection, calling, sound routing, wireless discovery and
headlight/day-night behavior require connected-phone and hardware tests.

| Local screen | Entry, states and actions | Settings/dependencies/status |
|---|---|---|
| `CarPlayWindow` (`libMsnCarPlay.so`) | Launcher/phone event → disconnected, Bluetooth required, connecting, unlock phone, failure, or projection surface. Methods: `refreshConnectType`, `isPhoneConnected`, `isUSBConnected`, `isIPhoneBluetoothConnected`, `showNoPhoneInsertTips`, `setLoadingTips`, `retryConnect`, `onLinkStatusChange`, `updateLinkStatus`; touch begin/update/end; `switchHeadLightState`; `startCall`/`endCall`. `onSwitchOTGTimeout` plus a sysfs OTG command identifies USB-mode transition logic. | `IPhoneLinkType`; shared `libLinkLibs`, phone-link services, Bluetooth/Wi-Fi/USB, video/audio devices. Static host implementation; disconnected Main icon observed, full connection unverified. |
| `CarLifeWindow` (`libMsnCarLife.so`) | Disconnected insertion screen; Android Bluetooth required; hotspot instructions with SSID/PSK; connecting; missing CarLife; unsupported phone; failure; unlock/keep CarLife foreground; projection. `refreshConnectType`, `isWLANConnected`, `getTipsText`, `refresLinkTips`, `retryConnect`, `updateLinkStatus`, `translateTouchEvent` plus touch phases. | `AndroidLinkType`; `wlan1`, phone-link services and Bluetooth/USB/Wi-Fi. **Observed** disconnected insertion screen and Back in simulator navigation. Hotspot/projection states static. |
| `CarAutoWindow` (`libMsnCarAuto.so`) | Android Auto host: disconnected, Bluetooth required, connecting, app missing, unsupported phone, failed connection and projection. Same class of status/touch/retry/connection-type handlers as CarLife. | `AndroidLinkType`; Android Auto service/library, phone/Bluetooth/USB/Wi-Fi/audio/video. Static; enabled icon/current connection not established. |

“Retry” above names a host implementation method. It does not assert that a
visible Retry button exists on every host. `Phone is not inserted!` is often
translated to “Phone is not connected”; quote exact visible wording only from
a runtime check in the active language.

### Mirroring — `libMsnMirrLink.so`

| Class / screen | Controls and behavior |
|---|---|
| `MirrLinkWindow` | Main host with disconnected/activation-required/Android-Bluetooth/connecting/failure states, iPhone screen-mirroring waiting state and Android hotspot instructions. `onPhoneSelectChange`, `refreshConnectType`, `updateLinkStatus`, `onLinkStatusChange`, touch forwarding, visibility/Home/Back handling, flow-button position and tool-dialog hooks. **Observed:** opening/back navigation; connected phone display unverified. |
| `PhoneSelectWidget` | Explicit iPhone and Android choices (`chkIphone`, `chkAndroid`), callbacks `on_chkIphone_clicked(bool)`, `on_chkAndroid_clicked(bool)` and `phoneSelectChange(int)`. Static screen class; current profile's exact selection presentation requires runtime verification. |
| `FlowButton` | Floating control with position-moved signal and mouse handling. Host `onFlowButtonClick` opens/toggles tools; `onFlowButtonPosMoved` handles stored position. |
| `ToolsDialog` | Menu, Home, Back, Exit and Mini buttons; `keyPressed(int)`, `minimized`, individual click slots, `onHideTimeout`, `setVisible`. These are phone/tool commands in the host context; their final target behavior must be checked with a phone. |

Persistent-name strings: `AndroidMirrorLink.ini`, `FlowBtnPos`,
`PhoneConnectType`; factory selectors `MirroringLinkType`, `IsEnableTVOUT`,
`ARKTVOUT`. CVBS clock/device-memory helpers are backend functions, not
additional user settings. This module and ECLink each define their own
`ToolsDialog`/`FlowButton`; treat them as separate implementations even where
names and artwork match.

### ECLink — `libMsnECLink.so`

`ECLinkWindow` provides the host plus activation/license/app-version state:
`onLinkAppInfo(int,QString,QString,QString)`, `onLinkSoundChange`,
`onLinkStatusChange`, `getTipsText`, `isPhoneInserted`, `updateLinkStatus`,
`setLoadingTips`, touch forwarding, `setBackButtonVisible`,
`onFlowButtonClick`, `onFlowButtonPosMoved`, `onToolKeyPressed`. Strings
identify device-not-activated, no phone, connecting, ECLink missing,
unsupported phone, connection failure, unlock/foreground requirement and
license count. All are **static**; no ECLink activation or phone test is claimed.

Its `FlowButton` and `ToolsDialog` provide the same five named controls as
Mirroring: Menu, Home, Back, Exit, Mini, plus auto-hide/minimize handling.
Config strings are `ECLink.ini`, `FlowBtnPos`. The exported factory plugin
class happens to be named `MsnCarLifePlugin`; it is still in the ECLink
library and must not be confused with the CarLife implementation.

### Callback boundaries (notes for anyone replacing the launcher)

The application UI is a set of participating plugins, rather than a set of
independent executable windows. The native application interfaces expose these separate
responsibilities:

| Callback family | Role in the existing design | Consequence for a launcher replacement |
|---|---|---|
| Plugin `createMainWindow()` | Creates the application's vendor host window. `customEvent(QEvent*)` is the separate framework-event entry. | Request existing applications through their plugin/framework route. Merely loading a library or drawing an equivalent icon does not create the application window or establish its event registration. |
| `onVisibleChange(bool)` / `setVisible(bool)` | Host visibility transition hooks are separate from paint/layout. Media, projection and capture windows also expose device/audio/state callbacks. | Showing a surface can trigger lifecycle work; a replacement must use the framework transition instead of assuming visibility is a visual-only property. Exact work is module-specific and needs the handler implementation. |
| `msnAudioFocusChange(old,new)` | Media/photo/document windows expose audio ownership changes; media also has a release timer. | Returning Home may leave playback alive or change focus according to the vendor policy. A replacement should retain that policy until deliberately changing and testing it. Names alone do not prove that Home stops audio. |
| `isModeApp`, `isVideoApp`, `isVideoAppBkTransparent`, `isLongLiveApp` | Framework capability/state queries distinguish navigation participants, video surfaces, transparent video backgrounds and long-lived hosts. | Preserve the vendor window while replacing the home screen; do not reproduce these query results by guesswork. A solid replacement window covering the screen could hide hardware video rendered below Qt. |
| `msnAppNotify` / `msnAppStateChange` | Asynchronous phone, disk, vehicle and global-state entry points. Reverse, call and projection windows have named hardware/status callbacks in addition to user actions. | The visible screen can change because of a reverse signal, incoming call or link event. App switching must continue to allow those events and the original overlay priority. |
| `translateTouchEvent` / touch begin-update-end | Projection hosts translate local touch input into phone-link input, rather than ordinary Qt button clicks. | Keep the host's touch surface/input route for an existing projection app. Replacing the home screen does not require reimplementing phone rendering, but a new overlay must not swallow its input. |
| Home/Back plus full-screen/dialog handlers | App exit, host Home/Back, toolbar commands and closing full-screen/modal UI are different paths. | Test each transition with the intended application. The callback inventory is a map for tracing those paths; it is not evidence that every callback should always route directly to Main. |

These are architectural constraints supported by the recovered callback
surfaces and existing app responsibilities, not a verified drop-in ABI recipe.
The shared framework and launcher internals reference owns exact interface,
event-number and registration details.

### HUAWEI HiCar — `libMsnHiCar.so`

| Class / screen | Functionality |
|---|---|
| `HICarWindow` | Main host, connection type/status, phone/USB/Bluetooth checks, SDK initialization, touch and key forwarding, wireless enablement/reconnect, headlight state. `showConnectionTips`, `showConnectingTips`, `showConnectFailedTips`, `showGetConnectCodeFailedTips`, `requestHiCarLinkStatus`, `requestHiCarKeyValue`, `requestTouchAction`, `requestReconnectWirelessConn`, `enabletWirelessHiCar`, `retryConnect`. |
| `ConnectTipsForm` | Wired USB instructions and wireless connection instructions; six code digits `txtCode0`–`txtCode5`; Cancel. `setConnTipsType`, `setPinCode`, `on_btnCancel_clicked`, `setVisible`. |
| `ConnectingForm` | Animated loading image and “Connecting to %1 ...” text. `setLoadingText`, `onLoaddingTimer`, `setVisible`. No cancel button is identified in this form. |
| `ConnectFaileForm` | Initialization/connection failure title, three recovery-tip labels, Reconnect, Cancel. `setConnectTipsType`, `on_btnReconnect_clicked`, `on_btnCancel_clicked`, `retranslateUi`. Recovery strings mention reconnect, checking USB cable and restarting the car system after shutdown. |

All HiCar screens are **static** and hardware/phone-dependent. Bluetooth
initialization is explicitly checked; strings include “Bluetooth is not
inited, cannot start hicar”. Framework/backend libraries such as
`libLinkLibs`, `libhicar` and the HiCar SDK are outside the launcher plugin.

`libAutoDongle.so` was inventoried as a related backend: `ArkDongleChannel`,
`ArkDongleServerReader`, sockets/callbacks/threads. No local window or Qt
screen class was found in that library. It is not documented as another
user-visible app.

## Camera, AV input and external video devices

All screens in this section are **static and hardware-dependent**. A generic
simulator display does not emulate a physical camera/video signal, MCU reverse
switch, parking sensors, steering angle or tuner. Many routes use a transparent
Qt surface over a separately rendered video layer.

| Screen class | Entry and functions | User-visible states / controls |
|---|---|---|
| `AvinWindow` (`libAvin.so`) | AV/AUX app → `onOpenAvin`, `onStartAvin`, `onCloseAvin`, `onEndAvin`, `setDVRSource`, source-dependent `reSetAppId`, `onDetectSignal`, `toggleFullScreen`. | External audio input, detecting video, signal detection failure; full-screen toggle; driving-prohibition tips via `checkHandBreakOrAllowVideoPlay` / warning visibility hooks. Config strings `AUXType`, `AUXSource`, `ARKTVOUT`, `/tmp/video`. |
| `CarReversingWindow` (`libCarReversing.so`) | Reverse/device/MCU event → `onReverseSignalActive`, `startCarReversing`, `endCarReversing`, `onDetectSignal`, `onCameraConfig`, `setDVRSettingDlgVisible`. | Reverse-camera surface with steering-track and radar overlays; updates track/radar, OSD visibility, reverse-signal state. `onPressTimeout` suggests a held-press path, but the exact user gesture is unverified. |
| `DVRWindow` (`libDVR.so`) | Recorder app/event → `onDeviceStateChange`, `onUpdateOSD`, `toggleFullScreen`, `onShowStatusBarTimer`, `onExitDVR`. | Recorder-supplied OSD/video and full-screen/status-bar behavior. A `DVRAdapter_Buding` loads `/msnprofile/budingdvr/libtvz.so.1`; recorder-specific menus can be external to the Qt host and are not enumerated as local screens. |
| `DVRViewWindow` (`libDVRView.so`) | App or source event → `setDVRSource`, `getDVRSource`, `reSetAppId`, `isCarReversing`, `onStartDVR`, `onStopDVR`, `onDetectSignal`, `toggleFullScreen`. | Capture/source display, signal failure and full-screen behavior. `EnableDVRView=0` in factory config; current enabled launcher entry is not claimed. |
| `DigitTvWindow` (`libDigitTv.so`) | Digital-TV app → `onOpenAvin`, `onStartAvin`, `onCloseAvin`, `onEndAvin`, `onDetectSignal`, `toggleFullScreen`, `onPressTimeout`. | Signal detection/failure and driving warning. `DigitTvAdapter_RXD` / `...SLX_IR` are external tuner backends. Config/source strings `DTVSource`, `ARKTVOUT`, `/tmp/video`. No locally generated channel list/menu screen is established; external tuner OSD may provide it. |

### Reverse-camera settings — `DVRSetDialog`

This dialog belongs to `libCarReversing.so`; its name does not mean it is the
external recorder's settings screen. Entry is the reversing window's camera
configuration path, conditional on `EnableDVRSetting`/product behavior.

| Control | Relevant callbacks/config | Effect supported by static/decompiled evidence |
|---|---|---|
| Brightness | `sliderBrightness`, `on_sliderBrightness_valueChanged`; `DVRBrightness` | Calls DVR brightness backend and writes config value. |
| Contrast | `sliderContrast`, `on_sliderContrast_valueChanged`; `DVRContrast` | Calls DVR contrast backend and writes config value. |
| Saturation | `sliderSaturation`, `on_sliderSaturation_valueChanged`; `DVRSaturation` | Calls DVR saturation backend and writes config value. |
| Radar | `chkRadar`, `on_chkRadar_clicked`, `setRadarEnable`, `isRadarEnable`; `EnableRadar` | Toggles radar setting/state; actual overlay requires radar data. |
| Track | `chkTrack`, `on_chkTrack_clicked`, `setTrackEnable`, `isTrackEnable`; `EnableTrack` | Toggles track setting/state; actual path depends on camera/steering integration. |
| View mode | `btnViewMode1`, `btnViewMode2`, `btnViewMode3`, `onBtnViewModeClicked(int)`; `ViewMode` | Selected pseudocode dispatches a mode event and writes config. Exact geometry/source mapping for modes 1–3 is unverified. |
| Default | `on_btnDefault_clicked`, `resetDVRConfig` | Reapplies factory brightness/contrast/saturation defaults; pseudocode reads factory values with initial DVR backend values as fallbacks. It should not be described as resetting the entire unit. |
| Close | `on_btnClose_clicked` | Dismiss dialog; parent `onDVRSettingDlgVisibleChange` receives visibility updates. |

`loadUserDVRConfig` reads current DVR brightness/contrast/saturation, loads
`DVRConfig.ini` through `FileSystemService::GetUserDataAbsolutePath`, sets
autosave, reads factory defaults and loads user values. Values are treated as
bytes in the selected handlers; the exact UI slider minimum/maximum and
hardware meaning are not asserted from incomplete decompiler prototypes.
Additional related keys are `CanSubType`, `LHS`, `ReversingTrackType`,
`TrackAngleReverse`, `CarTrackImgMaxAngle`, `RadarName`.

### Radar/door overlay — `RadarDialog`

This separate overlay has front/rear radar pixmaps and door-state painting.
Functions: `updateRadarDatas(unsigned char*)`, `updateDoorStatus(int)`,
`reloadRadarPixmaps`, `reloadFrontRadarPixmaps`, `reloadRearRadarPixmaps`,
`setReversing(bool)`, `setConfig(bool,bool)`, `checkAutoVisible`,
`setVisible(bool)`, `paintEvent`. Related strings are `DrivingRadar` and
`DoorPrompt`. There are no named user controls within the radar dialog itself;
configuration is elsewhere. Physical sensor values and vehicle-specific
graphics are unverified.

## Radio — `libFMRadio.so`

**Static, optional and tuner-dependent.** `FMMainWindow` contains a complete
FM/AM tuner UI, but shipped code/resources are not proof that the Box-P260
profile enables it. Backend adapters cover MCU, Msn4730, ST7708, ST7786,
QN8035 and ST7703 families.

| Control/state | Functions and supported behavior |
|---|---|
| Frequency and band | `sliderFrequency` with pressed/value/released callbacks; `onPlayRadioFrequency`, `onSwitchToAMBand`, `onSwitchToFMBand`, `on_btnBnd_clicked`, `switchBandStation`; frequency/band/Hz labels. |
| Fine step | `btnPreStep`, `btnNextStep`, matching click slots. Factory/config flag `EnableRadioFineTuning` may affect availability. |
| Seek previous/next | `on_btnPreStation_clicked/pressed/released`, corresponding Next callbacks; `onSearchPreStation`, `onSearchNextStation`, `stopSeekStationMode`, `startLongPressAction`, `onLongPressActionTimeout`. Exact press-duration mapping is not established. |
| Search/store/preview | `on_btnSearch_pressed/released`, `onStartAMS`, `onStartAPS`, `onAPSTimeout`, `onStartSearchFMStation`, `onStartSearchAMStation`, `searchStationEnded`, result callbacks. AMS/APS paths exist; exact long-press mode selection and duration need interaction tests. |
| Presets | Six `btnStation1`–`btnStation6` widgets; `StationLabel` emits click/long-press; `onClickStationLabel`, `onLongPressStationLabel`, `setStationLabelChecked`, `addFMStation`, `addAMStation`, `resetDefaultStations`. A long-press action exists, but overwriting a preset is not claimed solely from that name. |
| LOC / stereo | `on_btnLoc_clicked`, `on_btnLiti_clicked`, `updateSTFlag`; LOC/ST indicators and stored mode strings. |
| EQ | `on_btnEq_clicked` opens shared sound/EQ settings. |
| RDS | AF/TA/PTY controls via `onBtnAFEnableClicked`, `onBtnTAEnableClicked`, `onBtnPTYClicked`, `onPTYSelected`; station name/program-type/traffic flags; `onRDSDataRecvice`, `updateRDSStatus`, `hasRDSDecoder`. Availability depends on tuner and `EnableRDS`. |
| Search/status tips | “Searching For AM Stations...”, “Searching For FM Stations...”, PI SEEK, PTY SEEK, TA SEEK, Alarm, Traffic; timers and power-up/restart handlers. |

`RDSSettingDlg` is the **program-type selection dialog**: title, `listView`,
OK, Cancel, `setSelectIndex`, list click/hover handlers, `ptySelected(int)`.
Program-type strings include news/current-affairs/information, sport,
education/culture/science, music categories, weather/finance/children,
religion/phone-in/travel/leisure/country/national music/documentary families.
The exact displayed list and translation should be obtained from the active
profile rather than treating firmware string order as user order.

Radio configuration strings: `FMRadio.config`, `FMMode`, `STMode`, `LocMode`,
`Location`, `AMFrequency`, `FMFrequency`, `AMStations`, `FMStations`,
`FMBandIndex`, `FMBandFreqs`, `AMBandIndex`, `AMBandFreqs`, `AFEnable`,
`TAEnable`, `PTYSelect`, `FMFreqList%1`, `AMFreqList%1`, `RadioArea`,
`AMCount`, `FMCount`, `FMFreqRange%1`, `AMFreqRange%1`, `EnableRDS`,
`EnableRadioAPS`, `APSDelay`, `EnableRadioFineTuning`, `EnableRadioSeekDebug`.
Band/area controls elsewhere in Settings may govern these values; not every
key is a user control in the Radio screen. Frequency-range constants for
multiple markets exist, but actual selected range/defaults remain unverified.

## Help, vehicle information and screen saver

| Screen class | Screens/controls/functions | Dependencies and limits |
|---|---|---|
| `DocumentWindow` (`libDocument.so`) | Help/document image viewer with Previous and Next; `reloadDocumentImages`, `getDocumentPath`, `loadImage`, `playImageFromIndex`; normal/full-screen and timeout handlers, read/save config hooks. Paths include `document/%1x%2/`, `default/`, `document/`. | Static. This is an image-page viewer; no PDF/Word parsing or editable text controls are established. Help content depends on packaged document images/resolution. |
| `VehicleInfoWindow` (`libVehicleInfo.so`) — Fuel Economy tab | Instant fuel, average fuel, history average, current trip, range, current average, three trip/fuel-history rows, unit labels. `onRecvProtocol(QByteArray)` updates vehicle data. | Static; needs compatible CAN/backend profile and data. `CanType` string exists; shipped table does not prove support in active Box-P260. |
| `VehicleInfoWindow` — Settings tab | `listView`, `onItemClicked(QModelIndex)`; `TPMS SET` string identifies a candidate vehicle setting/action. | Static; exact vehicle-specific rows, resulting action and TPMS function need protocol/decompiler/hardware confirmation. Do not interpret this as a functioning general TPMS app. |
| `ScreenSaverWindow` (`libScreenSaver.so`) | Clock/date, `onUpdateTime`, `getTimeString(QTime)`, `HH:mm` format, paint/visibility/Home/Back hooks, `setModeAppEnable`. `txtDate`, product resource selector and `Car-A318` variant string. | Static. Entry/timeout policy comes from core/settings. No settings controls are identified inside the screen saver itself. |

## Remaining qualification

This reference enumerates every identifiable local application screen class
in the 20 inputs and the controls/states supported by the available static
evidence. It is **not** a claim that every reachable screen has been visited,
every setting changed, or every backend function proven.

The remaining work is concrete:

1. Verify conditional/profile-dependent screens when the corresponding backend is available.
2. Test media with representative files and removable-storage changes;
   confirm seek, play-mode cycles, ratio cycles, slideshow behavior and saved
   position after restart.
3. Exercise Bluetooth calls/contacts/history, pair-list clearing, automatic
   connection/answer, mute and audio routing on real hardware.
4. Connect each supported phone mode; record host transitions separately from
   phone-rendered screens, and verify Home/Back/tool commands.
5. Use appropriate capture/tuner/vehicle hardware for camera settings, driving
   interlocks, track/radar, AV/TV/DVR, radio and vehicle info.
6. Resolve the explicitly marked uncertainty: exact factory connection enum
   mapping, `AndroidLinkTpye` spelling/override behavior, profile enablement,
   unmatched `btnClearHistory` wiring, camera view modes/ranges and optional
   vehicle settings.
