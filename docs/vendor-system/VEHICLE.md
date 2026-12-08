# Vehicle and MCU screen reference

This describes the unit's original firmware, as examined on one unit. It is kept
as research for reference. It does not describe OpenP2000, which contains no
vendor software.

This supplements the [screen atlas](SCREENS.md), [Settings reference](SETTINGS.md), and [application reference](APPLICATIONS.md). Vehicle integration contributes screens through `libMcuCenter.so` and `libCanBus.so`; these are not all separate launcher application plugins.

**Evidence:** the six-row Car Setting panel and its reverse-camera popup were observed when the original firmware ran in a simulator. The other windows below are present in the binaries but are **latent product-specific implementations**: their existence does not show they are enabled or usable on the P260. Simulator runs do not qualify physical MCU/CAN effects. Generated C is decompiler pseudocode with provisional types and calling conventions.

## Current Car Setting panel

**Access:** Settings → Car Setting. Home and Back use the surrounding Settings window. Each of the six rows opens a choice list; choosing an entry updates the right-hand value. Cancel leaves the selected value unchanged.

This panel is constructed by `MCUAdapter_MsnDecoder::onInited()`, rather than by a separately named `CarSettingWindow`. The adapter factory maps `McuType=16` (`0x10`) to `MCUAdapter_MsnDecoder`. The current product specifies `ProductId=Box-P260`, `McuType=16`, `CanType=0`. This explains why the panel belongs to the MCU plugin even though it appears inside Settings.

`FactoryConfig.ini` supplies the list and order:

```ini
SettingItemTypes="0x83,0x8A,0x84,0x87,0x93,0x94"
CarSetDefValue="0x83=1","0x93=1","0x94=1"
```

The adapter reads these IDs, creates a three-column `TableViewModel`/`MsnListView`, and registers its layout with the Settings service using event `0xc747`, operation `1`, key `CarSetting`, title `Car Setting`. Thus hiding or adding a supported vehicle-setting row is configuration-driven; implementing a new setting's backend requires more than adding an ID.

| Visible row | ID | Choices in index order (zero-based) | Factory default | Purpose and limits |
|---|---|---|---|---|
| Reverse camera | `0x83` / 131 | `None`; `After loading Track`; `OE Camera`; `AfterMarket 360` | Index 1: **After loading Track** | Chooses the camera integration mode. The second label is the shipped English translation of source string `AfterMarket Camera`; it is not a separate trajectory switch. Actual switching requires the camera input and MCU. |
| Reverse condition | `0x8A` / 138 | `Parking Key`; `Reverse State`; `Gear Position` | Index 0: **Parking Key** | Chooses the source/condition for reverse-camera activation. The exact vehicle-specific electrical/CAN interpretation belongs to the MCU. |
| Front camera time out | `0x84` / 132 | `0S`, `5S`, `10S`, `15S`, `20S`, `25S`, `30S` | Index 0: **0S** | Front-view timing. Source label is `Starting front view`; the shipped translation produces the visible title. The adapter sends index × 5 to the MCU, so the transmitted value is seconds. A physical front camera and activation conditions are needed to establish actual behavior. |
| Dedicated right view | `0x87` / 135 | **For Box-P26 products:** `Off`, `CAN Active`, `12V Active` | Index 0: **Off** | Enables/selects the right-view trigger. `getSetItemValueTexts()` checks the `Box-P26` product prefix; other products get only Off/On. Hardware determines the trigger response. |
| Reverse Guidelines | `0x93` / 147 | `Off`, `On` | Index 1: **On** | Enables reverse guideline/track display. Source label `Reverse track` is translated to `Reverse Guidelines`. Sends MCU configuration and local application notification `0x501e`. Vehicle steering-angle availability and camera resources determine what can be drawn. |
| Reverse radar | `0x94` / 148 | `Off`, `On` | Index 1: **On** | Enables reverse-radar display/integration. Sends MCU configuration and local application notification `0x501d`. Requires actual parking sensor data for meaningful visualization. |

The unusual **After loading Track** label is the shipped English translation of **AfterMarket Camera**. The four choices and their ordering are established by the adapter's switch branch and string references; the wording must not be interpreted as an extra trajectory function.

### Persistence and communication

`getSetItemDefValueIndex()` parses `CarSetDefValue` once into an ID→index map and returns zero for an unspecified ID. Saved user values override these defaults. `getSetItemValueIndex()` reads `SetItem%1`, formatted using the numeric ID: for these rows the keys are `SetItem131`, `SetItem138`, `SetItem132`, `SetItem135`, `SetItem147`, and `SetItem148`.

`onInited()` resolves `carsetting.ini` through `FileSystemService::GetUserDataAbsolutePath()` and loads it into `MsnIniConfig`; it then synchronizes configured settings and refreshes the table. `onItemListViewClicked()` retrieves the row's ID, gets its choices/current index, calls the shared selection dialog, and only on a valid returned selection replaces the table value, writes the index, and calls `syncSettingDataToMcu()`. The file's absolute runtime directory is resolved by the filesystem service; this reference does not assume a hard-coded path.

`syncSettingDataToMcu()` checks that an ID is present in the configured item list before sending. Its protocol-package call uses the setting ID and one-byte selected value. IDs `0x84`–`0x86` and `0x88` multiply the stored index by five before transmission. The exact argument types of the decompiled package builder are not reliable enough to treat its C prototype as an authoritative packet specification. No MCU acknowledgement or real reverse-camera operation was exercised here.

### Additional supported MsnDecoder rows, currently hidden

These cases exist in the same label/value switch but are absent from the current `SettingItemTypes` list. Their presence does not establish current-profile support.

| ID | Source label / function | Available choices or shape |
|---|---|---|
| `0x80` | Car type | Numeric modes 1–8; vehicle meanings are not encoded in the visible labels. |
| `0x81` | Display type | Numeric modes 1–8. |
| `0x82` | Sound type | Numeric modes 1–8. |
| `0x85` | Steering front view | 0–30 seconds in five-second steps; translated label is `Steering camera time out`. |
| `0x86` | Reversing front view | 0–30 seconds in five-second steps; translated label is `Front view after reversing`. |
| `0x88` | Front view after right view | 0–30 seconds in five-second steps. |
| `0x89` | Rear video format | CVBS / VGA. |
| `0x90` | Front view mirror | Off / Horizontal / Vertical / Horizontal and vertical. |
| `0x91` | Right view mirror | Off / Horizontal / Vertical / Horizontal and vertical. |
| `0x92` | Rear view mirror | Off / Horizontal / Vertical / Horizontal and vertical. |

The `0x87` label also checks `RightHandCarDriver` and contains a `Dedicated left view` alternative. This is a product/vehicle-dependent label; the current observed panel says `Dedicated right view`.

## Other MCU-provided screens

All entries in this section are **statically present; not visually exercised or established as reachable on this P260 build**. Existing class names often reflect other products served by the same vendor library.

| Screen / class | Controls and displayed information | Functions and behavior | Dependency / status |
|---|---|---|---|
| Box-P800 car settings — `BoxP800SettingWindow`, Car Setting tab | Camera type radios: Original / Add Camera / 360; Front camera, Right camera, Reverse track, Reverse radar checkboxes. | `on_radioOriginal_clicked`, `on_radioAdd_clicked`, `on_radio360_clicked`; `on_chkFront_clicked`, `on_chkRight_clicked`, `on_chkTrack_clicked`, `on_chkRader_clicked`. Writes `CameraType=0/1/2`, `FrontCamera`, `RightCamera`, `ReverseTrack`, `ReverseRader`; batches a `settingChange(int)` notification through a timer. | Adapter `MCUAdapter_BoxP800`, factory MCU type `0x0B`; not the current six-row panel. `onLoadUiSkin()` explicitly hides some camera widgets, so compiled controls may be hidden for that product. |
| Box-P800 FM transmitter — same window, FMTransmit tab | Transmitter enable, frequency slider, two adjustment buttons, numeric frequency. Scale labels include 87.5 MHz and 108.0 MHz. | `on_chkTransmiter_clicked`; `on_sliderFrequency_valueChanged`; two button handlers adjust slider. Stores `FMTransmiter` and `TransmiterFreq`, queues change notification. Display divides integer frequency by 1000; default `0x17e08` = 97800 → 97.8 MHz. | `SettingBoxP800.config`; requires physical FM transmitter hardware. Not evidence of a P260 FM-transmit capability. Slider-release handler itself is empty. |
| Honda original-radio remote — `HondaRadioWindow` | DISP, FM, AM, Navigation, AUX, Settings, Light, Power, Home, Previous, Next, Back, Menu, six numbered buttons, clickable/rotatable knob. | Corresponding `on_btn…_clicked` slots plus `onBtnKnobRotateStep(int)`. Sends product-specific commands; Navigation checks tag `0x1100d` before selecting its target. | Honda-specific `xbs_honda` resources / adapter integration. This is a vehicle-radio remote surface, separate from the standalone FMRadio plugin. |
| Mode selector — `ModeSelectDialog` | Icon/list choices for Music, Video, Radio, CarPlay, CarLife, Android Auto, Mirroring, Bluetooth. | `setModeAppList`, `modeAppSwitch`, activation/selection handlers, `onSelectTimeout`; emits `modeSelectChange(uint)`. Uses product-supplied app list, so not every icon must be present simultaneously. | Vehicle mode switching integration; Honda resources. |
| HUD instruments — `HUDInstrumentWindow` | Speed, engine speed/RPM, distance, fuel level, coolant/water and oil temperature indicators. | `onRecvProtocol`, `timerEvent`, `paintEvent`; dedicated draw methods for fuel, engine speed and vehicle speed. Home/Back handlers retained. | `MCUAdapter_HUD` / MCU type `0x14`; live vehicle protocol, matching resources. A display, not a generic Settings page. |
| PIN entry — `PinCodeDialog` | Digits 0–9, backspace, OK, Cancel, displayed PIN. | `onInputCode(QString)`, numbered handlers, `on_btnBackSpace_clicked`, `getPinCode`; OK/Cancel accept/reject. | Used by compatible adapter settings such as BT PIN. Presence does not establish a separate P260 Bluetooth-PIN route. |

The shared `MsnKnobButton` and `OptionListDelegate` are controls/delegates used by screens, not additional full screens. Numerous `MCUAdapter_*` classes implement protocol routing without their own named Qt window; their existence does not imply a separate user-visible screen.

## CAN-provided vehicle screens

The current product has `CanType=0`. The following CAN-specific surfaces are **latent in this image**. Their intended datasets and control names are recoverable, but disconnected simulation cannot validate vehicle data, persistence in a decoder, or the effects of commands.

| Screen / class | Controls, subviews, and functions | Data / dependency |
|---|---|---|
| Volkswagen vehicle home — `VolkswagenWindow` | Driving data and tyre-pressure tabs; Driving data / TPMS / Settings / Car status actions; left/right changes the driving-data range. `changeRangeIndex`, `syncDrivingData`, `on_btnRange_clicked`, `on_btnTPMS_clicked`, `on_btnSetting_clicked`, `on_btnCarStatus_clicked`, `onRecvCanDatas`. | Driving distance, average speed, elapsed time, average/instantaneous consumption and remaining range; Since start / Since refueling / Long-term; four tyre statuses and warnings. Values arrive from compatible CAN adapter; the default numeric text in generated UI is placeholder text. |
| Volkswagen function settings — `VWFunctionSetting` | Hierarchical table of categories and vehicle settings; `getAppTitleFromId`, `getItemText`, `getItemSliderValueText`; click/column-click handlers open choice/slider dialogs or send commands. Home/Back, visible-change, `onRecvCanDatas`. | Compatible Volkswagen CAN decoder and a vehicle that supports each option. Decoder responses supply actual state. See category catalogue below; not all compiled settings apply to any one vehicle. |
| CAN choice/slider popup — `SelectDialog` | Checkbox-list mode or slider mode; increment/decrement, optional content layout/text, OK/Cancel. | `setCheckBoxListMode`, `setSliderMode`, `getCheckedIndex`, `getSliderValue`, `getSliderValueText`, `hideButtons`, `on_btnOk_clicked`, `on_btnCancel_clicked`. A reusable dialog, not a separate launcher destination. |
| Huida vehicle overview — `HuidaZdMainWindow` | Speed, state of charge, voltage/current, battery status button. `updateSpeed`, `updateBatteryInfo`, `updateBatteryStatus`, `on_btnBetteryStatus_clicked`. | `CanBus_Huida_ZD`; overview opens battery status. |
| Huida battery details — `HuidaZdBetteryWindow` | Pack and cell state indicators: low/high temperature, low battery, fault, high current, low insulation, low/high voltage, imbalance, cell over/undervoltage and overtemperature. Maximum/minimum cell voltage, maximum cell temperature and cell numbers. | `updateBatteryInfo`, `updateBatteryStatus`, `retranslateUi`; passive indicators from battery/CAN data, not editable thresholds. |
| Huida charging — `HuidaZdChargingWindow` | Charging status graphic/animation. `onChargingStepTimer`, translated status, Home/Back. | Charging state from the Huida adapter; not a generic USB charging control. |
| Xinri vehicle status — `CarStatusWindow` | Four large readouts backed by vehicle-status datasets: range, consumption, cumulative range and battery amount; units include `H/100KM`. `showWindow`, `onRecvCarStatusDatas`, visible-change handler. | `CanBus_XinRi`; exact product wording/resources may be non-English. |
| Xinri dashboard settings — `DashboardSetWindow` | Style and brightness tabs; two dashboard design selectors; backlight slider and percent readout. `onDashBoardStyle_checked`, `on_btnStyle_clicked`, `on_btnLight_clicked`, `on_sliderBackLight_valueChanged`. | Calls `CanBus_XinRi::setDashBoardBackLight`; percentage label is slider value × 10. These control an external/vehicle dashboard, not necessarily launcher display brightness. |
| Xinri vehicle reports — `CarReportWindow_Xinri` | Report list, Clear reports. Categories include VCU, MCU, BMS, OBC, COMP, ACU, LSA, EPS, A/C, ABS. `onRecvReportDatas`, `showWindow`, singleton `getInstance`. | Clear button empties local report lists and issues a CAN command; it has a real hardware side effect when the matching adapter is active. |
| Xinri energy recovery — `EnergyRecoveryWindow_xinri` | Recovery levels None/Low/Middle/High; speed choices 40/50/60/70/80 km/h; four product-specific bit toggles; Driving score toggle; speed slider/selection action. `onLevelChange`, `onSpeedChange`, `on_radioBit4/5/6/7_clicked`, `on_chkDrivingScore_clicked`, `on_sliderSpeed_valueChanged`. | Persists through adapter `setSettingValue` keys `EnergyRecoveryLevel`, `EnableDrivingScore`, `Item86`; synchronizes settings to CAN. Bit controls change bits 4–7 of `Item86`; low nibble holds speed encoding. The precise vehicle meanings of those bit controls are unresolved; do not assign invented names. |
| Xinri driving score — `DrivingScoreWindow` | Painted driving-score and driving-history/consumption graphs; average consumption calculation. `setDrivingScoreDatas`, `drawDrivingScore`, `drawDrivingGraph`, `getAVGPowerConsumption`, `showWindow`, `hideWindow`, `eventFilter`. | Live/history data from matching vehicle; current P260 performance cannot be inferred from placeholder graphics. |

### Volkswagen function-setting catalogue

The binary preserves these category titles and settings/choice strings. These are compiled capabilities, not verified vehicle support. Value ranges and read/write semantics remain decoder/vehicle-specific unless individually reconstructed.

| Category / branch | Settings and readouts present in the implementation |
|---|---|
| Main categories | ESC system; tyre pressure; Driver assistance; Parking and manoeuvring; Light; Mirrors and wipers; Opening and closing; Multifunction display; Units; Service; Seat driver profile; Factory settings; Vehicle Start-stop; Vehicle reports; Convenience consumer; Trailer mode; Driving mode. |
| ESC / tyres | ESC Off / Activated / ESC sport; speed warning and speed; TPMS SET; direct tyre-pressure monitoring/load selection Comfortable / Standard / Full load. |
| Driver assistance | Lane assist / lane keeping; driver alert; Front assist / advance warning / distance warning; Adaptive cruise control / last distance / drive program Normal/Sport/Eco / distance Very close through Very far; hill descent; automatic activation; parking brake. |
| Parking and manoeuvring | Front/rear radar volume and tone; radar sound. These are parking-sensor sound controls, not the microphone gain control discussed elsewhere. |
| Light | Switch-on time Early/Medium/Late; automatic headlight in rain; lane-change flash; instrument/switch lighting; Coming home / Leaving home; travel mode Right/Left traffic; door ambient / footwell light; motorway/dynamic assist; headlight/front/all light; interior lighting White/Orange/Blue; illumination distance; daytime running lights. |
| Mirrors and wipers | Synchronous mirrors; mirror lowering in reverse; automatic rain wiping; rear wiping in reverse; folding after parking. |
| Opening and closing | Convenience opening (driver/all windows); unlocking (vehicle side/single/all doors); automatic locking; inductive tailgate; acoustic confirmation; front/rear windows and sliding sunroof. |
| Multifunction display | Current/convenience consumption; Eco tips; travelling time; distance travelled; digital speed; oil temperature. |
| Units | Speed km/h or mph; temperature; volume gal(UK)/gal(US); consumption mpg(UK), L/100km, mpg(US), km/L; tyre pressure bar/psi/kPa. |
| Service / resets | Vehicle number; inspection days/distance; oil-service days/distance; wiper maintenance position; reset Since start/Long-term driving data; reset maintenance cycle. Confirmation strings are present for reset/restore actions. |
| Driver profile / driving modes | Remote-key activated and memory matching; Eco, Individual, Snow, Off-road, Off-road individual; steering, engine, climate, front lighting, four-wheel drive, downhill/hill-start/parking assist subsettings. |
| Start-stop and reports | Activated/deactivated status, many reason strings (doors/seatbelt/bonnet, battery/consumption, climate, temperature, gradient, gearbox, steering, ACC/ESC/Park Assist); report code or no entries. `getStartStopInfo` and `getReportInfo` decode displays. |
| Convenience consumer | Air conditioning, auxiliary heater, window/seat/steering/mirror heating, seat/head-area ventilation/heating, fog lights, sockets, drink holder. `getConvConsumerInfo` supplies the readout. |

## Qualification limits

The active Car Setting IDs, choice ordering, default indexes, persistence and
local notification flow are recovered native behavior.
Real camera/radar switching, vehicle acknowledgements, battery/dashboard
readouts, external-radio actions and latent product-specific windows remain
unverified on the current P260 hardware. Names and decompiler types do not
establish complete MCU/CAN protocol meanings.
