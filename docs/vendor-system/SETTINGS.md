# Settings, factory and engineering screen reference

This describes the unit's original firmware, as examined on one unit. It is kept
as research for reference. It does not describe OpenP2000, which contains no
vendor software.

Product profile: `Box-P260`, 800×480. This is the native Settings portion of the [screen reference](SCREENS.md). It describes both screens available on this profile and screens compiled into the shared Settings plugin for other products.

## Evidence and limits

The reference describes `libSetting.so`, its Qt resources, translations and
product configuration. Recovered types, call arguments and indirect calls can
remain provisional; this is not original buildable source.

Evidence labels used below:

- **Static confirmed:** explicit widget, translation, handler, setting key or backend call exists in the binary.
- **Profile dependent:** compiled capability whose visibility depends on product flags, runtime tags, hardware or plugin registration.
- **Observed:** the screen was opened when the original firmware ran in a simulator. Opening a screen does not establish hardware functionality.
- **Unknown:** numeric limits, units or behavior were not established; they are not filled in from assumptions.

The audio configuration uses `dsnoop` capture, with no `MicBoost` or
recovered software microphone-gain stage.

## Navigation and screen construction

`SettingWindow` owns the Settings screen, its left menu, the selected right-hand panel, user preferences, volume/display state and protocol handling. It creates panels lazily through `createSetPanel()`. Home and Back handling is explicit; the screen does not promise a browser-like nested history. Back from Echo Cancellation returned directly to Main in simulator navigation.

`getSetItemNameList()` constructs this built-in sequence, then inserts additional plugin-provided panels:

| Built-in panel key | Display purpose | Inclusion rule recovered from code |
|---|---|---|
| `Common` | General settings | Always included. |
| `AudioSender` | FM/Bluetooth audio transmitter | `EnableFMTransmiter == 1` or runtime tag `0x1000f != 0`. |
| `Display` | Backlight/display image | Backlight enabled for a non-box product, or `EnableDisplayColor == 1`. |
| `Sound` | EQ and sound field | Runtime sound-support tag `0x10009 != 0`. |
| `DateTime` | Clock/date | Non-box product, or `EnableDateTime == 1`; flag fallback is 0. |
| `Language` | UI language | `EnableLanguage == 1`; fallback 1. |
| `Wallpaper` | Background selection | `EnableWallpaper == 1`; fallback true for non-box, false for box. |
| `SysInfo` | Versions and maintenance | Always included. |

**Observed stock tabs:** General, Car, Display, Language, System. `Car` is a plugin-supplied panel and is documented in the application atlas rather than assigned to a nonexistent `libSetting.so` built-in class. A compiled Sound/Wallpaper/DateTime screen is not evidence that this profile exposes it.

## Call Quality panel

The vendor's `SettingWindow::attachItem` mechanism lets extra panels be added
to the Settings sidebar between Car Setting and Display. A retired experiment
used it to add a call-quality page; the original firmware has no such panel.

## General (`SetCommonPanel`)

| Control | UI object / handler | Effect and persistence | Current-profile caveat |
|---|---|---|---|
| Volume | `sliderVolume`, `txtVolume`; `on_sliderVolume_valueChanged(int)` | Calls Settings volume control and maintains the `Volume` user setting. | A numeric logical level, not an established dB gain. |
| Navigation Volume | `sliderVolumeNavi`, `txtVolumeNavi`; `on_sliderVolumeNavi_valueChanged(int)` | Controls the navigation audio channel through Settings/backend interfaces. | Visibility is product dependent. |
| Mute | `chkMute`; `on_chkMute_clicked(bool)` | Toggles mute through Settings. `Mute` is reset false during first initialization. | `EnableSettingMute` fallback 1; constructor changes visibility by product type. |
| Beep | `chkBeep`; `on_chkBeep_clicked(bool)` | Changes UI/key beep; `Beep` setting and backend tag. | Box products do not initialize beep by the same non-box path. |
| Adjust the volume at speed | `chkVolumeAdjust`; `on_chkVolumeAdjust_clicked(bool)` | Enables `VolumeWithSpeed`; speed thresholds/table are factory configuration. | Hidden unless `EnableVolumeWithSpeed` is nonzero, fallback 0. No physical speed input verified. |
| Prohibit video when driving | `chkHandBreakVideo`; `on_chkHandBreakVideo_clicked(bool)` | Controls `HandBreakVideo` policy via backend tag `0x11007`. | Box first initialization explicitly sets this backend tag false. |
| Auto start phone link app | `chkAutoLinkApp`; `on_chkAutoLinkApp_clicked(bool)` | Saves `AutoStartCarLink`. | Hidden if all phone link types and `EnableECLink` are zero. Code reads spelling `IphoneLinkType`; profile file uses `IPhoneLinkType`. Preserve exact spelling when investigating lookup rules. |

Volume first-initialization code reads factory `Volume`, fallback 30 on one sound path and 20 on another, then caps the initialized factory value at 32. This does not establish every visible slider range. Non-box startup can cap a saved volume using `VolumeMaxSave`, fallback 20. Speed-volume factory fallbacks are `SpeedVolumeStart=50`, `SpeedVolumeStep=10`, `SpeedVolumeValues="10,11,12,13,14,14"`; speed units are not established here.

## Display (`SetDisplayPanel`)

Two views share one panel, switched by `chkTabSel` / `on_chkTabSel_clicked()`. Styling uses separate backlight and display icons.

| View | Controls | Function |
|---|---|---|
| Backlight | `sliderDayBackLight`, `sliderNightBackLight` | Adjust day/night backlight through Settings and save `DayBackLight` / `NightBackLight`. |
| Backlight | `chkAutoBacklight` | Saves `AutoBacklight`; automatic state is also published as runtime tag `0x11019`. |
| Display colour | `sliderBrightness`, `sliderContrast`, `sliderSaturation` | Adjust image parameters through `setBrightness`, `setContrast`, `setSaturation` and save their named keys. |
| Display colour | `btnDisplayDefault` | Restores image defaults through Settings; this is not a full factory reset. |

Visibility flags: `EnableDisplayColor`, `ForceAutoBacklight`, `HideNightBackLight`, `EnableBackLight`. Hardware backlight handling also uses `BackLightType`, `BackLightMin`, `BackLightMax`, `BackLightClose`, `BackLightCloseType`, `ReversingDayBackLight`, and `ReversingNightBackLight`. A PWM path is compiled as `/sys/devices/platform/pwm-backlight/backlight/pwm-backlight/brightness`. `initBackLightValue()` factory fallbacks are min 55, max 0 and closed 60; these are backend calibration numbers, not a reliable user-facing percentage range. Day/night defaults elsewhere are 100/30. Panel constructors can further restrict visibility.

The generated Qt code calls slider min/max setters, but Ghidra has not preserved all arguments with reliable types. Do not quote guessed 0–100 or dB limits as a recovered contract.

## Language (`SetLanguagePanel`)

A selectable list (`listView`) marks the current language with `:/images/xuanzhong.png`. `on_listView_clicked(QModelIndex)` updates the application language. It has no separate Apply button in the recovered class. `Language` is the associated configuration key; profile value is 4096. The numeric language-ID mapping is not established by this document.

The profile includes 18 translation assets: Arabic, Brazilian Portuguese, Danish, Dutch, English, French, German, Hebrew, Italian, Japanese, Korean, Portuguese, Russian, Spanish, Turkish, simplified Chinese, simplified Chinese Xinri variant, and traditional Chinese. Installed files do not prove that every language is offered on this product. An empty translation falls back to the source string rather than indicating a missing feature.

## System (`SetSysInfoPanel`)

Read-only version fields: Software (`txtAppVersion`), Hardware (`txtHardVersion`), System (`txtSystem`), Bluetooth (`txtBlueTooth`), MCU (`txtMCUVersion`), CAN (`txtCanVersion`). The class reads hardware/product information and temporary version files including `/tmp/can_version` and `/tmp/bluetooth_version`. Missing hardware replies can leave fields empty in simulation.

| Action | Handler | Result |
|---|---|---|
| Factory reset | `on_btnFactoryReset_clicked()` → `SettingWindow::onRestoryFactorySettings()` | Confirmation text: “Restore the system to factory settings?” Accepted branch sends the reset event, optionally resets SWC base voltage, runs `fw_setenv factory_reset 1`, then requests reboot. This action changes persistent state; it was not executed for documentation. |
| Factory Mode | `on_btnFactoryMode_clicked()` | Opens `FactoryWindow`. `EnableFactory` governs availability. |
| SWC Learning | `on_btnFkLearn_clicked()` | Opens `FKLearnWindow` for steering-wheel control learning. `EnableFKLearn` governs availability. |
| Fault query | `btnGuZhangChaXun`, `on_btnGuZhangChaXun_clicked()` | Compiled diagnostic action; availability and vehicle behavior remain profile/backend dependent. |

## Factory Mode, Advanced setting and password keypad (`FactoryWindow`)

A single window contains `tabPassword`, `tabFunction` and `tabAdminFunction`. Numeric keys 0–9, Backspace, Clear and OK operate the password label; `onPressKey(QString)` limits it to eight characters. `on_btnOk_clicked()` compares the entered value with:

- Configured `FactoryPassword`, which has a compiled default (value not reproduced here).
- A second compiled comparison value (not reproduced here).
- Configured `FactoryAdminPassword`, whose fallback is **empty**; it is considered only when nonempty.

This distinction matters: the second value is a compiled constant, not the fallback assigned to the `FactoryAdminPassword` key. Neither password key is present in this profile file. The live session opened ordinary Factory Mode directly; that observation does not negate the compiled password gate for other entry routes or state.

`AdminSetItems` routes actions into the advanced/admin view based on each button’s numeric `statusTip`. Current profile: `"3,4,5,6,7,9"`; compiled fallback differs: `"3,4,5,6,9,13,15"`.

| ID | Button / label | Handler and destination | Placement on current profile |
|---|---|---|---|
| 1 | `btnVirKeyLearn` / VirKey Learn | Opens `VKLearnWindow` in virtual-key mode. | Main, but box/hardware conditions can remove it. |
| 2 | `btnIRKeyLearn` / IR Key Learning | Opens `VKLearnWindow` in IR mode (`0x133`). | Main if `EnableIRKey`; fallback 0 removes it. |
| 3 | `btnPanelKeyLearn` / Panel Key Learning | Opens `FKLearnWindow` in panel-learning mode. | Advanced; explicitly removed for box products. |
| 4 | `btnBootLogo` / Boot Logo | Opens `BootlogoWindow`. | Advanced; `EnableBootLogo` and resource conditions also apply. |
| 5 | `btnFuncSetting` / Factory setting | `FactorySettingWindow`, mode `0x12f`. | Advanced. |
| 6 | `btnLCDTest` / LCD Test | Starts external `LCDTest -qws` process; `onLCDTestFinished()` handles completion. | Advanced. |
| 7 | `btnCalibration` / Touch calibration | Requests touchscreen calibration. | Advanced; driver/debug-file gated. |
| 8 | `btnAEC` / Echo Cancellation | Opens `EchoCancellationWindow`. | Main; observed. |
| 9 | `btnScreenShot` / Screenshot | Opens `ScreenShotDialog`. | Advanced. |
| 10 | `btnAdminSetting` / Advanced setting | Switches to the appropriate FactoryWindow tab. | Main; observed. |
| 11 | `btnPhoneLinkSetting` / Phone Link setting | `FactorySettingWindow`, mode `0x134`. | Main; observed. |
| 12 | `btnReboot` / Reboot | Calls `SettingWindow::onReboot()`. | Main; observed, not executed. |
| 13 | `btnProtocolCapture` / Protocol Capture | Opens `ProtocolCaptureWindow`. | Main; observed. |
| — | `btnCameraType` / Reversing Camera mode | Opens a camera-mode option list. | Main; observed. No explicit numeric statusTip assignment recovered for this button. |
| 15 | `btnMCUSetup` / MCU Setup | Opens `MCUSettingWindow`. | Main; observed. |

A CAN configuration handler also exists: `on_btnCanBusSetting_clicked()` opens `FactorySettingWindow` mode `0x135`. No matching built-in button was recovered from the generated `Ui_FactoryWindow` layout, so this is a latent callable route, not a verified visible menu item.

## Echo Cancellation (`EchoCancellationWindow`)

Observed screen: automatic echo-delay correction instructions, input-level progress meter and **Start** button. Instructions request a quiet car and sufficient playback volume. The native worker/result path was exercised in simulation and reported failure without audio hardware; successful physical calibration remains unverified.

Recovered sequence:

1. Start coordinates record/play worker threads and a loading dialog.
2. `startRecord()` opens ALSA `default` for capture, requests 16 kHz mono samples and records a short amplitude/time series.
3. `startPlay()` uses packaged `:/1K.pcm` test audio and ALSA `plug:softvol` playback.
4. `calcEchoDelay(float&,int&)` analyzes timing; completion reports accuracy and asks whether to modify echo delay, or displays an analysis-failed message.
5. The accepted result saves **`AECDelay`** into a factory configuration override under `/data/msncfg/FactoryConfig.ini`.

The recovered calculation accepts accuracy of at least 95%, converts timing
to milliseconds and rounds upward to a 50 ms multiple. The vendor confirmation
instructs a reboot before testing. `MsnFirstInit` reads `AECDelay` with a 150 ms
fallback and exports it to `/tmp/msnfirstexport`, which startup sources after
the initial `/etc/profile` value of 50 ms. The saved value replaces that
initial default; it is not added to it. CarPlay playback pads its echo-reference
FIFO in complete periods (normally 20 ms with software AEC), rounding down:
150 ms becomes 140 ms of FIFO padding. The optional audio profile preserves
this calibration and buffering contract. A correct delay must be measured
for the installed car/audio path.

**Microphone clarification:** `micVolumeChange(int)` is a Qt **signal**, implemented by `QMetaObject::activate`. `startRecord()` computes signal amplitude and emits it; `onLoadUiSkin()` connects it to the progress bar’s `setValue(int)`. It is **not a microphone-gain setter**. The screen contains no recovered gain slider. The active audio configuration captures through `dsnoop` without a `MicBoost` control or recovered software microphone-gain stage.

## Factory setting / Phone Link setting / CAN setting (`FactorySettingWindow`)

This reusable window is a two-column table with an option-list dialog, boolean fields, Apply, Export and Sync controls. It reads/writes separate `MsnProductInfo.ini` and `FactoryConfig.ini` overrides under `/data/msncfg/`. `DisableFactorySetItems` hides numeric selectable rows in factory mode. Current disabled IDs `1,2,3,4,5,6` correspond to CAN, Sound, Radio, Bluetooth, TV and DVR selectors.

| Selector ID | Key / label | Function and supported-choice evidence |
|---|---|---|
| 0 | `McuType` / Mcu Type | Select MCU adapter family; many vendor backends exist, including `msn_box`, LanMo, BenzBox and others. `DisableSetMCUType` can disable this selector. |
| 1 | `CanType` / Can Type | Select CAN adapter; supported families include Raise, XinHang, XinRi and vehicle-specific variants. Can expose `CanSubType` model choice. |
| 2 | `SoundType` / Sound Type | Select sound hardware family; compiled examples include PPDL, PT2312, BD37033, PT2313. |
| 3 | `RadioType` / Radio Type | Select tuner hardware; compiled examples SI4730, ST7708/variants, ST7786, QN8035, ST7703. |
| 4 | `BlueToothType` / BlueTooth Type | Select Bluetooth backend; examples SD-851, SD-RDA5876, SD-968, BW-121/122, SD-8822. |
| 5 | `TVType` / TV Type | Select TV backend; values are profile/hardware dependent. |
| 6 | `DVRType` / DVR Type | Select recorder backend; examples include BuDing. |
| 7 | `WLANType` / WLAN Type | Select Wi-Fi module family; rtl8189fs, rtl8821cs, rtl8811cu, rtl8821cu, rtl8822cs strings are compiled. |
| `0x201` | `RadioArea` / Radio Area | Regional radio table; compiled choices include Europe/OIRT, China, Americas, Australia and others. |
| `0x202` | `Language` / Default Language | Factory default language, separate from current user language selection. |
| `0x203` | `AndroidLinkType` / Android Link Type | USB Android Auto, wireless Android Auto, combined USB/wireless; CarLife modes and Huawei HiCar(Test) also compiled. |
| `0x204` | `IPhoneLinkType` / IPhone Link Type | USB CarPlay, Wireless CarPlay, USB & Wireless CarPlay. |
| `0x205` | `MirroringLinkType` / Mirroring Link Type | USB Mirroring / Wireless Mirroring. |
| `0x206` | `AECDelay` / AEC Delay | Milliseconds; recovered choices 0–1500 in 50 ms steps. Reboot before testing the saved value; playback further quantizes reference padding to complete audio periods. |
| `0x207` | `ScreenRatio` / Scree Aspect Ratio | 16:9 / 16:10 strings compiled. Keep original label typo when matching resources. |

Additional boolean rows are constructed in `initListViewItemDataList()`. `onRestoryConfigs()` reloads the INI configuration used by the table:

| Key | UI label / purpose | Recovered default when evident |
|---|---|---|
| `AndroidAutoUseTS` | Android auto use touch | 1. |
| `RightHandCarDriver` | Right hand car driver | 0. |
| `DrivingRadar` | Driving radar | 0. |
| `DoorPrompt` | Door prompt | 0. |
| `EnableRightView` | Enable Right view | 0. |
| `EnableAvin` | Enable AV in | Profile file 1; table appearance is product dependent. |
| `EnableFactory` | Enable factory mode | Affects maintenance entry. |
| `EnableFKLearn` | Enable SWC Learning | Affects key-learning entry. |
| `EnableAircondition` | Enable Aircondition display | Requires supported vehicle backend. |
| `DisablePhoneLinkAudio` | Disable phone link audio | Alters phone-link audio policy. |

Factory selection is not a promise that the corresponding hardware is installed.

**Apply** writes configuration and reports “Successful change, effective after restart!” **Export** writes the `msn_factory_configs/` folder to detected SD/USB storage and reports missing-media/create/copy errors. **Sync** presents a confirmation explaining that the synchronized configuration cannot be restored to the old factory configuration, remounts `/` writable, copies factory configuration into the system, then syncs/remounts read-only. This is distinct from Apply and from Factory reset; Sync was not executed.

## Steering-wheel and panel key learning (`FKLearnWindow`)

The same class handles SWC, panel keys and CAN key maps. The screen asks the user to choose an action, press the corresponding physical key and, depending on mode, hold it to complete learning. It displays voltage/resistance data and success feedback. Controls include **High**, **Low**, **Clear**, **Apply** and action buttons.

Available target actions recovered from objects/handlers: Enter, Back, Home, Mode, Call, Hang Up, Mute, Volume Up, Volume Down, Play/Pause, Previous, Next, Left, Right, Up, Down, Microphone, combined Mute/Power, backlight Power, Bluetooth, Settings, Radio/Band, Media and Phone. The microphone action is an input mapping, not microphone gain.

| Element | Function |
|---|---|
| Target button (`btnFK…`, `btnBluetooth`, `btnSetting`, `btnRadio`, `btnMedia`, `btnPhone`) | Selects the logical action to learn. `setCurLearnKey()` tracks it. |
| Voltage display (`txtKeyVoltage`) | Shows sampled key voltages; `getAVGValue()`, `compareADValue()` and `onRecvKeyDatas()` support sampling. |
| `chkHight` / `chkLow` | Select resistance/voltage learning mode. Original object typo is `chkHight`. |
| Clear | Clears learned keys; class has both `clearCurLearnKey()` and `clearAllKeys()`. |
| Apply | Saves the learned mapping through the mode-specific save function. |

Persistence includes `FangKong.config`, `CanBusKey.config`, `KeyMaps-16`, `KeyMaps-21`, `KeyMaps-26`, `KeyMaps-27`, `ResistanceValue`, `LanMo-SWC-Maps`, and `CanBusKeyMaps-%1`, plus some factory overrides. These are backend-specific map formats, not general UI menu settings. Physical learning has not been validated in simulation.

## Virtual and IR key learning (`VKLearnWindow`)

A shared window operates in virtual-key or IR mode, selected by its app ID. It includes the same navigation/playback/volume/call target actions plus MAP, BAND and Day/Night. `txtPosition` and `X:%1 Y:%2` show coordinate learning feedback in virtual mode; IR mode receives and maps IR codes. Clear resets mappings; Apply saves them. `onTimeout()` participates in learning capture. Persistent files are `VirKey.config` and `IRKey.config` under the user configuration directory. Hardware availability and `EnableIRKey` gate exposure; these are latent on the current profile unless explicitly enabled.

## Reversing Camera mode option list

Factory action `on_btnCameraType_clicked()` always begins with **Auto**, **CVBS-PAL**, **CVBS-NTSC**, **AHD 720P 25FPS** and **AHD 720P 30FPS**, then optionally appends **AHD 1080P 25FPS / 30FPS**. The selected list index is the value written to the camera mode setting, so Auto is index 0. Availability depends on `EnableAHD1080P` and driver-reported `support_max_resolution`. Selection reads/writes `carback_camera_mode` with `fw_printenv` / `fw_setenv` and sends `camera_mode` to `/sys/devices/platform/i2c-gpio.1/i2c-1/1-002c/dvr`. The UI is observable in the simulator; camera formats require hardware verification.

## MCU Setup (`MCUSettingWindow`)

An engineering bitfield editor exposes `chkA0`–`chkA7`, `chkB0`–`chkB7`, `chkC0`–`chkC7`, `chkD7`, slider `sliderD0`, and value display `txtD6`, together with bank objects `chkA`, `chkB`, `chkC`, `chkD`. `on_chkButton_clicked(bool)`, `on_sliderD0_valueChanged(int)`, `onSyncDatasTimeout()` and `syncDatas()` assemble, persist and transmit data bytes. Persistence uses `mcusetup.ini`, fields `DataA`–`DataD`; factory seeds `MCUSetupDataA`–`MCUSetupDataD` exist. A radar-visibility code path is compiled.

No reliable semantic labels for every bit have been recovered. These controls are opaque MCU settings, not documented user preferences. Preserve their exact values until the MCU protocol mapping is established.

## Protocol Capture (`ProtocolCaptureWindow`)

Two sources: **MCU** (`radioMCUBtn`) and **CanBus** (`radioCanBusBtn`), enabled according to backend availability. **Start Capture / Stop Capture** toggles reception/display. **Start Record / Stop Record** toggles file logging. The list shows timestamped RX/TX hex data, and maintains a bounded recent list (code trims once row count exceeds 100). `onCaptureDatas()` handles events `400/0x190` and `401/0x191`; event subtypes distinguish RX/TX. Recording writes `protocol_capture/protocol_capture.log` beneath detected storage and reports create failure. Inspecting the window does not transmit a custom vehicle command. Recording and full source behavior remain hardware/storage dependent.

## Boot Logo (`BootlogoWindow`)

A list-based image selector. `on_listView_clicked()` / `onSelected()` select a logo, prepare `/tmp/bootlogo.jpg`, adjust image dimensions and invoke the compiled `changelogo` mechanism. Success/failure messages are explicit. The selection source uses the profile `bootlogo` directory. `EnableBootLogo` and product conditions gate visibility. This changes the startup image, not the home-screen wallpaper. No logo write was executed for documentation.

## Screenshot (`ScreenShotDialog`)

Transparent dialog with **Screenshot** (`btnScreenshot`) and **Close** (`btnClose`). The capture action saves a JPEG under `msn_screenshot/` on detected media; generated filename pattern includes `%1%2.jpg`. It reports save success/failure. Close dismisses the dialog. This is the firmware capture utility, separate from host simulator framebuffer capture.

## Touch calibration and LCD test

Touch calibration is an action rather than a recovered dedicated Settings class. FactoryWindow reads `/sys/class/input/input0/name`, checks `ark1680-ts`, and also recognizes `/data/touch_calibration_debug` to decide exposure. The executable/input backend supplies the calibration UI. Its complete sequence is not reconstructed here and was not started.

LCD Test is an external `LCDTest -qws` process controlled by FactoryWindow. The Settings library has launch, finished, terminate and kill paths. Test patterns and external utility controls are outside the recovered Settings class and were not exercised.

## Date/Time (`SetDateTimePanel`; latent on current box profile by default)

Controls: current-date label `txtCurDateTime`; Year, Month, Day, Hour, Minute scroll lists; `chk12HourClock`; `chkSyncNetworkTime`; OK. Separate handlers update each list and manage scroll animation. Code validates month lengths and leap years. Network synchronization disables manual editing; OK applies the selected date/time. Format strings are `yyyy-MM-dd h:mm:ss ap` and `yyyy-MM-dd HH:mm:ss`. User keys are `12HourClock` and `SyncNetWorkTime` (exact spelling); network sync fallback is true. Numerical year boundaries were not reliably recovered.

## Wallpaper (`SetWallpaper`; latent on current box profile by default)

A thumbnail list (`listView`) loads profile wallpaper directories and selects on click. `onFirstEventShow()` loads/resizes items, `on_listView_clicked()` saves `Wallpaper` and applies the image through Settings. Compiled paths include `/msnprofile/wallpaper`, `thumb/`, `wallpaper.jpg`, and resolution-specific `400x240` / `1280x720` branches. The installed resource set does not prove each resolution is selectable. This affects application background, not the boot logo.

## Sound (`SetSoundPanel`; hardware-tag gated)

Two views: EQ and sound field, switched by `chkTabSel`.

| View/control | Function |
|---|---|
| EQ presets | Original, Classical, Jazz, Pop, Vocal, Rock, Scene, User; corresponding `on_btn…_clicked()` handlers. |
| Dynamic EQ sliders | `EQSlider-%1`, labels `labEQSliderVal-%1`; `onEQSliderValueChange(int)` changes a band and user EQ state. Number and supported range depend on `EQCount`, backend limits and `MaxSoundValue.config`. |
| EQ page selectors | `btnEQPageSel%1`, `onEQPageChange(bool)`; support more bands than one page can show. |
| Frequency button | `txtFreqValue-%1`, `onFreqBtnClicked(bool)`; opens `EQFreqSetDialog` when `EnableFreqSet` permits. |
| Subwoofer | Dynamic `SubWooferSlider`; `onSubWooferSliderValueChange(int)`. Backend support required. |
| Sound field | Position image and directional controls; Driver, Front, Back, Reset presets, `onSyncSoundField()` and `onUpdateSoundFieldImgPos()`. `EnableSoundField` gates the view. |

Keys include `EQMode`, `EQValues`, `UserEQ`, `EQPreset%1`, `EQFreqList`, `EQQValueList`, `SoundField`, `Subwoofer`, `Loudness`, `RearSpeaker` and backend `Code`. Compiled default frequency text includes `70,95,150,200,375,600,800,1000,1200,1500,2000,3200,4400,6000,8000,14000`; this is not evidence all 16 bands appear on Box-P260. Some Loudness/RearSpeaker values are backend state without a corresponding checkbox in this recovered screen.

### EQ frequency/Q dialog (`EQFreqSetDialog`)

Controls: `sliderFreq`, `sliderQValue`, `txtFreq`, `txtQValue`, OK, Cancel. Frequency is displayed in Hz (`%1Hz`). Q is displayed as a decimal, with example initial designer text `2.51`. The constructor receives `FreqSetValues` defining band parameters; handlers emit `freqAndQValueChange(FreqSetValues)`. Confirm/cancel paths exist. Full numeric min/max and final cancellation semantics are not asserted because the recovered call arguments are incomplete.

## Radio region (`SetFMZonePanel`; latent on current profile)

`SettingWindow::createSetPanel()` recognizes panel key **`Radio`** and constructs this region picker. `getSetItemNameList()` does not add it to the current built-in menu sequence; current Box-P260 navigation does not establish a reachable tab. Its generated layout is `Ui_SetFMZonePanel`.

| Control / field | Object | Function |
|---|---|---|
| Previous region | `btnLeft`; `on_btnLeft_clicked()` | Decrements the selected index; wraps from 0 to 3. |
| Next region | `btnRight`; `on_btnRight_clicked()` | Increments the selected index; wraps from 3 to 0. |
| Region name | `fmArea` | Displays OIRT, EU, JP or US. |
| Region illustration | `imageArea` | Shows the corresponding OIRT/Europe/Japan/America graphic. |
| Region explanation | `fmAreaTips` | Displays the translated country/area description. |

The four choices are ordered **OIRT → EU → JP → US**. English source descriptions are “Russia, Mongolia, North Korea”; “The European, Chinese, Korea, Philippines, Thailand, Goa Saipan”; “Japan”; and “America”. These are the firmware labels; geographic wording is preserved rather than corrected.

The constructor reads factory **`FMLocation`** in the **`Radio`** group with fallback **2**, then reads the current user value through `SettingWindow::getSettingValue()`. Stored values are **1–4**, converted to internal indexes **0–3** by subtracting one; a negative resulting index falls back to internal index 1 (EU). Each arrow immediately updates the illustration/text, saves `FMLocation` as selected index plus one, and posts `MsnEvent(8,6,0xc73f)` with parameter `0x5007` to notify the backend. There is no separate Apply control in this panel. Physical tuner-band behavior has not been verified.

This radio-reception region setting is separate from the Audio Sender FM transmission frequency and from the factory `RadioArea` selector.

## Audio Sender (`AudioSenderPanel`; transmitter-support gated)

Two hardware-dependent subpanels:

| Panel | Controls | Function / persistence |
|---|---|---|
| FM Sender | `chkTransmit`, `btnPre`, frequency label, `btnNext` | Enables FM transmission and changes frequency. Keys `EnableTransmiter`, `FMTransmiterFreq`; factory `EnableFMTransmiter`. Compiled driver functions include QN8027 register/tuning routines. The displayed frequency is MHz; exact tuning bounds are not established here. |
| Bluetooth audio sender | `chkTransmit_bt`, `txtDevName`, `txtAudioReceiver`, `txtConnectDevName`, `btnNewDevice`, dynamic disconnect button | Enables outgoing audio, scans for receivers, displays connected name/address, connects/disconnects. Persistent remembered target `BTAudioReciverDev` and enable key `EnableBTTransmiter` retain original spelling. |

The discovery subdialog presents devices plus **Discover**; receiver updates arrive from `scanedDevListUpdate(QStringList)`, `audioDevConnected(QString,QString)`, `audioDevDisconnect()`. Connection, flash and debounce timers manage state. Availability requires the transmitter plugin and hardware; it is distinct from a phone connecting to the box Bluetooth service.

## Volume overlays and screen lock

`VolumeOverlay`: mute icon, Volume Down, slider, value label, Volume Up. These call Settings volume/mute operations. `CarVolumeOverlay`: compact progress presentation with icons for default, navigation, microphone, call and media volume; per-icon existence alone does not prove a user-accessible microphone-gain control. `VolumeOverlayType` selects overlay behavior; fallback is derived from box-product status.

`LockScreenDialog` is a singleton black overlay: `instance()` applies `background:#000;`, sizes it to the application window, sets focus/window flags, and `setVisible(true)` raises and activates it. Its overridden `back()` is a no-op. A pointer/touch press invokes `mousePressEvent()`, which synchronously sends `MsnEvent(8,1,0xc73f)` with parameter `0x5005` to the application; this is the backend screen/backlight request rather than a PIN/password UI. The handler contains no swipe, long-press or other gesture discrimination. Actual display/backlight wake behavior still needs runtime/hardware verification.

## Product-file settings: exact observed values

These are configuration entries, not a claim of one visible control per key. Literal spellings and values are preserved.

### `msnprofile/MsnProductInfo.ini`

| Section | Key | Value | Meaning established here |
|---|---|---|---|
| General | ProductId | Box-P260 | Product identity. |
| General | ResourceName | Box-P260 | UI resource profile. |
| General | ProductType | 2 | Product-family selector; code uses box/non-box branches. |
| General | ScreenType | 1 | Screen backend selector; enum details not established. |
| General | ResolutionType | 1 | Resolution selector; mapping not established solely from this file. |
| General | McuType | 16 | MCU backend selection. |
| General | BlueToothType | 5 | Bluetooth backend selection. |
| General | RadioType | 0 | Radio backend selection. |
| General | CanType | 0 | CAN backend selection. |
| General | SoundType | 0 | Sound backend selection. |

### `msnprofile/FactoryConfig.ini`

| Section | Key | Value | Role |
|---|---|---|---|
| root | AutoStartCarLink | 1 | Phone-link automatic startup default. |
| root | AutoStartMedia | 1 | Media startup default; consumer outside Settings may implement it. |
| root | EnableAvin | 1 | AV input feature availability. |
| root | IPhoneLinkType | 2 | iPhone-link selection. |
| root | AndroidLinkTpye | 3 | Exact source spelling contains `Tpye`; code elsewhere reads `AndroidLinkType`. Do not silently normalize it. |
| root | MirroringLinkType | 2 | Mirroring selection. |
| root | Language | 4096 | Default language ID. |
| root | DisableFactorySetItems | `1,2,3,4,5,6` | Hides selected factory selector IDs. |
| root | AdminSetItems | `3,4,5,6,7,9` | Routes selected engineering actions to advanced view. |
| root | SettingItemTypes | `0x83,0x8A,0x84,0x87,0x93,0x94` | Vehicle plugin settings list; see Car reference. |
| root | CarSetDefValue | `0x83=1`, `0x93=1`, `0x94=1` | Vehicle plugin defaults for these item IDs. |
| root | MCUUpdateName | NSX2000App.bin | MCU update filename; update handling belongs to core/updater. |
| root | EnableBackToCar | 0 | Original-car return feature configuration; core/plugin handled. |
| root | EnableDVRView | 0 | DVR-view feature configuration. |
| BlueTooth | DeviceName | Car_Audio | Bluetooth advertisement/device name default. |
| BlueTooth | PairCode | four-digit default | Bluetooth pairing code default; distinct from factory passwords. |
| BlueTooth | AutoConnect | 1 | Bluetooth automatic connection default. |

### Additional factory keys referenced by Settings

These keys are read in code even when absent from the above files. Most control conditional visibility or initialize backend values; they are not all on-screen settings.

| Group | Keys |
|---|---|
| Screen availability | `EnableBackLight`, `EnableDisplayColor`, `EnableDateTime`, `EnableLanguage`, `EnableWallpaper`, `EnableSoundField`, `EnableFMTransmiter` |
| General control availability | `EnableSettingMute`, `EnableVolumeWithSpeed`, `EnableECLink`, `EnableBeep`, `EnableSWCSwitchHardware` |
| Backlight policy/calibration | `ForceAutoBacklight`, `HideNightBackLight`, `AutoBacklight`, `NightBackLight`, `BackLightType`, `BackLightMin`, `BackLightMax`, `BackLightClose`, `BackLightCloseType`, `ReversingDayBackLight`, `ReversingNightBackLight` |
| Audio defaults/policy | `Volume`, `VolumeMaxSave`, `VolumeWithSpeed`, `ReversingVolumeCut`, `SpeedVolumeStart`, `SpeedVolumeStep`, `SpeedVolumeValues`, `RearSpeaker`, `EQFreqList`, `EnableFreqSet`, `VolumeOverlayType` |
| Engineering availability | `EnableFactory`, `EnableFKLearn`, `EnableIRKey`, `EnableBootLogo`, `EnableAHD1080P`, `DisableSetMCUType`, `FactoryPassword`, `FactoryAdminPassword` |
| MCU seed values | `MCUSetupDataA`, `MCUSetupDataB`, `MCUSetupDataC`, `MCUSetupDataD` |
| Legacy/radio linkage | `FMLocation` (group Radio), `IphoneLinkType`, `AndroidLinkType` |

## Persistence and action boundaries

| Store/mechanism | Used for |
|---|---|
| `Setting.config` through Settings/MsnIniConfig | Volume/mute, backlight/display preferences, EQ/sound state, wallpaper, time format/sync, transmitter state and other user settings. Actual save-directory resolution belongs to the common configuration framework. |
| `/data/msncfg/FactoryConfig.ini` | Factory overrides, AEC delay, profile behavior and some learning settings. |
| `/data/msncfg/MsnProductInfo.ini` | Product/backend overrides. |
| `FangKong.config`, `CanBusKey.config`, `VirKey.config`, `IRKey.config` | Key-learning maps. |
| `mcusetup.ini` | MCU engineering byte values. |
| Boot environment | `factory_reset`, `carback_camera_mode`. |
| Temporary files and sysfs | Hardware discovery/version state, touch driver, PWM backlight and camera commands. |
| SD/USB export directories | Factory configuration export, protocol log, firmware screenshot output. |

Factory reset, Apply, Sync, Reboot, boot-logo write, camera mode selection and key-learning Apply have different persistence effects. Opening a screen does not execute those actions.

## Remaining limits

Exact numerical slider ranges where imported signatures lost arguments, every
MCU bit meaning, platform utility internals and physical audio/vehicle effects
remain unverified. Dynamic plugin panels are documented in the companion
references. Compiled controls are not a promise of current-profile reachability.
