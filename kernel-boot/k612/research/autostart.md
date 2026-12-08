# The unit's own start-up after the kernel (autostart)

Date 2026-11-24. Designed, built and checked offline; **nothing here has run on the unit.** Labels:
**[built]** built or run here (scripts with stubs, containers, qemu), **[read]** read in code or logs
(file:line), **[inferred]** reasoning only the unit can settle, **[unit]** needs the unit.

## 1. Goal and result

Before: after the kernel jump every step was done by `unit.sh carplay-612` from the Mac (module uploads,
console, services, LIVI binaries and config, key bridge, core, then the UI). The screen stayed black until
CarPlay video started, Bluetooth became discoverable about 106 s after the jump.

Now: init starts `/bin/p2000-autostart` (initramfs) in the background as soon as the stick root is
mounted. It needs no Mac and does, in this order: LCD driver, console/framebuffer preparation, **the
OpenP2000 UI first**, the Bluetooth, MFi-bus and sound module groups (from the kernel's own initramfs),
the stick-root services, the decoder modules, LIVI's configuration from a settings file on the stick,
the key FIFO, LIVI. `unit.sh up-612` waits for it and prints what it did. Kill switch:
**`p2000.autostart=0`** on the kernel command line (`CP_MANUAL=1` on the jump adds it to `CL612`), or a
file **`p2000-autostart.off`** in the stick's top directory.

Estimated (not measured) after the jump: home screen at about 12-14 s, Bluetooth discoverable at about
30-35 s, CarPlay video once the phone has connected (section 4).

## 2. Why the screen was black until CarPlay video

Two causes, one in the bring-up order, one in the UI.

1. **The UI was started last** [read]. `unit.sh carplay-612` cleared `fb0` in step 3 (zeros are
   transparent on the OSD layer, so the empty video layer showed: black) and started the UI only after
   step 8 (`carplay_ui_612`), after LIVI, and in the fifth session after a 19 MB upload of the UI
   binary. Core's log of 2026-11-24 (`logs/session-20261124/livi-core-siri.log`) shows the phone's
   session at `[core] active session #1` and `[core] openp2000-ui connected` four seconds **after** it:
   the UI came up when CarPlay was already starting, so the user never saw the home screen.
2. **The UI went transparent at the start of a session, before any picture existed** [read].
   `follow_core` in `livi-ui/examples/openp2000_simulator.rs` (fork `a7480699`) opened the projection
   page as soon as `sessions.active` became non-null (`started = now.streaming && !seen.streaming`).
   Core reports the session when the phone starts it over Bluetooth (iAP2 `CarPlayStartSession`), but
   puts the projection in front only once the phone's main video stream exists:
   `livi-core/src/projection/screens.rs: front_main` returns `Projection` only while
   `self.active().is_some_and(|s| s.video)`, and `video` is set by `CpEvent::VideoCodec`
   (`projection/cp.rs:159-162`, `sessions.rs: video_up`). The projection page is transparent while the
   phone "streams" (`ui/projection.slint:18`, `background: root.streaming ? transparent : ...`) and
   the framebuffer writer turns its pixels into holes, so between the session start and the first
   picture (several seconds: Wi-Fi join, pair-verify, auth, SETUP) the UI itself showed the empty
   video layer, and for good if the video never came.

   Not the cause: the display hold (`core_link::Hold`) ends at once when core's socket is absent
   (`Msg::Absent` on the first failed connect, `core_link.rs: connect`) and on core's first state; the
   first write after the hold is the whole frame (`UNWRITTEN`/`flush` in `snapshot`). Checked under
   qemu [built]: the ARM UI with `--core`, no core socket and a raw framebuffer writes all 614,400
   pixels opaque at start-up. Core starts with `front.main = livi` (`livi-core/src/main.rs:170-185`)
   and keeps `livi` without a session, so a UI that starts before or with core shows the home page.

**Fix (fork patch `patches-proposed/st-0001-openmmi-ui-home-page-until-the-phone-s-picture-exists.patch`):**
a new session only *asks* core for the projection (`Action::Show { main, projection }`), so that core
takes it to the front when the video arrives (the start-page behaviour a car needs); the page itself
follows `front.main`, and it is drawn as the phone's (transparent) only once the session has had a
picture (`core_link::Phone`: `Look::Connected` before, `Look::Streaming` after). Holes are written only
on the projection page, never for a pending request. A session found running when the UI starts stays
behind it, as before. `sh platform/p2000/build.sh tests` in a private clone: all suites pass, the
simulator example 27 tests including two new ones [built]. The patched UI
(`openp2000-ui-armv7` `c4cabb07…`, 19,599,036 bytes) is the one in the stick image built here.

Remaining short gap [inferred]: from `VideoCodec` (core puts the projection in front) to the first
decoded picture on `fb4`, a fraction of a second.

## 3. What runs where

| Where | What | Why there |
| --- | --- | --- |
| kernel `zImage-spike` initramfs | `init` (unchanged duties, plus starting the autostart), `/bin/p2000-autostart`, `/lib/p2000/carplay-outer.sh` and `carplay-config.sh` (the same files unit.sh uploads), the module groups `bt i2c audio media` under `/lib/modules/p2000/<group>/` with `load-order.txt` and `SHA256SUMS` | modules belong to the exact kernel; the start-up order belongs to init; BusyBox outside the stick root, like unit.sh's helpers |
| stick root `p2000-root.sqsh` | services (`openp2000-services`), LIVI (`openp2000-carplay`, `/opt/openp2000`), the UI binary `/opt/openp2000/openp2000-ui` (run outside the chroot: static) | user space that changes with the image |
| stick top directory | `p2000-openmmi.conf` (settings), optional `p2000-autostart.off` | per unit, editable on any computer, no secrets |
| unit RAM | `/run/p2000-autostart.status`, `/var/log/p2000-autostart.log`, `/run/p2000-openmmi.conf` (settings in effect), `/tmp/openp2000-ui/log` | nothing is written to the stick or NAND |

The Wi-Fi passphrase still never leaves the unit: `carplay-config.sh` takes it from `/carry/hostapd.conf`
as before. Without a carry archive there is no access point, so the autostart writes no config and does
not start LIVI (UI and services still run).

## 4. Boot sequence and time budget

Times after the kernel jump. "Before" from the stick log `run28` (2026-11-23, xz image) and core's log
of 2026-11-24 [read]; "after" is an estimate [inferred] until the unit shows it.

| Step | Before (s) | After, estimated (s) | Notes |
| --- | ---: | ---: | --- |
| init starts | 1.3 | 1.3 | unchanged |
| SSH ready (net_up, background) | 4.2 | 4.2 | unchanged |
| stick seen, FAT mounted, first write, kernel log saved | 4.7-6.4 | 4.7-6.4 | unchanged |
| stick root mounted (`root_up`) | 10.3 | about 10 | the LZ4 image may mount a little faster [unit] |
| autostart: LCD driver started | 50.4 (Mac) | about 11 | `echo 1 > .../start`, about 1 s to the pad-mux line |
| console quiet, fbcon unbound, `fb0` cleared | about 52 (Mac) | about 11.5 | `carplay-outer.sh prep` |
| **home screen** | never before CarPlay | **about 12-14** | UI exec from the stick + first frame (0.15 s CPU, `ui-startup-time.md`); page-in of the 19.6 MB binary unmeasured |
| bt modules, hci0 firmware | 66.6-67.9 (Mac) | about 13-15 | the UI's first frame and the modules share the one core |
| i2c, audio modules | about 70 | about 16 | |
| services up (D-Bus, bluetoothd, Avahi, PipeWire trio) | about 75-80 | about 20-24 | `openp2000-services start` has 0.5 s settles per daemon [read] |
| media (hantro) modules | 55.9 (Mac) | about 24 | before LIVI's codec probe |
| config, key FIFO, `openp2000-carplay start` | 87.0 | about 25 | |
| LIVI: core start to helper | 87.0-93.7 | +6.6 | section 6 |
| helper: bluetoothd restart | 93.7-101.3 | **0** | removed by the drop-in (section 7) |
| helper: profiles, power, **discoverable** | 101.3-105.6 | +4.3 | |
| `_airplay._tcp` published | 107.1 | +1.4 | |
| **Bluetooth discoverable** | **105.6** | **about 35** | |

Where the 106 s went before: about 45 s waiting for the Mac (`up-612` sleeps 20 s, polls every 5 s,
the control socket must be re-created after the jump), about 37 s of uploads and remote steps
(each module uploaded and read back over Wi-Fi, services, in the fifth session 16 MB of LIVI binaries
with `LIVI_UPLOAD=1`, config, key bridge), then 18.6 s inside LIVI before the adapter was
discoverable (7.7 s of it an ineffective bluetoothd restart).

Ordering choices:
- **Picture first.** The UI needs only `fb0` and the key FIFO. It does not wait for core: with no
  socket it draws at once and polls for `core.sock` every 100 ms (`livi-core-client` `wait_for_socket`)
  [read, built under qemu].
- **Bluetooth next.** LIVI's helper makes the adapter discoverable as soon as it runs, so everything
  LIVI needs comes before it, Bluetooth first: `bt` (hci0, firmware), `i2c` (the helper opens the MFi
  bus at its start), `audio` (PipeWire's ALSA nodes need the card when PipeWire starts), services,
  `media` (core's codec probe at start).
- **LIVI waits for the network** (at most 30 s for `/run/p2000-net.status`); it is normally long done.
- `openp2000-keys` does not run: the UI is the key reader (`openp2000-carplay start` now skips the bridge
  while `openp2000-ui` runs; without the UI, e.g. `CP_UI=0`, the bridge starts as before).

## 5. Kernel modules without a Mac

Embedded in the kernel's own initramfs, two-pass build (`k612/inner.sh`, `k612/perf/inner.sh`,
`k612/initramfs/modlist.sh`): the kernel and modules are built with the base list, then the list is
extended with the four groups from `modules/` of the same build and `make zImage` relinks (only `usr/`
and the link steps run again; the modules are not rebuilt). The perf variant starts again from the
base list (`initramfs-base.list`) and embeds its own groups, so the two variants can never carry each
other's modules.

`verify.sh` gates [built], both variants:
- every embedded module of `bt i2c audio media` byte-identical to that build's `modules/<group>/`, the
  load orders identical, `SHA256SUMS` correct, no extra files, no hand-loaded module (latency probe,
  `hx170dec`, `audio-bus`) embedded;
- the chain: `usr/initramfs_data.cpio` -> gzip `usr/initramfs_inc_data` -> contained in
  `arch/arm/boot/Image` -> `piggy_data` unpacks (xz) to that Image -> the zImage carries that
  `piggy_data`;
- `/init`, `/bin/p2000-autostart` and the two outer scripts in the cpio equal the checked-in files;
- the autostart harness (section 10) passes; the zImage stays under kboot's 7 MiB limit.

Sizes: 1,586,832 bytes of modules uncompressed (bt 731,508, audio 521,760, media 292,376, i2c 41,188),
about 0.63 MB more zImage: default `zImage-spike` 4,381,877 -> 5,008,485 bytes (limit 7,336,960);
perf variant `zImage-spike-perf` 4,529,349 -> 5,154,925 bytes with its own 1,596,816 bytes of modules
(they differ from the spike's: bt alone is 734,836 against 731,508 bytes, the reason they must never
mix). Found while building: `perf/inner.sh` had always reused the spike's initramfs cpio unchanged
(the list never changed); with a changed list kbuild regenerates it and needs the firmware and
regulatory files at the spike container's paths, which `perf/inner.sh` now provides, and the second
pass now fails loudly instead of being filtered (a first try silently kept the spike's zImage and
`verify.sh` reported NOT VERIFIED). RAM:
the module files are deleted once the autostart has loaded every group without error (about 1.6 MB
back); with the autostart off they stay, and `unit.sh` then loads the groups from there instead of
uploading them when their `SHA256SUMS` match the local build (`mods_612`).

## 6. Failure handling

- Every step checks first (LCD named `*lcd*`, group device present, UI/LIVI processes, config present)
  and acts only when needed; a lock directory (`/run/p2000-autostart.lock`) stops a second instance. A
  failed step is written as `failed (...)` and the next steps still run; the last line is
  `done <number of failed steps>`. Module files are kept when anything failed.
- No stick root: nothing starts. LCD failure: no UI, the rest runs. No carry archive: no config, no
  LIVI. A module group that does not appear within 10 s is reported.
- The UI and LIVI are not supervised (no restart loop) [design choice: a crash loop on one core would
  cost more than it saves; unit.sh restarts them]. Settings errors never stop the boot: unknown keys
  and bad values are reported by key name and ignored.
- init itself is unchanged in what it does and still goes quiet; the autostart is a child process
  (init reaps it).

## 7. Bluetooth timing in LIVI and what was changed

From core's log of 2026-11-24 and the code at fork `a7480699` (paths under `native/crates/`) [read]:

- **87.17 -> 92.70 s, core before the helper (5.5 s).** In `livi-core/src/main.rs:216-267`, after
  `listening`, core awaits `udev_rule::ensure`, `kiosk_unit::ensure` and `host_output::prepare`
  (a session-bus call to Mutter capped at 3 s, `host_output.rs:71-90`, `TOOL_TIMEOUT`) before
  `Services::start` spawns the helper (`services.rs:121-160`, `helper.rs:268-280`). Meanwhile many
  spawned start-up tasks (gst-host codec probe with a 10 s timeout, `gst device monitor`, `pactl`,
  `regdbdump`, `fc-list`, `systemctl --user restart wireplumber` from `host_setup.rs:27-51`) compete
  for the one core; tokio has one worker on one CPU [inferred: the wifi-ap task that fails at once
  printed only at 92.70].
- **93.67 -> 101.33 s, helper "restarting bluetoothd" (7.7 s).** `livi-runtime/src/bluetoothd.rs:230-257`
  (`setup`): `systemctl daemon-reload`, `systemctl restart bluetooth` (both ignored in the chroot:
  "Running in chroot, ignoring command"), then a fixed `sleep(5 s)`, all blocking on the helper's
  runtime. It runs only when the helper had to write
  `/etc/systemd/system/bluetooth.service.d/livi-no-sap.conf`, delete another `livi-*.conf` there, or
  rewrite the `Class` line of `/etc/bluetooth/main.conf`. No variable switches it off.
  **Changed (image, no fork patch):** the stick image now ships that drop-in byte for byte as the
  helper writes it for wireless CarPlay without wireless Android Auto
  (`[Service]`, `ExecStart=`, `ExecStart=/usr/libexec/bluetooth/bluetoothd --noplugin=midi`), and
  `main.conf` already has exactly `Class = 0x200418`, so `changed` stays false and the 7.7 s go
  [inferred from the code; `check-inside.sh` checks the file, the class line and that no other
  `livi-*` drop-in exists]. bluetoothd itself is still started by `openp2000-services` with the same class.
  If wireless Android Auto is ever enabled the helper wants `--noplugin=sap,midi` and restarts once.
- **101.33 -> 105.65 s, `bt::start` (4.3 s)** (`livi-runtime/src/bt.rs:291-353`): three
  `RegisterProfile`, agent, `wait_for_adapter` (200 ms polls), `GetManagedObjects`, alias,
  `DiscoverableTimeout`, a blocking `rfkill unblock`, `Powered`, then **`Discoverable`**
  (`bt.rs:343-349`) and `Pairable`. Serial D-Bus round trips plus the controller power-up.
- Then HFP registration and the `_airplay._tcp` publication (+1.4 s).

What could still be started earlier or in parallel (not patched: each needs a unit run to judge):
1. `host_output::prepare().await` before the helper spawn (`main.rs:246`): spawn the helper first, or
   skip the Mutter query without a compositor (`LIVI_NO_COMPOSITOR=1`); up to 3 s.
2. The gst-host codec probe (`livi-media/src/gst_host.rs:662`, 10 s timeout, "codec probe failed" in
   every unit log): started with core, it overlaps the whole Bluetooth bring-up on the one core.
   Delaying it until after the helper's `adapter up` would give the CPU to Bluetooth first.
3. `systemctl --user restart wireplumber` (`host_setup.rs:38-47`): rewritten and restarted on every
   boot because `/root/.config` is in RAM; pre-seeding
   `/root/.config/wireplumber/wireplumber.conf.d/99-livi-hfp.conf` in the image would skip it
   [read; content not checked here].
4. `bt.rs` start-up: the three `RegisterProfile` calls and the agent registration could follow
   `Powered`/`Discoverable` instead of preceding them, so that the adapter is visible first.
5. The helper's blocking calls inside async code (`bluetoothd.rs` setup, `rfkill`) stall its single
   worker; `spawn_blocking` would let the other helper tasks run (small, but needs the unit to show a gain).

Estimated effect of the autostart alone [inferred]: LIVI starts at about 25 s instead of 87 s, and
without the restart its time to discoverable drops from 18.6 s to about 11 s: discoverable at about
35 s. Items 1-2 might take a few more seconds off; they are LIVI patches for later.

## 8. Settings without the Mac

`p2000-openmmi.conf` in the top directory of the stick, next to `p2000-root.sqsh` (copy
`kernel-boot/k612/rootfs/p2000-openmmi.conf`, which is set up for this right-hand-drive car).
`KEY=value` lines, `#` comments, CR line ends tolerated; never sourced: each known key is matched and
its value checked.

| Key | Values | Default |
| --- | --- | --- |
| `CP_HAND` | `lhd`, `rhd` | `lhd` |
| `CP_DOCK` | `side`, `bottom`, `auto` | `side` |
| `CP_DPI` | 0-999 (0 = not sent) | 0 |
| `CP_SAFE`, `CP_VIEW` | four numbers 0-9999, `top,bottom,left,right` | `0,0,0,0` |
| `CP_INPUT` | `knob`, `touch` (LIVI's `carPlayPrimaryInput`, new in `carplay-config.sh`) | `knob` |
| `CP_UI` | `1`, `0` (headless; the key bridge then runs) | `1` |

The Wi-Fi country is not in it: it is on the kernel command line of the jump (`WIFI_COUNTRY` ->
`cfg80211.ieee80211_regdom`), which a unit-only boot would have to carry some other way. No secrets
belong in the file. `unit.sh carplay-612` can still override for one boot: with any `CP_*` set it
rewrites the config (keys not given come from the unit's `/run/p2000-openmmi.conf`) and restarts LIVI.

## 9. The Mac-driven path

- `CP_MANUAL=1 ... unit.sh up-612 --confirm` puts `p2000.autostart=0` on the command line; carplay-612
  then runs its eight steps as before. A file `p2000-autostart.off` on the stick does the same for any
  jump (and for a kernel booted another way).
- With the autostart on, `carplay-612` (and so `up-612`) detects it (`/bin/p2000-autostart` present, no
  switch set), waits for the `done` line (`AS_WAIT`, 240 s), prints the status lines and the settings,
  then does only what was asked: `LIVI_UPLOAD=1` (upload the local LIVI build, restart LIVI),
  `CP_*` (rewrite the config, restart LIVI), `UI_UPLOAD=1` (upload the local UI, restart it). An older
  kernel without the autostart gets the old sequence automatically.
- The single commands (`lcd-612`, `bt-612`, ...) still work; with the autostart off they insmod from
  the kernel's own `/lib/modules/p2000` when the hashes match, otherwise they upload as before.

## 10. Tests [built]

- `initramfs/autostart-test.sh` (run by `verify.sh`; also passed under BusyBox `sh`, dash and bash):
  init's switch (default on, `p2000.autostart=0`, marker file, no stick root, only the exact word);
  `p2000-autostart` with every primitive stubbed: order LCD -> prep -> UI before any module; groups
  `bt i2c audio` then `media`, each in `load-order.txt` order; services after the sound card and
  before the decoder; config, key FIFO, LIVI last; defaults; module files freed; a second run repeats
  nothing; a held lock does nothing; a failing insmod is reported (`done 1`) while later steps run; no
  carry archive; no stick root; settings parsing (CR, comments, bad values, unknown keys, no value
  echoed); `CP_UI=0`; the shipped settings file parses to `rhd`, side dock, knob without warnings.
- `initramfs/quiet-test.sh`: init still goes quiet in every scenario; `AUTOSTART` follows `ROOT_UP`.
- `rootfs/check-inside.sh` (in the image under qemu): `openp2000-carplay start` beside a running
  `openp2000-ui` starts core and no key bridge, and the bridge again once the UI is gone; the bluetoothd
  drop-in, the single `Class` line; `carplay-config.sh` with `CP_INPUT`.
- The fork's tests with patch st-0001.

## 11. Unverified until it runs on the unit

- Every time in section 4 "after"; the UI's page-in from the stick; contention between the first frame
  and the module loads.
- That the helper really skips the restart with the pre-seeded drop-in, and that nothing else in BlueZ
  start-up depended on the (ineffective) restart.
- Starting the UI before core and services (it has only run after core on the unit), its reconnect when
  core appears, and that the phone's car icon and the long Back still work with st-0001.
- `insmod` from the initramfs copies, and deleting them after loading; the `fbcon` unbind and clear
  before the UI's first frame; the FIFO opened by the UI before `p2000-mculisten` has created it (the
  script creates it first).
- `unit.sh`'s new paths (auto detection, waiting, overrides, `mods_612`) were only syntax-checked.
- A Bluetooth bond is still not persisted (unchanged; the design in `carplay-bringup.md` applies: a
  restore would go before `openp2000-services start` in step 5).
