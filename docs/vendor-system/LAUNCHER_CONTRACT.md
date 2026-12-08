# Launcher internals and replacement contract

This describes the unit's original firmware, as examined on one unit. It is kept
as research for reference. It does not describe OpenP2000, which contains no
vendor software.

This reference documents the `libLauncher-Box.so` used by the Box-P260 firmware. It covers the launcher's one home screen, its configuration inputs, its event protocol, and the boundary with shared UI code. See also the [Settings reference](SETTINGS.md) and [application screen reference](APPLICATIONS.md). This is reverse engineering of shipped binary behavior, not recovery of the original source.

## Scope and binary identity

This is a reference for the original vendor plugin. Native behaviour below is
static unless explicitly identified as simulator-observed; physical effects
require hardware tests.

The inspected `/usr/lib/libLauncher-Box.so` is a 75,976-byte ARM32 Qt 4 shared
object.

Addresses below use Ghidra's import base: **ELF symbol value + `0x10000`**.
They are analysis addresses, not guaranteed runtime addresses.

### Decompiler limitations that affect interpretation

Raw Ghidra C is useful evidence, but inferred prototypes are not a replacement SDK. C++ member `this`, hidden return pointers for `QString`/`QSize`/`QVariant`, ARM register pairs for 64-bit parameters, and virtual calls are sometimes misidentified. Examples:

- `getResourceName()` appears to write through a `LauncherWindow*`; the write is a hidden `QString` return destination.
- `MainItemsModel::data()` and `itemSize()` have visibly incorrect inferred argument/return types.
- `msnAppNotify()` raw C removes a **reachable** `QList::append` because `QVariant::toUInt(bool *ok)` is incorrectly modeled. ARM `0x18948`–`0x1896c` clears the success flag, calls conversion, checks the flag and appends valid values. The behavior below follows the instructions.
- Calls at `0xffff0fc0` are ARM Linux atomic compare/exchange helpers used for Qt reference counting, not application features.
- `decompiled=true` means the tool produced pseudocode, not that every inferred type or path has been manually validated.

## What the launcher owns

The plugin implements **one home screen**: a horizontal list of app tiles with normal/highlight images, optional text, press and focus feedback, scrolling, and app launch dispatch. It does not contain Settings subpages, CarPlay/Android Auto protocol stacks, Bluetooth pairing UI, media playback engines, audio gain processing or MCU drivers.

```mermaid
flowchart LR
  User[Touch / keyboard / vehicle input] --> Shared[MsnMainWindow / shared input]
  Shared --> Launcher[LauncherWindow icon list]
  Launcher --> Event[MsnEvent launch request]
  Event --> Core[MsnApplication / core routing]
  Core --> Apps[Settings / phone link / media / other plugins]
  Core --> MCU[MCU route 400 or 401]
  Manager[MsnWindowManager] --> Shared
  Manager --> Bar[Shared StatusBar and dialogs]
```

| Component | Responsibility visible in this binary |
| --- | --- |
| `LauncherPlugin : MsnPlugin` | Factory/lifetime entry points; singleton window creation; receives icon-add/remove events. |
| `LauncherWindow : MsnMainWindow` | Builds the home list; selects product-specific presentation; launches an item; applies ordering notifications; handles press reset while visible. |
| `MainItemsModel : QAbstractListModel` | Ordered IDs, normal/highlight pixmap maps, title lookup, insert/remove/reset behavior. |
| `MainItemDelegate : QItemDelegate` | Draws the tile image and optional title; controls image dimensions, title placement, focus outline and highlighted image selection. |
| `MsnApplication` / `MsnCoreApp` | Provides initial app list, product/factory settings, app area size, event routing and target app lifecycle. |
| `MsnWindowManager` | Shared background/status bar, window/dialog stack, Home/Back policy, focus restoration and visibility. Launcher only calls selected interfaces. |
| `MsnListView` + `FlickCharm` | Shared item movement, scrolling and flick gesture support. |

The constructor registers app ID **10** with `MsnMainWindow`. The launcher saves `QCoreApplication::self` as its event recipient. Launching is delegated through that application object; the launcher does not directly load or instantiate target app plugins.

## Home screen behavior

### Construction and layout

`onLoadUiSkin()` (`0x18a30`) returns immediately once its UI pointer is non-null. It creates an object named `LauncherWindow`, title `Launcher`, a `centralWidget`, and `listviewMain`. The generated initial geometry is 800×480 with a list rectangle from `(20,120)` to `(779,419)` (760×300); subsequent code resizes to `MsnApplication::getAppWindowSize()` and recalculates the list geometry. The final position depends on screen size, number of items, delegate item size and shared status bar height. The initial rectangle is not the final screen specification.

The list uses left-to-right flow, fixed item movement, hidden horizontal/vertical scrollbars, pixel scrolling, disabled editing and drop indicator, and uniform presentation through the custom delegate. `FlickCharm::activateOn` is supplied the list and an item-width/spacing step. `MsnListView::setItemMoveSize` receives the same layout-derived step. This supports app-list navigation without showing a scrollbar. Exact overscroll, rotary acceleration and touch timing reside in shared code.

The initial IDs come from an **unnamed virtual method at application vtable offset `+0x44`**, then Settings ID `8` is appended. The launcher does not hardcode the whole default app list. Do not treat every icon-map entry below as a currently visible app.

Connections:

- `pressed(QModelIndex)` → `MainItemDelegate::setPressItem(QModelIndex)`.
- `clicked(QModelIndex)` → `LauncherWindow::onItemClicked(QModelIndex)`.
- The list receives focus with Qt focus reason `7` after setup.
- While visible, the launcher installs an application event filter; it removes that filter when hidden.
- On mouse release (event type `3`) while the launcher is active, the filter clears the remembered pressed index and repaints. It then delegates normal event filtering to QObject.

There is no launcher drag-to-reorder editor: editing, drag/drop feedback and free item movement are disabled. Ordering arrives from configuration-specific preferred orders or an application notification.

### Tile painting and focus

The model roles are custom numeric values, not standard DecorationRole:

| Role | Meaning |
| --- | --- |
| `0` | Display title, via shared `AppTitleFromAppId(id)` |
| `0x21` / 33 | Normal `QPixmap*` |
| `0x22` / 34 | Highlight `QPixmap*` |
| `0x23` / 35 | Numeric app ID used for activation |

The delegate centers the image in the item rectangle and uses smooth pixmap transformation. A pressed tile uses the highlighted pixmap. If focus-outline drawing is disabled, a focused tile also uses the highlighted pixmap. If focus-outline drawing is enabled, it can draw the shared delegate focus rectangle. Disabling focus-style drawing therefore **does not disable keyboard/rotary activation**.

Titles are optional, centered and word-wrapped (`0x84` drawing flags). `setTextPosition` stores a top/bottom alignment flag and an offset scaled against the 800×480 reference. The constructor starts with title drawing and focus-style drawing enabled; product skins can override both.

Delegate image/item dimensions selected by `SResolutionCode`:

| Resolution code | Width × height |
| --- | --- |
| `1` | 86×132 |
| `4` or `5` | 220×338 |
| Other | 172×265 |

`setTextPosition` uses a 400×240 scale reference for code `1`, 1024×600 for codes `4`/`5`, and scale 1 otherwise. These are binary branches, not a complete definition of the shared resolution enum. Other resolutions and actual runtime scaling must be compared with the simulator/device.

### Activation and route selection

`onItemClicked()` reads role `0x23` and applies this dispatch:

| Selected ID | Request |
| --- | --- |
| `< 0x1ff` | Calls `startApp(id)`; `startApp` additionally requires `id > 0` and a saved application recipient. |
| `0x201`–`0x2fe` | Constructs a launch request to destination `0x191` / 401 and includes the selected ID in numeric params. |
| `0x301`–`0x3fe` | Constructs a launch request to destination `0x190` / 400 and includes the selected ID in numeric params. |
| Other values | No launch dispatch. This includes `0x1ff`, `0x200`, `0x2ff`, `0x300`, `0x3ff` and above. |

Each request uses `MsnEvent(10, destination, 0xc739)`, then synchronous Qt event delivery through the saved application object if `QCoreApplication::self` exists. Sender/destination semantics follow usage across the firmware; these are not declarations recovered from a header. The two routed ranges are dispatch IDs and do not mean new local app plugins exist for every number.

### App-list mutation and ordering

`appendAppIcon(id, normalPath, highlightPath)` forwards to the model if available. The model begins a reset, remembers whether Settings `8` was present, appends the supplied ID, removes Settings, stores the supplied pixmaps, then puts Settings back at the end if it was present. It does not explicitly deduplicate arbitrary supplied IDs. The path arguments do not set a custom title: title lookup remains shared by app ID.

`removeAppIcon(id)` forwards to `removeAppItem(id)`, which resets the model and removes all occurrences of the ID. Removal controls the home list; it does not uninstall, stop or disable the underlying app. The removal method does not explicitly clear the pixmap maps.

`sortAppList(preferred)` works as follows:

1. Take the current ID list.
2. Drop preferred IDs that are absent from the current list.
3. Remove each retained preferred ID from the remainder.
4. Append the remaining current IDs after the retained preferred IDs.
5. Reset the model with that result.

A preferred order therefore **does not hide the unlisted apps**. This matters for `CarLinkAppOnly`: its branches shorten a preferred order but do not directly remove remaining IDs. Any actual feature hiding must also be enforced by the upstream app list/configuration.

`msnAppNotify()` handles numeric parameter `0x5023`: it reads a QVariant list, converts each successfully convertible entry to an unsigned ID, and sends the resulting preferred list to `sortAppList`. No persistence write occurs here. An MCU adapter is an evidenced producer: `MCUAdapter_BoxP200` posts an event from app `401` to app `10`, type `0xc73f`, parameter `0x5023`, with a QVariant order list. Full producer reachability on Box-P260 hardware is not established by that example alone.

## Launcher settings and product variants

These are **configuration dependencies/internal settings**, not a launcher settings screen. No direct settings writes or microphone control exist in this launcher implementation.

| Input | Default/context | Effect |
| --- | --- | --- |
| Product `ResourceName` | Product accessor is passed an empty QVariant; inspected profile has `Box-P260`. | Selects per-product label colors, title placement, focus presentation and, for two skins, preferred app order. |
| Factory `CarLinkAppOnly` | Default integer `0`, empty group string, final boolean argument `false`. Read only in two `Car-A315` blocks. | Changes the preferred-order list; not an independent app visibility filter. |
| Application app-list virtual method | Unrecovered name; vtable `+0x44`. | Supplies available initial app IDs. Settings `8` is then appended. |
| App window size | `MsnApplication::getAppWindowSize()`. | Resizes launcher/list geometry. |
| Closest resolution code | `MsnApplication::getMostSimilarSRCCode()`. | Selects delegate size and scaling. |
| Shared status bar height | `MsnWindowManager::getStatusBarHeight()`. | Leaves vertical space and centers the list in available area. |
| Shared resource path | `MsnMainWindow::getResourceName()`. | Supplies candidate RCC file, with launcher-specific fallback below. |
| Shared title map/localisation | `AppTitleFromAppId(id)`. | Supplies displayed app names. `retranslateUi()` itself is empty. |
| Numeric order notification | `msnAppNotify`, parameter `0x5023`. | Reorders currently available apps at runtime. |
| Icon add/remove events | Types `0xc745` / `0xc746`. | Adds/removes home entries at runtime. |

`MsnProductInfo.ini` records `ProductId=Box-P260`, `ResourceName=Box-P260`, `ProductType=2`, `ScreenType=1`, `ResolutionType=1`, `McuType=16`, `BlueToothType=5`, `RadioType=0`, `CanType=0`, `SoundType=0`. Only `ResourceName` is directly queried by this launcher's code. The other profile values affect shared/core/plugin selection and should not be described as controls implemented by the launcher.

Product-specific presentation, after the default black list text and delegate defaults:

| ResourceName | Presentation overrides |
| --- | --- |
| `Box-P900` | White list text; default title/focus settings retained. |
| `Car-A315` | Hides titles and disables focus-outline drawing; also applies a preferred app order. |
| `Box-P201` | White text, bottom title offset 54, disables focus-outline drawing. |
| `Car-A312` | White text, bottom title offset 96, disables focus-outline drawing. |
| `Box-P301` or **`Box-P260`** | White text, bottom title offset 120, disables focus-outline drawing. |
| `Car-A320` | White text, top title offset 76; does not explicitly disable focus-outline drawing in this branch. |
| `Box-C212`, `Box-C211` | White text; otherwise default delegate presentation in these branches. |
| Other | Default black text, bottom offset 70, titles/focus-style drawing enabled. |

Offsets are reference values passed through `setTextPosition` scaling. For `Car-A315`, the first order is applied before geometry and the second after geometry. The second order can place Mirror ID `11` ahead of Bluetooth. Both branches use the same factory key:

| Branch | `CarLinkAppOnly == 1` preferred IDs | Other preferred IDs |
| --- | --- | --- |
| First `Car-A315` order | `4,13,5,3,8` | `4,13,5,3,2,7,18,8` |
| Later `Car-A315` order | `4,13,5,11,3,8` | `4,13,5,11,3,2,7,18,8` |

The later `Car-A315` branch also styles the shared status bar with translucent black and a black/red horizontal gradient bottom border. The `Box-P900` branch only sets white text; it does **not** read `CarLinkAppOnly`. No corresponding preferred-order override exists for `Box-P260` inside this launcher. All these branches remain static observations; they are not claims that every product variant was executed.

## Resources and supported stock tile IDs

`getResourceName()` first asks the base class for its candidate filename. If the file exists, it returns it. If absent, it replaces literal `Launcher` with `Launcher-Box` and returns the resulting name. The resource tree contains both `Launcher-Box-P260-800x480.rcc` and `Launcher-Box-800x480.rcc`. The shared candidate order is now covered by the selective base-class export below; RCC registration remains owned by the shared base/application.

The default image templates are `:/launcher/%1n.png` and `:/launcher/%1h.png`. The map substitutes these prefixes:

| App ID | Meaning inferred from asset prefix | Prefix |
| --- | --- | --- |
| `2` | Music | `music_di_` |
| `3` | Bluetooth | `bt_di_` |
| `4` | CarPlay | `carplay_di_` |
| `5` | Phone interconnection | `hulian_di_` |
| `6` | Radio | `radio_di_` |
| `7` | Video | `video_di_` |
| `8` | Settings | `set_di_` |
| `9` | AV input | `avin_di_` |
| `11` / `0xb` | Mirror | `mirror_di_` |
| `13` / `0xd` | Android Auto | `androidauto_di_` |
| `15` / `0xf` | Digital TV | `dtv_di_` |
| `17` / `0x11` | AV-family target; exact title is shared | `avin_di_` |
| `18` / `0x12` | AV-family target; exact title is shared | `avin_di_` |
| `22` / `0x16` | Photo | `phote_di_` (vendor spelling) |
| `23` / `0x17` | DVR | `dvr_di_` |
| `29` / `0x1d` | HiCar | `hicar_di_` |

These are **supported image mappings**, not an assertion that all tiles are visible, licensed, connected or functional. Actual labels are returned by shared `AppTitleFromAppId`; numeric IDs 9/17/18 deliberately share the same image prefix. ID 11 has a fallback: if the normal Mirror image is null, normal/highlight images are reloaded using the Android Auto prefix.

## Event contract

| Entry point / condition | Numeric evidence | Effect |
| --- | --- | --- |
| `startApp(id)` / item click | `MsnEvent(10,destination,0xc739)` (`51001`) | Request activation through the application recipient. |
| `LauncherPlugin::customEvent` | `0xc745` (`51013`) | Reads numeric param as ID; splits string params at comma; field 0 normal image, field 1 highlight image; calls append. Missing fields become empty strings; extra fields are unused. No escaping of commas is implemented here. |
| `LauncherPlugin::customEvent` | `0xc746` (`51014`) | Reads numeric param and removes that home entry. |
| `LauncherWindow::msnAppNotify` | Param `0x5023` (`20515`) | Reads QVariant list as preferred IDs and sorts. Event type filtering/dispatch to this method occurs in the base framework. |
| `LauncherWindow::eventFilter` | Qt event type `3` | Clears pressed state on release while active. |

`LauncherPlugin::customEvent()` calls the base plugin handler first, then checks event types in `0xc738`–`0xc749`; only `0xc745` and `0xc746` have launcher-specific branches. It ignores icon mutation when no global launcher window exists. This is not a queue for events arriving before window creation.

## Provisional ABI map

The two exported C-style entry points are `create()` (`0x1ece8`) and `destroy(plugin)` (`0x1ec74`). `create` allocates 12 bytes, constructs `LauncherPlugin`, and returns it. `destroy` accepts null and otherwise invokes the appropriate deleting destructor. `createMainWindow()` allocates a 92-byte `LauncherWindow` on first call, stores `gLauncherWindow`, calls `MsnApplication::setMainWindow`, and returns the reused global thereafter.

Observed object layout, **not an authoritative header**:

| Object | Offset / size | Observed field or role |
| --- | --- | --- |
| `LauncherPlugin` | allocation `0x0c` | Inherits `MsnPlugin`; local vtable overrides customEvent/createMainWindow. |
| `LauncherWindow` | allocation `0x5c` | Inherits vendor `MsnMainWindow`. |
| Window | `+0x48` | UI holder with central-widget/list pointers; null until skin load. |
| Window | `+0x4c` | Saved application event recipient (`QCoreApplication::self`). |
| Window | `+0x50` | Main `MsnListView*`. |
| Window | `+0x54` | `MainItemsModel*`. |
| Window | `+0x58` | `MainItemDelegate*`. |
| Model | allocation `0x14` | QAbstractListModel-derived. |
| Model | `+0x08`, `+0x0c`, `+0x10` | Ordered ID list; normal pixmap map; highlighted pixmap map. |
| Delegate | allocation `0x20` | QItemDelegate-derived. |
| Delegate | `+0x08`, `+0x0c`, `+0x10` | Remembered press row; image/item width; image/item height. |
| Delegate | `+0x14`, `+0x15` | Title visibility; focus-outline mode. |
| Delegate | `+0x18`, `+0x1c` | Title placement flags; scaled offset. |

The window vtable retains the vendor base handlers for `event`, `customEvent`, key press/release, app-state/audio-focus changes, protocol reception, visibility and window-effect properties. It overrides the home-list-specific methods documented here. Non-virtual destructor thunks adjust a secondary QWidget/QPaintDevice-related base pointer by eight bytes. Rebuilding against guessed class layouts or copying Ghidra prototypes would be unsafe; a working replacement needs ABI-compatible Qt/vendor declarations and ARM linking verification.

Directly imported libraries include `libMsnCommons.so`, QtGui/QtNetwork/QtCore version 4, tslib, png/jpeg/zlib, libdl, pthread, libstdc++, libm, libgcc and libc. Their presence is a linkage dependency, not evidence that the launcher implements networking, image editing or low-level audio.

## Empty functions and absent functionality

The following methods are literal `bx lr` returns in this build: `retranslateUi`, `home`, `back`, `onHomeEvent`, `onBackEvent`, `onUpdatePlayState`, `onUpdatePlayMediaName`, `updateBackLightModeBtn`, and `onClickButton`. Their exported names and Qt slots must not be mistaken for working music widgets, home-page subnavigation or a backlight toggle. The surrounding framework may still implement global Home/Back and status-bar behavior.

There are no implemented launcher settings pages, microphone volume/gain calls, audio capture paths, equalizer processing, pairing workflows, application installation/removal, or persistent order storage in this binary. To add a microphone control, the launcher could expose a navigation entry; the actual setting backend and audio path would belong elsewhere.

## Shared UI surface inventory

The following shared classes provide framework and UI capabilities. A named
method establishes an interface, not complete runtime behavior.

| Shared surface | Symbol-supported capability / coverage boundary |
| --- | --- |
| `StatusBar` | App states, disk status, time, temperature, title/subtitle, Home/Back visibility, focus policy and volume-button slot. Shared shell, not owned by LauncherWindow. Home/Back slots are four-byte tail calls to MsnWindowManager, verified through relocation targets; see control detail below. |
| `MsnWindowManager` | Main/dialog stacks, Home/Back/back-all, focus save/restore, shared background, status-bar updates, demo/alert tips, screenshots and painting suppression. |
| `MsnMainWindow` | Skin initialization, app ID/running state, resource name, key input, status-bar/effect visibility, real visibility, Home/Back dispatch and protocol/app notifications. |
| `MsnDialog` | Modal display (`showModel`, vendor spelling), auto-hide, outside-click hide, Back enablement, event/key handling, result completion. |
| `MsnChooseDialog` | Prompt text, configurable button visibility, OK/Cancel slots. Generic confirmation surface. |
| `OptionListDialog` | Selection title/options, selected index, data updates, item click, Cancel and key navigation. Generic option chooser. |
| `TipsDialog` | Tips text, optional tips image, resize handling. No class named `WarningTipsDialog` is defined in this inspected library; warning text may reuse this class. |
| `LoadingDlg` | Loading text, optional close button, timer, resize/visibility and close slot. |
| `UpdateDialog` | Show/update progress, integer/string failure, OK/Cancel, accept/reject signals, Back handling, copy update file to temporary directory and update-in-progress state. Confirmation/copy/progress states are documented below; the connected flasher and apply/recovery behavior remain outside this pass. |
| `PlayListDlg` | Media-type playlist/file/folder browsing, item selection, folder parent/enter, refresh/load, disk insertion/removal handling, loading/no-disk dialogs, slider changes, auto-hide, key navigation and list click. This is the exact class spelling, not `PlayListDialog`. |
| `AirConditionDlg` | AC enable/visibility, temperatures/ranges, fan volume/direction, extended left/right airflow, circulation, defrosting, automatic mode, PTC visibility/enablement. The selected class updates QLabel fields/styles and contains no vehicle-command controls; caller/vehicle reachability remains separate. |
| `QMsnSlider` | Key-control mode, press-cancel state, mouse positioning/press/move/release, focus loss and painting. Reusable slider behavior; no microphone semantics implied. |
| `MsnListView`, `MsnTableView` | Selection/press changes and event filtering; list additionally has item move-size and scrollTo. |
| `TableViewModel`, `TableViewItemDatas` | Shared tabular data, row/column dimensions, editor flags, alignment/format, bound values, tooltips, row IDs and data reset/update. |
| `PlayListItemDelegate`, `TableItemDelegate` | Playlist selection/size/paint; table paint/editor events/column click. |
| `MsnPushButton`, `MsnButtonStyle` | Button event handling, setup and text padding/drawing. |
| `QElideLabel`, `MsnMultiLineLabel` | Full-text/elide mode/resize; multiline painting. |
| `MsnPanel` | Generic panel value update/retranslation. |
| `FlickCharm` | Gesture activation/deactivation, child areas, fling lifecycle, auto-scroll completion/reset and slider press integration. |
| `Cursor` | Shared cursor display/movement, event filter and mouse timeout. |
| `FlowLayout` | Shared widget layout sizing, insertion/removal and geometry. |

This is an inventory of reusable surfaces rather than a claim that all are reachable from the Box-P260 home screen. The control descriptions below preserve native behavior without claiming hardware validation.

## Shared screens: controls, state and entry behavior

These controls are implemented in the shared library rather than the launcher
plugin. Addresses retain the ELF + `0x10000` convention.

### Shared status bar and volume/Home/Back shell

Entry: `MsnWindowManager` creates/manages the shared `StatusBar`; each active `MsnMainWindow` influences visibility, title and button focus policy. Its image resources use `StatusBar.rcc` with a product-specific `StatusBar-%1.rcc` candidate. It is not a Settings page.

| Control / object | Display/action and state | Persistence / evidence |
| --- | --- | --- |
| Home / `btnHome` | Click tail-calls **`MsnWindowManager::home()`**, not an empty stub. Home closes dialogs, builds a window stack, calls app Home handlers except app ID 10, then processes special/current windows with painting suppressed during the transition. | Window state only; exact callbacks depend on active apps. `0x4a9bc`, `0x79f7c`; relocation `0x15f7d4`. |
| Back / `btnBack` | Click tail-calls **`MsnWindowManager::back()`**. It tries `backDialog()` first; otherwise calls the selected current/top window's Back callback. `EnableBackgroundMode==1` changes the callback to Home. The factory value is cached on first use. | Reads `EnableBackgroundMode`, default 0; no setting write. `0x4a9c0`, `0x79b4c`; relocation `0x15f9a0`. |
| Volume / `btnVolume` (renamed `btnVolumeMute` while muted) | Opens the Settings volume surface using `MsnEvent(1,8,0xc741)` with param `0x1008`. App-state bit `0x10000` switches speaker/mute artwork; clicking this shell button itself does not directly adjust gain or toggle mute. | Adjustment/persistence belongs to [Settings volume overlays](SETTINGS.md), not StatusBar. `0x4a9c4`. |
| Main title / `txtTitle` | Owner-supplied title via `setTitle`. | Transient label. |
| Subtitle / `txtSubTitle` | Owner-supplied full text through shared QElideLabel. | Transient label; long text can elide. |
| Temperature / `txtTemp` | Initially hidden; `setTemperature(int)` formats and reveals it. | Display of supplied value, not a temperature setting. |
| Day/screen indicator / `iconDayMode` | Enabled state derives from inverted app-state bit `0x8`; screen-off/day artwork differs. Hidden for Box products or `ForceAutoBacklight==2`. | Indicator only in this class; no click slot/setting write. |
| TF indicator / `iconTfState` | Reflects presence/status of disk types 1/2; shared FileSystemService determines meaning. | No file operation from this indicator. |
| USB indicator / `iconUsbState` | Enabled when mounted-disk count exceeds counted disk types 1/2. | No file operation. |
| Phone-link indicator / `iconPhoneState` | Enabled for app-state mask `0x600000`; hidden if `IphoneLinkType`, `AndroidLinkType` and `EnableECLink` all equal 0. | Reads factory values (defaults 1,1,0); no pairing action. |
| Bluetooth indicator / `iconBtState` | Enabled from app-state bit `0x800000`; visibility also uses app tag `0x10006`. | Status, not Bluetooth pairing UI. |
| Clock / `txtTime` | Formats current time as `h:mm ap` when tag `0x1100a==1`, otherwise `HH:mm`. Box clock is hidden unless `EnableDateTime==1`; other products allow it by default. | Settings owns time-format configuration. Shared time update also contains a four-hour `hwclock -s` synchronization branch; it is not a purely cosmetic renderer. |

`NoHomeKey==1` hides the Home widget at construction. The misleadingly named `setHomeBackButtonVisible(bool)` actually calls `QWidget::setEnabled` on Home and Back; the disabled stylesheet removes their artwork. Visibility, enabled state and focus policy are distinct. The volume widget also reads app tag `0x10009` for visibility. Exact tag producers are outside this selected pass. The status indicators are labels, not additional navigation buttons.

### Playlist/file browser — Music, Video and Photo

Entry: media owners construct **`PlayListDlg(MediaFileType, parent)`**, passing the media type and connecting `onItemSelected(int)` back to their playback selection. It is a shared list/folder overlay, not a separate launcher app. See the [application reference](APPLICATIONS.md) for each owner's entry button and playback controls. `PlayListDlg` stores the passed type and creates a matching `MediaDatabase` and `PlayListItemDelegate`.

| Control/state | Behavior | Persistence / evidence |
| --- | --- | --- |
| File/folder rows / `listView` | A valid row whose record ID converts to a negative integer navigates into that folder; file rows highlight the selection, find the matching global playlist ID, emit `onItemSelected(globalIndex)` and hide the overlay. | Selected index/current folder/list data are object memory; owner persistence is separate. `0x5fb84`. |
| Folder navigation | `enterFolder` loads current-path file data and updates model; `getParentFolder` supports parent path. `setSelectIndex` clamps a global selection and enters its containing folder. | No rename/delete/create/move-file UI exists here. |
| Vertical scrolling | Pixel scrolling and FlickCharm, visible-as-needed vertical scrollbar, hidden horizontal scrollbar. Scrollbar value change resets configured auto-hide to 5,000 ms. | Transient scroll state; `0x5f840`, `0x5d9c8`. |
| Arrow-key focus | Two backward arrow codes decrement and two forward codes increment the current row; wraps first↔last. This changes focused row; activation still uses the list's click/selection signal path. | No file write; `0x5dcf0`. |
| Open/show | Raises/activates dialog and focuses the list; initialization creates media DB, model/delegate and emits `playListInited`. | Runtime data. Raw Ghidra member inference in `setVisible` is provisional. |
| Outside click / idle | Constructor configures outside-click hide and a 5-second auto-hide timer. The local `onAutoHideTimeout()` is empty; timer mechanics are inherited from MsnDialog. | No playback stop is performed by this class just because the overlay closes. |
| No mounted disk | `hasDiskDeviceInserted(true)` shows TipsDialog and returns false. English label: **“No USB device detected!”** (source “No USB Device Insert!”). Hides loading overlay; tip auto-hides after 1,500 ms and allows outside dismissal. | Entry requires owner's disk check; not unconditional on every show. `0x5dcac`, `0x5d9e0`. |
| Media scan/loading | LoadingDlg label **“Scanning media files...”**. Shown while lists are empty during relevant disk states; hidden on refresh/completion/removal paths. Loading/no-disk overlays hide each other. | Backend scan state, not a saved setting. `0x5db84`, `0x5f6cc`, `0x5f780`. |
| Disk insert/remove/refresh | Reloads media records and current folder; handles numeric disk states 0–3. A state-2 update can refresh while owner visible; numeric enum-to-hardware names remain to be confirmed. | Reads media database/filesystem; no media-file write shown. |

Unknowns: exact row icon/type/column layout belongs to `PlayListModel`/`PlayListItemDelegate` and is not reconstructed by this selected pass; exact supported media extensions and metadata semantics are backend/owner details. Owner-specific list placement, first activation and persistent resume position require the application-reference evidence. No successful media selection should be inferred from an empty simulator list.

### MCU update confirmation/progress/failure

Entry: `UpdateDialog::showUpdateDlg(foundFile)`; caller supplies whether an update file was found and connects `acceptUpdate`/`rejectUpdate`. This is a shared MCU update workflow, separate from the main firmware-image updater. **Only static inspection was performed; no update action was invoked.**

| State/control | Text and behavior | Persistence / evidence |
| --- | --- | --- |
| Title / `txtTitle` | **“MCU Update”**. | Static translated label. |
| Found-file confirmation | `foundFile=true` resets progress state to -1; text **“MCU upgrade file found, do you wish to update?”**; progress hidden; OK and Cancel visible; OK focused. | Source label “Find MCU upgrade file, will update MCU?”; `0xa1f24`. |
| No-file state | `foundFile=false`: **“No MCU upgrade file found!”**; progress and OK hidden; Cancel visible/focused. | No automatic filesystem search occurs inside `showUpdateDlg`; caller supplies result. |
| OK / `btnOk` before completion | Hides buttons, calls `updatePercent(0)`, then emits `acceptUpdate`. The connected owner performs the actual update. | External side effect can follow; not a benign preview. `0xa248c`. |
| Progress / `progressBar`, `txtContent` | Stores reported progress and shows bar; text **“Upgrading MCU, please do not power off!”**. Values below 100 hide both buttons. | Runtime update state, not a setting. `0xa2114`. |
| Completion | Reported value ≥100 sets **“Upgrade MCU successful.”**, shows/focuses OK. OK closes when stored progress is exactly 100. | Caller should provide the expected 0–100 range; greater-than-100 handling is not normalized here. |
| Failure / `txtContent` | Default **“Upgrade MCU failed!”**; failure code 1: **“Update failed, please reboot and try again!”**; code 2: **“Read upgrade file failed!”**. QString overload displays caller-supplied message. | These setters change text only; they do not themselves reset progress or restore buttons. Recovery presentation therefore depends on caller state management. `0xa22dc`, `0xa2470`. |
| Cancel / `btnCancel` | Rejects/closes and emits `rejectUpdate`. | Does not establish cancellation of an already-running flash; button is hidden during normal progress. `0xa251c`. |
| Back / show/hide | Back events disabled in constructor. `back()` additionally refuses while `isUpdateing()` (stored progress != -1). Showing locks system reboot through `LockRebootSystem`; hiding unlocks it. | Runtime guard, not a persisted setting. `0xa2560`, `0xa2eec`. |
| Temporary copy helper | Existing input is copied to `/tmp/mcuupdate/<filename>`; an existing target is removed first. Returns copied path on success, empty result on failure. | **Writes temporary files**; does not itself prove flashing. `0xa25d0`. |

Exact file-selection trigger, extension rules, connected flasher, progress producer and power-loss/recovery behavior remain outside this shared dialog.

### Air-conditioning status overlay

Entry: vehicle/MCU owner populates and shows `AirConditionDlg`. Constructor attaches it to the shared window manager, places it in a bottom strip 100 pixels high at the current app width, enables outside-click dismissal and a 3-second auto-hide, and reads `EnableAircondition` (default 1). The class allows show only when that value equals 1; it can still hide an already-visible overlay when disabled. No launcher menu entry is implemented by this class.

All interactive-looking elements below are **QLabel indicators**. The selected implementation updates text/artwork/layout visibility; it does not send air-conditioning commands or persist vehicle settings.

| Indicator/state | Behavior |
| --- | --- |
| `txtLeftTemp`, `txtRightTemp` | Two supplied temperatures; float overload formats numeric values, substitutes **LO** below configured minimum and **HI** above maximum. Defaults are 17 and 31; `setTemperatureRange` replaces limits. QString overload permits caller-provided values/units. |
| `imgCircMode` | Input 0 selects outside (`wai`), 1 inside (`nei`), `0xff` automatic (`autoxunhuan`); unsupported/empty mapping hides the indicator. |
| `imgMode`, `imgModeRight` | Left/right airflow images; extended value 0 uses `auto.png`, others use `dir<value>.png`. Basic 0–5 direction API maps through `2,3,1,0,5,4`; invalid basic values map to automatic 0. |
| `imgAirVolume` | Levels 1–8 select matching `fengliang1`…`8` artwork; `0xff` or enabled auto mode selects `fengliangauto`. Unsupported levels hide when no image name is selected. |
| `txtACMode` | **A/C**; setter changes active/inactive styling; visibility independently configurable. |
| `txtPTCMode` | **PTC**; setter changes active/inactive styling; separately shown/hidden, hidden initially. |
| Defrost mode | Replaces main direction image with `defrosting.png`. |
| `layoutAirOn`, `layoutAirOff`, `imgAirOff`, OFF label | `setAirConditionEnable` swaps active HVAC fields against the off presentation. Source off text is vendor spelling **“0FF”** (leading zero). |
| `modeRightSpace` | Spacer accompanying optional right-direction layout; not a button. |

Unknowns: actual CAN/MCU caller paths, vehicle-specific enum semantics, temperature units, when the overlay is triggered and hardware values. This status overlay provides no evidence of a touch climate-control feature.

### Generic option picker

Entry: caller constructs `OptionListDialog`, supplies `setSelectTitle(title)`, `setSelectOptions(QStringList, selectedIndex)` and uses its modal/result mechanism. It contains `txtTitle`, `listView` and **Cancel** (`btnCancel`). Options/labels come from callers; there is no global fixed options list.

- `setSelectOptions` loads the string model, marks the selected item through `OptionListDelegate`, focuses that index and remembers it. `updateDataList` replaces strings without defining a new persistent choice.
- A row click stores its row as selection, accepts the dialog, then hides it if still visible. Cancel sets selected index to **-1**, rejects and hides. `getSelectedIndex()` returns the remembered value.
- Arrow keys move current row; when navigation goes outside the range, code invokes the dialog's focus-navigation callback. It does not implement playlist-style explicit wrap. Whether focus lands on Cancel depends on the shared focus chain.
- Persistence belongs entirely to the caller consuming the result. This dialog contains no settings write.

Unknowns: which caller instances use this picker versus another control, their option lists, per-setting save timing, and exact Cancel/Back behavior if an owner overrides the generic dialog policy. Evidence: `0xa0c40`–`0xa0ef0`, `Ui_OptionListDialog::setupUi` at `0xa1304`.

### Generic confirmation prompt

Entry: caller constructs `MsnChooseDialog`, sets `labTips` using `setTipsText` and shows it through shared dialog APIs. Controls are **OK** (`btnOk`) and **Cancel** (`btnCancel`). Button visibility uses mask bit 1 for OK, bit 2 for Cancel; passing mask 3 affects both.

OK invokes `QDialog::accept` then hides; Cancel invokes `QDialog::reject` then hides (confirmed by vtable relocations). These are **result signals**, not the operation being confirmed. The caller may subsequently reset settings, remove data or run another action. The generic dialog has no persistent write. A missing prompt text or hidden button cannot identify the caller's intent.

Unknowns: caller-provided prompt/side effect and any owner-specific event override. Evidence `0x9b2c8`–`0x9b368`, generated setup `0x9b394`.

### Loading overlay

Entry: caller constructs/shows `LoadingDlg`; playlist uses it during media scan. Controls are `loadingImage`, text `txtLoad`, and optional close X (`btnClose`). Default text is **“Loading...”**, replaced by `setLoadingText`.

Show starts its animation timer at **150 ms**; hide stops it. Each timer tick advances `:/images/<frame>.png` through eight numbered frames. The close button is hidden initially; `setCloseButtonVisible` can show it. Clicking close invokes the inherited dialog reject result. No job cancellation is implemented here: a caller must connect rejection to any worker cancellation. No state is persisted.

Unknowns: per-owner cancellation semantics and completion trigger. Evidence `0x60c00`–`0x61088`; timer interval verified from ARM `0x6107c` (`r1=0x96`).

### Informational/warning tips

Entry: caller constructs `TipsDialog`, sets text and optionally image, then chooses auto-hide/outside-click policy through inherited MsnDialog APIs. The actual controls are an image label and **`txtTips`**; there is no OK/Cancel button created in this class. A `btnClose` stylesheet is present but is not evidence of a created close button.

`setTips` changes the named text label. `setTipsImage` loads the supplied pixmap; on success it shows the image label with a border-image style; empty/failed images hide it and clear style. Resize centers the panel in the shared screen. There is no class-local persistent write or universal timeout: playlist sets 1,500 ms, other callers may choose another value. This is how a generic message can become a warning/no-disk overlay; a label-specific “WarningTipsDialog” class is not defined here.

Unknowns: caller message, severity, timeout and dismissal requirements for each use. Evidence `0x72790`–`0x72a80`.

### Shared resource candidate order

`MsnMainWindow::getResourceName()` at `0x65f94` obtains app name, current window dimensions, product `ResourceName` and closest resolution code. For a nonempty resource product, it tries `/msnprofile/resources/<app>-<product>-<actualWidth>x<actualHeight>.rcc`, then closest named resolution, then the grouped resolution fallback (codes 2/3→2, 4/5→4, otherwise→1). If product candidates do not exist, it clears that result and forms `/msnprofile/resources/<app>-<groupedResolutionName>.rcc`. The launcher wrapper checks existence and substitutes `Launcher-Box` for `Launcher` when absent. This clarifies why an existing Box-P260 product RCC wins while generic Launcher-Box resources support fallback. Exact resolution enum names remain defined by shared `getSResolutionName` outside this bounded pass.

## Qualification limits

This native reference does not establish compatibility with every product or
resolution. Physical rotary/vehicle input, connected phone projection, audio,
MCU effects and reverse transitions need hardware verification. Microphone gain
belongs to the capture/backend path, not this plugin.

The per-function address catalogue from the original analysis (about 100
entries, mostly constructors, Qt metadata and empty stubs) has been dropped; the
sections above keep every finding it supported.
