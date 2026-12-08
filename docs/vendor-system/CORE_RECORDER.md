# Core maintenance dialogs and packaged recorder screens

This describes the unit's original firmware, as examined on one unit. It is kept
as research for reference. It does not describe OpenP2000, which contains no
vendor software.

This extends the launcher, Settings and application references with UI implemented in the core executable and the packaged BuDing recorder library. These are **static findings**, not hardware validation. No calibration, configuration import, recorder formatting, file deletion or recording was performed.

## Interpretation

The findings come from the core executable and packaged recorder library.
Decompiler signatures/indirect-call arguments remain provisional, and a method
name alone does not prove runtime reachability. Recorder analysis addresses use
ELF-relative address + `0x10000`; core addresses retain their ELF virtual values.
These references do not supply recovered original C++ headers or source.

## Core: version information (`VersionDialog`)

This is a separate core dialog from the Settings System panel. It has a **Version** title, read-only `listView` and **Close** (`pushButton`). Generated `Ui_VersionDialog::setupUi` disables selection and editing; the constructor supplies a `QStringListModel` and enables outside-click hiding. ARM instructions at `0x5400c`–`0x54014` pass boolean 1 to `setHideOnClickOutside`; the raw decompiler loses that argument.

`onFirstShowEvent()` builds these rows:

| Row | Data source / behavior |
|---|---|
| App Version | Application runtime tag `0x10002` plus `GetAppVersionString()`. |
| Hardware Info | `GetHardwareInfoString()`. |
| System Version | Reads `/proc/sys/kernel/version`, removes its leading build marker, strips UTC/CST text and parses/formats a date as `yyyy-MM-dd`. A malformed or unavailable source is not a verified visible fallback. |
| MCU Version | Reads `/tmp/mcu_version`; depends on backend-populated data. |

`MsnCoreApp::showVersionDlg()` constructs it, runs it modally and destroys it afterward; the action that invokes that core method is not recovered here. The Close handler calls the inherited dismissal virtual slot. This screen has no version editor, firmware-selection control or recovered persistence write. Generated `Ui_VersionDialog` is the layout implementation of this same dialog, not another screen.

## Core: touch calibration (`CalibrateDialog`)

Settings Factory Mode exposes the action under driver/debug-file conditions; the core implements the actual screen. It paints a black background, the instructions **“Touch calibration utility”** and **“Touch crosshair to calibrate”**, and a white crosshair. It does not contain conventional Apply/Cancel widgets.

| Stage / method | Recovered behavior |
|---|---|
| `setVisible(true)` | Resets crosshair coordinates to 50/50, creates a `QProcess` if needed, connects start/finish/error/state/stdout/stderr callbacks, and runs `ts_calibrate hidegui`. An existing calibration process is terminated before starting another. |
| Process successfully starts | Closes Qt/Embedded mouse input with `QWSServer::closeMouse()`, allowing the calibration utility to handle raw input. |
| `onReadyReadStandardOutput()` | Parses `cursor:x=` and `cursor:y=` lines. Valid coordinates update the painted crosshair. |
| `Calibration success.` output | Sends core parameter `0x5022` in an event of type `0xc73f`, runs `sync`, reopens mouse input and hides the dialog. This identifies a success path; it does not prove calibration quality. |
| Failed process startup | Sends the same core notification parameter; subsequent full recovery policy belongs to the caller. |
| `onStarted`, `onFinished`, `onError`, `onStateChanged` | Process lifecycle/logging handlers. They must not be mistaken for separate user-facing error dialogs. |
| `mousePressEvent` | Empty handler in this binary; raw calibration is delegated to the utility rather than implemented by this Qt mouse callback. |

Calibration persistence/point solving resides in `ts_calibrate` and its input configuration. The exact sequence of target points, calibration coefficients, resulting file path and all failure recovery routes are outside this selected core export. This screen was not opened or run for documentation.

## Core: configuration-copy confirmation (`CopyFactoryConfigDialog`)

A core-owned modal confirmation contains a caller-supplied `label`, **OK** (`btnOk`) and **Cancel** (`btnCancel`). `setText(QString)` changes the prompt. The constructor initially focuses OK. The handlers dispatch the inherited acceptance and rejection virtual slots respectively; no file-copy logic resides in those two callbacks.

`Ui_CopyFactoryConfigDialog::setupUi` is its generated layout, with title `CopyFactoryConfigDlg`. It is distinct from the Settings Factory window's Export/Apply/Sync screen.

The selected caller, `MsnCoreApp::checkFactoryConfig(DiskDeviceType)`, scans detected storage partition paths for `msn_factory_configs/`. Candidate filenames include `IRKey.config`, `VirKey.config`, `FactoryConfig.ini`, `MsnProductInfo.ini`, `carplay_120x120.png` and `FangKong.config`. It offers a modal confirmation and connects a timer to `onAutoCopyConfigsTimer()`; the timer's interval/countdown policy has not been reconstructed here.

Acceptance locks reboot handling, remounts `/` writable, and processes configuration copies into system/profile paths. It removes corresponding `/data/msncfg/` overrides for some imported files; the CarPlay icon branch resolves a target from a command result with `/etc/icon_120x120.png` fallback. A separate `msnexport`-named branch sources an export script and reports an explicit invalid-config/update-failed message when that script fails. The handler counts copy successes/failures, displays a result dialog, syncs/remounts `/` read-only, unlocks reboot handling and requests reboot if the result dialog is accepted. This is an import/maintenance operation that can change both system defaults and override behavior. No import was exercised. Full wildcard/script provenance and every shell-failure recovery branch require separate validation before changing this workflow.

## Core: mode-switch placeholder (`ModeSwitchDialog`)

The recovered constructor creates a plain `QDialog`, object name/title `ModeSwitchDialog`, with initial designer dimensions 400×200. It does not create labels, buttons, a mode list or local slots; its `qt_metacall` forwards to the base class. It is a compiled placeholder/container, not evidence of a functioning user-selectable mode menu. Runtime instantiation and later population are unverified. A replacement UI should not invent controls from this class name.

## Packaged recorder: ownership and entry boundary

`libDVR.so` can load `msnprofile/budingdvr/libtvz.so.1` through its BuDing adapter. That recorder library contains a proprietary WceUI layer system hosted inside Qt, rather than ordinary Qt panels for every screen. Its UI code and resources are present locally even when the DVR hardware/profile is unavailable. The launcher app and current profile reachability are documented separately in [the application reference](APPLICATIONS.md).

`CApplicationWnd` hosts `CApplicationDlg`, participates in recorder command/mouse messages and can play the packaged snapshot sound. `CApplicationDlg` owns the preview, playback, tips and message-box layers. Its operations check recorder availability, TF/storage state and cooldown conditions before issuing hardware commands. A compiled button therefore does not guarantee an available operation on Box-P260.

The companion resource package is `tvz.pack`; `wceui.xm8` declares width 1024, height 600 and 32-bit pixels. These are packaged layout settings, not proof that this profile renders a selectable 1024×600 screen. The library references mounted resources under `/data/tvz/` and language resources `language/%s.ini` (including `zh_cn`, `zh_tw`, `en_us`). Their actual selected strings/layout require unpacking the proprietary package or running a compatible recorder session; resource IDs below are preserved as IDs, not claimed exact English labels.

## Recorder live preview, menu and quick controls

| Class / surface | Controls, states and confirmed implementation |
|---|---|
| `CPreviewLayer` | Live-preview container with `quick_panel`, `menu_panel`, `set_panel` and `flag` children. Routes About, Format TF, Menu, Settings and Playback actions. Menu toggles visibility; Settings opens `CSetPanel`; Playback asks the application to load its list before entering file-list UI. `OnMessage` includes the recorder's Go Home command. |
| `CMenuPanel` | Menu entries `playback`, `format`, `settings`; `UpdateMenuStatus()` responds to recorder state. Click hides the menu and forwards the chosen control to its command receiver. Hardware/profile determines whether actions can succeed. |
| `CQuickPanel` | Recording and locking selected-state indicators plus snapshot layer; forwards click actions to its receiver. `UpdateQuickPanelStatus()` refreshes device/record state. Names and dispatch do not prove exact icon placement or every enabled/disabled state without the package layout. |
| `CFlagLayer` | Display-only SOS/lock, voice, recording and TF status indicators. `UpdateStatus()` hides the layer if there is no camera, reflects recording/audio/SOS state, and chooses TF missing/error indicators. Timer methods support flashing recording feedback. |
| `CTipsLayer` | Transient text/tips layer with initialization/timer handling; supports notifications rather than a distinct settings menu. |
| `CKanImage` | Image/logo render layer; initializes its parent-dialog reference, disables horizontal/vertical movement and invokes logo-data loading. Rendering helper, not an independent image-settings screen. |

Application operations exposed through those controls include:

| Operation | Implemented path / limits |
|---|---|
| Start/stop recording | `StartRec`, `StartStopRec` → recorder commands; camera/storage/cooldown conditions apply. |
| Snapshot | `DoSnap` checks cooldown, TF and camera; issues `UiSnapshot`, shows a tip and optionally plays snapshot sound. |
| SOS/lock recording | `SosRec` checks availability, detects existing SOS state, starts recording if needed and issues `UiSosRecord`. This is a recorder file-protection path; it is not an emergency-call action. |
| Audio recording | `AudioOn`, `AudioOff`; Settings selection is described below. This is boolean recorder audio, not microphone gain and not CarPlay microphone control. |
| Format TF | Preview opens the generic confirmation layer (`format_tf` resource ID). On its accepted path, `FormatTf` checks TF/camera/cooldown, stops recording, pauses briefly and issues `UiFormatTF`; formatting/progress state is shown. This can erase recorder media. No format was executed. |
| About / system info | `OnBtnAbout` builds a generic message box from software-version, recorder-firmware and system-info resources. It queries firmware via `CMainDvr::GetFwVersion`; strings contain build `BD20190323_1`. This is recorder information, distinct from the core Version dialog. |

## Recorder Settings (`CSetPanel`)

The class recovers three actual settings rather than a generic unnamed settings entry:

| Control / resource ID | Behavior and save path |
|---|---|
| `record_voice` | Selected-state toggle for recording audio. Mouse interaction changes selection; a timer applies `AudioOn`/`AudioOff` and saves. `SaveConfig()` also reconciles audio selection against stored state. |
| `snap_beep` | Selected-state toggle for snapshot sound. `SaveConfig()` stores the selected boolean; `DoSnap()` consults it before playing snapshot sound. |
| `txt_wakeup_area` | Text control showing record length. Its click increments a four-value index, wrapping after 3, asks `SetRecLenInx`, and only updates/saves when the device accepts the request. Resource IDs are `txt_rec_1min`, `txt_rec_2min`, `txt_rec_3min`, `txt_rec_5min`. This establishes named durations; hardware timing is untested. |

`ShowSetPanel(true,…)` restores selected audio/beep flags and the duration label from current configuration. `ShowSetPanel(false, save)` kills its timer and saves only when that argument is nonzero, then hides. `OnTimer(1)` applies the audio state and saves. `DvrWriteConfig()` calls the recorder configuration writer with identifier `dvr`; `DvrReadConfig()` provides the corresponding load path. The selected UI code establishes writing and data fields but not a final filesystem filename/serialization contract. Do not substitute the launcher's or Settings plugin's `Setting.config` for this recorder store.

## Recorder file browser and playback

| Class / screen | Controls and behavior |
|---|---|
| `CPlayBackLayer` | Playback container holding `file_panel` and `play_panel`; loads video/image lists, enters/exits playback and returns to file-list UI. `goBack()` cancels pending file operations, drops the cooldown, requests recording resume and hides playback. That resume request is static evidence, not proof the camera resumes. |
| `CDvrFilePanel` | Video, image and locked-recording category controls; `list`, navigation info, Lock, Unlock, Delete, Return, Page Up and Page Down. Buttons gather selected files, show confirmation/tips and execute operations through application methods. Timers support processing selected files rather than promising immediate bulk completion. `CancelOperation()` interrupts the pending operation sequence. |
| `CDvrFileList` | Draws per-file image/lock icons, checkbox selection and timestamps. File families include `MOVI%04d.avi`, `LOCK%04d.avi`, `PICT%04d.jpg`. Clicking within the checkbox area updates selection; another list-item click enters playback. This is not a general-purpose host filesystem explorer. |
| `CPlayPanel` | File name, play/pause, Stop, Previous, Next, fast backward, fast forward and return/end-play-mode controls. At list boundaries it shows a beginning/end tip. Speed-state artwork names `fastx0`–`fastx2` and `slowx0`–`slowx2` exist; actual speed factors and cycle sequence are not established. |

`CDvrFilePanel` provides `OnBtnLock`, `OnBtnUnLock`, `OnBtnDelete`, `DoLock`, `DoUnLock`, `DoDelete` and next-selected-file lookup methods. Confirmation resource IDs include `will_lock`, `will_unlock`, `will_delete`, `select_nothing`; progress IDs include `locking_file`, `unlocking_file`, `deleting_file`. Exact language rendering remains in the resource pack. The application forwards `LockFile`, `UnLockFile`, `DelFile`, `PlayFile`, `LoadPlayBack`, `StopPlay`, `PlayPause`, `FastForward` and `FastBackward` to the recorder backend. File mutation, formats and playback were not tested.

## Recorder dialogs and UI framework boundary

`CAnyMsgBoxLayer` is the recorder's reusable confirmation/information layer. `MessageBox`, `ShowMsgBox`, `HideMsgBox`, `OnInitLayer`, `OnLMouseDown`, `OnKeyDown` and timer handling support text/resource IDs, icons and different visible button combinations. Application layer-data IDs distinguish format/about/file-operation responses. It is one generic dialog reused for many states, not a new class for each message.

`CWceUiDlg` supplies resource/style loading, modeless lifecycle, focus/tab traversal, window geometry, initialization notifications, dialog results and key dispatch. `CRealWidget` is the Qt bridge: mouse/touch/key/message/timer dispatch, invalidation/painting, modal hosting and lifecycle. These methods describe the framework boundary for a replacement. They are not extra user-visible screens. `CAreaLayer`, `CPassCmdLayer`, `CLightStatic`, `CxhIphone*` list controls and the many `CWceUi*` renderer/parser classes are generic layers/controls rather than independently documented app pages; their full implementations remain outside this screen-focused selection.

## Qualification limits

Operational unknowns include latent-dialog/recorder entry paths, exact packaged
layout/translations, hardware availability, recorded-file compatibility,
recorder configuration filename/encoding, calibration utility internals and
physical results.
