# Simpler settings tree, and the kept settings survive a power-off (2026-12-09)

Status: **built and tested on the host only**. Nothing was installed on the unit; the UI change is a
proposed patch for the fork (`patches-proposed/ui-0036-...patch`, notes in `ui-0036-notes.md`), the
boot side is in this tree. What must be checked on the car is in the last section.

**Revised the same day (ui-0037, `ui-0037-notes.md`)**: after flashing, the owner asked for all the
MCU's reverse settings back. All six are on the Car page again, for every user. The rest of the tree
is as ui-0036 made it. ui-0037 is built and tested on the host only.

Two changes the owner approved after the settings review:

1. the settings pages show only what does something on this unit, in five sections;
2. the rows of LIVI's configuration that stay on those pages keep their value across a power-off.

## 1. The tree

Screens (simulator, 1280x480, `OPENP2000_PROFILE=p2000`): `screens-openp2000/6-simpler-settings/`;
Car and Developer as they are since ui-0037: `screens-openp2000/7-all-car-settings/`.

| Section | Rows | Where the value lives |
| --- | --- | --- |
| Devices | paired phones | LIVI `devices.json`, BlueZ (NAND state, as before) |
| CarPlay | Auto Connect, Phone Appearance, Music volume, Navigation volume, Voice assistant volume, Call volume | LIVI `config.json` + `ui-settings.conf` (section 2) |
| Car | Automatic on reverse gear | LIVI `config.json` + `ui-settings.conf` |
| | Reverse camera (MCU 0x83), Reverse condition (0x8A), Front camera time out (0x84), Dedicated right view (0x87), Reverse Guidelines (0x93), Reverse radar (0x94) | `car-settings.conf` (NAND state, as before), sent to the MCU at once |
| Audio | Equalizer, Call quality | `dsp-eq.conf`, `call-audio.conf` (as before) |
| System | About, Web interface, SSH access, Restart System | `webui.conf`; SSH state; nothing |

Developer page (unchanged way in: `/etc/openp2000/developer.enable` or
`/var/lib/openp2000/developer.enable` exists, or `OPENP2000_DEVELOPER=1`; no row leads to it):
what it had, plus, under their old sections, **car name** (General > Connections), **fuel type**,
**steering wheel position** and **CarPlay dock** (Car). No MCU row is there.

The six MCU rows show these values until one is changed (the image's default,
`rootfs-nand/car-settings.conf`; since ui-0037 the UI's own fallback is the same):

| Row | Default |
| --- | --- |
| Reverse camera (0x83) | 1, After loading Track |
| Reverse condition (0x8A) | 2, Gear Position |
| Front camera time out (0x84) | 0, 0S |
| Dedicated right view (0x87) | 0, Off |
| Reverse Guidelines (0x93) | 1, On |
| Reverse radar (0x94) | 1, On |

At 1280x480 six of the seven Car rows fit; Reverse radar scrolls into view with the knob.

### Why each row is where it is

| Row | Before | Now | Why |
| --- | --- | --- | --- |
| Auto Connect | General > Connections | CarPlay | the one connection choice a driver has |
| Phone Appearance | Appearance | CarPlay | it is the phone's picture (day/night/auto), not this UI's look |
| Music / Navigation / Voice assistant / Call volume | Audio ("Music", "Navigation", ...) | CarPlay, named "... volume" | they are the CarPlay session's stream levels; on a page that is not called Audio the name has to say volume |
| Automatic on reverse gear | Car | Car, first | unchanged; the reverse rows are together now |
| The six MCU rows (0x83, 0x8A, 0x84, 0x87, 0x93, 0x94) | Car > Car Setting | Car, stock order | the owner wants every reverse setting the MCU offers (ui-0037) |
| Equalizer, Call quality | Audio | Audio | unchanged; Audio is now only these |
| Restart System | System, second | System, last | the one row that does something drastic is not between About and Web interface |
| CarPlay Dock, Steering wheel position | Car | Developer > Car | `carplay-config.sh` writes both into config.json at every start from the stick's settings (`CP_DOCK`, `CP_HAND`): a change on a page lasted until the next start only |
| Fuel Type | Car | Developer > Car | set once for the car |
| Car name | General > Connections | Developer > General > Connections | written at every start by `carplay-config.sh` ("OpenP2000") |
| Speed unit, Temperature unit | Car | hidden | no effect on this unit (no gauges, no climate data) |
| Wireless CarPlay switch | General > Connections | hidden | wireless CarPlay is all the unit does; `carplay-config.sh` writes `true` at every start |
| Start page | General | hidden | no effect on this unit |
| Language | General | hidden | no effect on this unit |
| DAB+ (4 rows and the station list) | General > DAB+ | hidden | no effect on this unit (no receiver) |
| System Sounds volume | Audio | hidden | no effect on this unit |
| Dark Mode, Overlay Messages | Appearance | hidden | no effect on this unit |

"No effect on this unit" is the finding of the settings review the owner approved; it was not
measured again here. Hidden means not shown: LIVI's code, schema files and configuration keys are untouched, core keeps
the value it has, and `OPENP2000_PROFILE=full` shows LIVI's whole tree. The Car Setting file always
holds all six MCU lines.

General and Appearance are empty and therefore gone; Video was already.

### How (the fork, `settings/profile.rs`)

The profile already rewrote LIVI's tree from lists (`DROP`, `DEVELOPER`, `MOVE`). Added: `PAGES`
(a top-level page of the unit's own: CarPlay, after Devices), `MOVE` now sends a row to a page in a
given order, `LAST` (Restart), `LABELS` (the four volume names). The MCU rows on Car are the
Car Setting page's own nodes; `car_setting::is_page` also answers for a page showing some of them,
so the Car page gets the MCU values and the "sent / not sent" note in its title. Without the
profile (a desktop) nothing changes.

## 2. Kept across a power-off

### The problem

`config.json` holds the access point's passphrase, is written anew by `carplay-config.sh` at every
start and is deliberately not in the NAND state (`persistent-state.md` section 5). So a row of core's
configuration changed on a page was back at LIVI's default after the next start.

### Design chosen: a small file of the UI's own, merged at boot with a whitelist

```
settings page -> core (as before: applies at once, writes its config.json)
              -> settings/kept.rs: /newroot/var/lib/openp2000/ui-settings.conf   (the UI, 1.5 s later)
p2000-state flash-sync -> the state partition                                    (within 5 s, if different)
next start: state copied in -> carplay-config.sh ui_settings -> config.json      (valid lines only)
```

Why this and not the alternatives:

- **Not config.json in the state**: it holds the passphrase, and one bad stored key could stop
  CarPlay. Here only seven keys can ever come back, each checked against a fixed list of values.
- **Written by the UI, not by livi-core**: the UI already sees every change a page makes
  (`Controller::change`), so the fork diff is one module and one call; core is untouched and need
  not restart. The cost: a change made some other way than on a page is not kept.
- **No command is spawned**: the UI writes the file itself (the UI runs outside the root with the
  initramfs BusyBox only; an earlier start failed on a missing `nice`).

### Keys and values (the same list in `settings/kept.rs` `KEYS` and in `carplay-config.sh`)

| Key | Row | Values | LIVI's default (no line) |
| --- | --- | --- | --- |
| `autoConn` | CarPlay > Auto Connect | `true`, `false` | `true` |
| `appearanceMode` | CarPlay > Phone Appearance | `auto`, `day`, `night` | `auto` |
| `audioVolume` | CarPlay > Music volume | 0 to 1, at most two decimals (the UI writes `0.60`) | 0.95 |
| `navVolume` | CarPlay > Navigation volume | same | 0.95 |
| `voiceAssistantVolume` | CarPlay > Voice assistant volume | same | 0.95 |
| `callVolume` | CarPlay > Call volume | same | 0.95 |
| `autoSwitchOnReverse` | Car > Automatic on reverse gear | `true`, `false` | `true` |

The file has a line only for a key that was changed on a page at least once, in this order, under
two comment lines; about 250 bytes with all seven. Every other key of config.json is what the boot
script writes, as before. `carplay-config.sh` writes none of these seven itself, so no key appears
twice.

A volume of 0 is a valid kept value (the slider reaches it); it is the user's choice and the page
shows it.

### Write side (`settings/kept.rs`, fork)

- Active only with `OPENP2000_UI_SETTINGS_FILE` (set by `p2000-autostart` `ui_start` to
  `$ROOT/var/lib/openp2000/ui-settings.conf`); on a desktop and in the simulator nothing is read or
  written.
- A change of a listed key with a value of its list is noted; anything else is not kept (logged).
  The file is read once, at the first change, so lines of earlier sessions stay.
- **One write 1.5 s after the last change**, on a helper thread, and only if the text differs from
  the file's: turning a volume through 35 steps is one write (model test), ten steps in the
  simulator are one write. Temporary file in the same directory, `fsync`, rename.

### Wear and the state write rules (`persistent-state.md` section 4)

The UI writes into the RAM overlay; the flash is written by `p2000-state flash-sync`, unchanged:
every 5 s it compares (`cmp`) and copies a changed file (`.new`, rename) to the `-o sync` UBIFS. So
one settled change is one small file write (a few 2 KiB pages) at most once per sync period. Changing
a volume ten separate times in a drive is ten such writes; the estimate there (one save every 5 s
for two hours a day is about 4 erases per block per day) covers that many times over. A change is on
the flash at most about 7 s after it was made; a power cut inside that window loses that change only.

### Read side (`rootfs/outer/carplay-config.sh`, `ui_settings`)

- Runs at every start as before (`p2000-autostart` step 6, and the late Wi-Fi path), after init
  copied the state files into the root.
- `UI_SETTINGS` (default `/newroot/var/lib/openp2000/ui-settings.conf`): not there, config.json is
  **byte for byte** what the script wrote before (golden text in the test).
- Whitelist in the script itself: the seven keys, exact values by `case` patterns (no arithmetic, no
  `eval`, the file's text is never run or printed into JSON unchecked). Ignored, each with a note:
  an unknown key, a value outside the list, a line without `=`, a file that is not a regular file
  or is longer than 1024 bytes. The last valid line of a key counts. Nothing of it is ever an
  error: a damaged file costs the kept settings, never CarPlay.
- The valid lines go between the generated values and the last two lines, in the fixed order.
- Notes: stderr and `/run/p2000-ui-settings.log` (`UI_SETTINGS_LOG`; the autostart discards the
  script's output). The last note is `applied: key=value ...`. Written only when the file exists.
- BusyBox ash only (`wc`, `tr`, shell built-ins). The function's body is a subshell, so none of
  its variables or options reach the caller.

`install/nand-root.sh`: `var/lib/openp2000/ui-settings.conf` added to `NAND_STATE_COPY`
(`state_path_ok` allows it; it holds no secret).

## 3. Tests (host; nothing on the unit)

| What | Where | Result |
| --- | --- | --- |
| `carplay-config.sh`: no file = old output byte for byte; the seven keys; other keys (17 lines); bad values (28, with JSON and shell text, CR LF); mixed; last valid wins; too long, 1024 bytes exactly, directory, random bytes, unreadable; notes; passphrase never printed; subshell keeps the caller's variables and `set -eu`; same key list as the UI's | `rootfs/test-carplay-config.sh`, host `sh` (macOS) | 35 ok, 0 failed |
| the same under the initramfs BusyBox (ash, applet links as the whole search path) | the same in `p2000-k419:0.3` | 35 ok, 0 failed (one of them the unreadable-file case, skipped as root) |
| `NAND_STATE_COPY` has the file, the UI's environment and the script name the same path | `install/nand-test.sh` | 130 ok, 0 failed in `p2000-k419:0.3`; on macOS one older check fails (migration old-only, `wc -l` padding), with or without this change |
| autostart | `initramfs/autostart-test.sh`, `install/autostart-test.sh` in `p2000-k419:0.3` | 37 ok, 48 ok |
| Python tests | `python3 -m unittest discover -s tests -q` | 50 ok (1 skipped) |
| UI model: the tree, the hidden rows, CarPlay and Car pages, Developer rows; kept keys are core's and are the P2000 rows; values; one write per turn | `cargo test -p livi-ui-model` | 151 ok |
| simulator tests | `cargo test -p livi-ui --example openp2000_simulator --no-default-features` | 47 ok |
| simulator `--check`: default, `OPENP2000_PROFILE=p2000`, `OPENP2000_PROFILE=full` | | pass, pass, pass |
| `cargo test -p livi-ui --bins -j2` | | 9 ok |

With ui-0037 the four UI suites were run again with the same counts (151, 47, three `--check` passes,
9). Not run: the armv7 musl build and its qemu `--check`, `rootfs/check-inside.sh` (needs the built
image; its `carplay-config.sh` checks use no settings file), anything on the unit.

## 4. To check on the car (after the patch is in the fork and a new image is installed)

1. **Guidelines off really hides them**: Car > Reverse Guidelines Off, reverse gear: no guide
   lines; On: back. The same for **Reverse radar** and the parking sensor drawing. The title must
   say "Car - sent".
2. **Volume rows are audible**: with music playing, CarPlay > Music volume down: quieter at once;
   the same for navigation prompts, Siri and a call. (If a row changes nothing on this unit's audio
   path it should be hidden too.)
3. **Values survive a cold start**: set Auto Connect off, Phone Appearance Night, one volume to
   about 60 %, Automatic on reverse gear off; wait 10 s; ignition off until the unit is off; start:
   the pages show the same values, `/run/p2000-ui-settings.log` says `applied: ...`, CarPlay does
   not auto connect, the phone's picture is dark.
4. **A cut right after a change** (within about 5 s) loses that change only and nothing else.
5. **Developer page** still opens only with its flag. **Car** shows all six MCU rows with the
   values above (or those kept from before); a change shows "Car - sent". Whether Front camera time
   out and Dedicated right view do anything on this car is not known (the settings review found no
   front or side camera).
6. Phone Appearance "Auto" with the headlights: unchanged behaviour.

## 5. Open points

- `README.md` shows the settings page of the old tree (`4-no-maker-marks/settings.png`) and says
  "Car settings kept across power-offs: confirmed on the car". Both stay true until this is
  installed; after the car check the picture can be replaced and the row widened.
- A unit that already has a state keeps working: without `ui-settings.conf` everything is as before.
- Changes made to core's configuration by another client than the UI's pages are not kept
  (whether the web interface can change one of the seven keys was not checked).
