# First-start setup, the live Wi-Fi country switch and the clock (2026-12-15)

Status: **built, not confirmed on the car.** Simulator and offline tests only.
Branch `feature/wired-wifi-setup`; LIVI fork patch
`patches-proposed/openp2000-0011-*.patch` (fork branch
`openp2000/wired-wifi-setup`, on 0010).

## 1. What the owner sees

At a start, until the setup has been finished once, the P2000 UI shows a
setup over the home page:

1. **Welcome.** OpenP2000 is experimental open source software; the driver's
   attention comes first; the reverse view and the parking sensors are aids
   and can be wrong, late or missing (the wording of `docs/SAFETY.md`).
   Buttons Continue and Later. Later closes it for this start only.
2. **Country.** "Where is the car driven?": the rows of the in-car table
   (`/lib/p2000/wifi-country.tab`, `install/wifi-country.tab`) by name, each
   with its band ("Wi-Fi 5 GHz" / "Wi-Fi 2.4 GHz"), and "Other / not listed"
   last (row `00`). The focused row's note from the table is shown on the
   left. Knob: turn = one row, tilt up/down = the previous/next first letter
   (wrapping; "Other" is its own last group), push = choose. Touch: a row, a
   letter strip beside the list, the back chevron. The list opens on the
   saved country. Left out at the first start when a country is already set
   (from the web interface); always there when run again from Settings.
3. **Clock.** "The clock is set from your iPhone each time CarPlay
   connects. This unit keeps no time while the car is off: the clock stays
   blank until CarPlay connects." With a phone's time known, "Now HH:MM, from
   your iPhone." No manual entry.
4. **Done.** The country, what happened to the Wi-Fi (below), "Settings >
   System > Setup runs this again."

Back (and the chevron) goes one step back. Home does nothing while the setup
is open. Settings > System > Setup shows the country in use ("Australia:
Wi-Fi 5 GHz"), what the access point runs now (`/run/p2000-ap.info`) and
"Run again".

Pictures of every step from the simulator's `--check`
(`setup-welcome.png`, `setup-country.png`, `setup-country-us.png`,
`setup-time.png`, `setup-done.png`, `setup-done-later.png`,
`setup-done-session.png`, `setup-settings.png`) are build output, not kept.

## 2. Files and one source of truth

| File | Written by | Read by |
| --- | --- | --- |
| `/lib/p2000/wifi-country.tab` (initramfs) | the image | flash carry, web interface, UI |
| root `/var/lib/openp2000/wifi-country.conf` (`country=XX`) | web interface, UI setup | flash carry (state copy), web interface, UI, `p2000-wifi-country` |
| root `/var/lib/openp2000/setup.conf` (`done=1`) | UI setup (on reaching Done) | UI at start |
| `/run/p2000-ap.info` | flash carry, `p2000-wifi-country` | web interface, UI's Settings page |

The UI checks the table's rows exactly as `flash-carry.sh` `fc_row` and
`webui/src/wifi.c` do (band 2.4 with channel 1, 6 or 11, or band 5 with
channel 36, cap `-`, first row of a code wins), reads the setting as
`fc_country` does (first `country=` line, CR stripped, `00` or two capitals,
a plain file of at most 256 bytes), and writes it as `wifi.c` does (a new
file opened with O_CREAT|O_EXCL in the same directory, flushed, renamed;
0644). Both files are in `NAND_STATE_COPY` (`install/nand-root.sh`), so
`p2000-state flash-sync` copies them to the state partition within 5 s and
`state_flash_up` puts them back before the UI starts. The UI's default paths
are the root's (`/newroot/...`, the autostart's fixed `ROOT`); the autostart
itself is unchanged, so the pinned spike kernel, whose initramfs carries it,
stays bit for bit (`OPENP2000_WIFI_COUNTRY_FILE` and `OPENP2000_SETUP_FILE`
move them for tests).

Shown once: the record is written when Done is reached. A unit updated from
0.3.0 has no record, so it shows the setup once; if its owner had already set
a country in the web interface, without the country step.

## 3. The live Wi-Fi switch: can hostapd be switched safely?

Yes, with conditions, and only through a new tool:
`/bin/p2000-wifi-country apply` (`install/p2000-wifi-country`, in the NAND
initramfs). The UI calls it on reaching Done, only if a country was chosen in
this run, and only while core reports no phone session (`sessions.active`
null and no phone shown). It answers one line:

- `applied`: the access point runs with the new settings.
- `unchanged`: country, band and channel already run (nothing restarted).
- `later <why>`: the next start applies it. Why: init's network start has
  not finished; there are no carry settings; the watcher is in a recovery
  step; the access point is not up; a station is associated (from hostapd's
  log since the access point last came up: AP-STA-CONNECTED without a later
  AP-STA-DISCONNECTED; a count only, no address printed or logged); another
  call runs; or the change is to "no country" from a country (hostapd sets a
  regulatory domain but never clears one, so only a start does).
- `failed ...`: the new settings did not come up within 20 s; the old
  hostapd.conf and ap.info are put back and hostapd restarted on them, or, if
  even that fails, the watcher takes over. The saved country stays, so the
  next start tries it again.

The switch is exactly the pieces the boot and the watcher already use:
`fc_ap_apply` (the band keys of `/carry/hostapd.conf` replaced, 0600, and
ap.info), then the watcher's step 1 (`ww_kill hostapd`, `ww_ifup`,
`ww_hostapd_start` with its essential-settings fallback), then a wait for
`AP-ENABLED`. While it runs the watcher is held off with
`/run/p2000-wifi-watch.off` (only if that file was not there already; removed
afterwards), with a one-second pause after creating it so that a watcher step
that was just starting shows as "recovering". A `mkdir` lock keeps two calls
apart.

Never during a CarPlay session: the UI does not call the tool while a session
exists, and the tool refuses while any station is associated (a wireless
CarPlay phone is one). The Done step then says "Wi-Fi changes to X at the
next start: CarPlay is running." (or the tool's reason).

What the phone sees after a live switch: the same SSID and passphrase. LIVI's
helper tells the phone the live SSID and channel (`livi_wifi::on_air` on
wlan0) at each session start. The LIVI config.json `wifiType`/`wifiChannel`
that `rootfs/outer/carplay-config.sh` wrote at this start still describe the
old band until the next start; the helper only falls back to them if it
cannot read wlan0. Not checked on the car.

Never confirmed on the car: a live hostapd restart on rtw88, a 2.4 to 5 GHz
change on a running wlan0, the regulatory domain set by hostapd mid-run.
`install/wifi-country-apply-test.sh` covers the logic on a fake unit (23
checks, also under BusyBox ash).

The web interface is unchanged: it still saves for the next start and never
touches the radio.

## 4. The clock and the time

Findings (fork source and this repository, 2026-12-15):

- **Did the UI clock show local time from the iPhone's offset?** No. The
  P2000 UI (`openp2000_simulator`) set its top bar's clock once, to a fixed
  "11:05", and never changed it.
- **Before a phone connects?** The same "11:05".
- **Is there an RTC; is time kept across car-off?** No. The 6.12 kernel is
  built from `allnoconfig` plus the list in `inner.sh`; there is no
  `CONFIG_RTC_*` anywhere in `kernel-boot/k612`. Nothing saves the time
  (no fake-hwclock). Every start begins at the Unix epoch. The vendor system
  ran `hwclock -s`, so its 3.4 kernel had an RTC driver; whether that clock
  is battery-backed and which chip it is has not been looked at.
- What sets the time: at each CarPlay session the phone sends its time and
  UTC offset (iAP2). LIVI's helper steps the system clock to the phone's UTC
  time (`livi-helper-stack/src/clock.rs`, log line `[cp] device time: system
  clock stepped by ...`). Core publishes the offset as
  `system.utcOffsetMinutes` (it does not set a time zone: there is no
  `/usr/local/lib/livi/livi-set-time.sh` on the unit, and the root has no TZ).

Fixed in patch 0011 (a small gap): with `--core` the top bar shows UTC plus
that offset as HH:MM once the system clock is past 2026-01-01 and an offset
is known, and nothing before. The UI keeps the last offset in memory (core
never clears it) and wakes once a minute for it. `--check` and the
interactive mode keep the fixed time for repeatable pictures.

Follow-ups, not done: an RTC driver for this SoC (if the board's clock is
battery-backed) would give a time before the phone connects; saving the time
at shutdown would only give a stale one. Daylight-saving changes during a
drive follow the phone only at the next session.

## 5. CarPlay, reverse and the setup

- **Reverse** stays over the setup: the setup page is drawn only while the
  reverse view is not (`ui/app.slint`), the `--core` loop already drops key
  presses while reversing, and the setup ignores keys and touch while
  `ReverseState.shown`.
- **A phone that connects during the setup** gets CarPlay as before: the UI
  still asks core for the projection when a session starts, core puts it in
  front, the UI opens the projection page and the setup waits behind it,
  keeping its step and focus. Keys go to the phone. When the UI comes back
  (long Back, the phone's OEM icon, the session ending) the setup is shown
  again where it was. A setup that reaches Done while the session exists
  saves the country and switches nothing.
- The connecting overlay and the volume overlay stay above the setup.

## 6. Tests that ran (offline)

- Fork: `cargo test -p livi-ui-model` (237, new: table, saved value, write,
  record, Run again), `cargo test -p livi-ui --example openp2000_simulator
  --no-default-features` (61, new: flow, letters, touch, clock, Wi-Fi text),
  the simulator's `--check` with `setup_checks` (knob, touch, shown once,
  country already set, Later, reverse during the setup, a phone connecting
  during the setup, no switch during a session, Run again from Settings),
  `ui-0003-setup-smoke.py` against the `--core` loop with a fake core (pass),
  the other crates of `platform/p2000/build.sh tests` (pass). `ui-0001` and
  `ui-0002` smoke: the same failures before and after (stale expectations
  from the earlier series).
- Repository: `install/wifi-country-apply-test.sh` (new, 23 checks; also
  under BusyBox ash and dash), the CI shell suites, the web interface tests,
  the Python tests.

## 7. Car test plan (owner; each step needs the owner's go)

1. Install the image. At the first start the setup shows over the home page.
   Turn and push through it with the knob; check Back and Later.
2. Country step with no phone on the Wi-Fi (phone Wi-Fi off, or not yet
   paired): choose the car's country. Done should say "Wi-Fi now runs on ..."
   (or "already runs on"). `/var/log/wifi-country.log` in the initramfs and
   `/run/p2000-ap.info` show the switch; the web interface's Wi-Fi page shows
   the new band.
3. Join the phone: CarPlay starts on the new band without pairing again.
4. Settings > System > Setup > Run again with CarPlay running: choose a
   country with another band. Done must say "at the next start: CarPlay is
   running", and CarPlay must not drop. Next start: the new band.
5. Start a CarPlay session while the setup is open: CarPlay takes the screen;
   leave it (long Back): the setup is back on the same step.
6. Reverse gear while the setup is open: the reverse view, nothing of the
   setup; out of reverse: the setup as it was.
7. Clock: blank after a cold start; after CarPlay connects it shows the
   phone's local time and changes with the minute. The helper's log has
   `device time: system clock stepped`.
8. Next cold start: no setup (the record was kept in the state partition).
