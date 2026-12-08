# Wi-Fi self-recovery and the RAM diagnostic record (NAND install kernels)

Date: 2026-12-06. Offline work only: nothing was sent to, read from or written on the unit.
Labels: **[V]** verified (file:line, a build or an offline test), **[I]** inference, **[U]** unknown.

> **Follow-up 2026-12-09.** The failure came back on a build that carries this watcher. What the
> watcher did not cover (a network start that hangs, a phone that never connects although the
> access point is up, hostapd's log that was never written) and the record that now survives a
> boot are in `wifi-no-start-20261209.md`.

## 1. The problem

The stick-free install (our kernel in mtd5, our trimmed root in mtd6) came up once with the UI
and Bluetooth but **no access point** (no `carplay_…` network: no CarPlay, no SSH); the next cold
start was fine: `wlan0 up as 192.168.43.1 after 8.16 s`, `access point started` 12.20 s, SSH
12.38 s [V `docs/KERNEL_612.md:995`]. There is no log of the bad boot: without a stick the unit
had nowhere to keep one. Earlier, on an older build, CarPlay once did not connect until a
restart. The cold-boot contract ranked "Wi-Fi chip on usb1 from reset state" at about 35 %
[V `research/cold-boot-contract.md:304`]; one stick run (run29) had rtw88's firmware download
fail on musb errors (`ep2 RX three-strikes error`, `invalid fw checksum`, `failed to download
firmware`, -71) [V `docs/KERNEL_612.md:520-528`].

What made a late Wi-Fi fatal for the whole run [V, code before this change]:

- the flash carry (`install/flash-carry.sh`) waited 60 s for wlan0's address (it names the
  network) and then **discarded** the carry: no access point, no SSH until a restart;
- the autostart waits at most 30 s for the network before LIVI's configuration
  (`initramfs/p2000-autostart` step 7, 150 × 0.2 s); a later carry left LIVI not started
  (`config skipped`, `livi not started`) for the whole run;
- nothing restarted hostapd, udhcpd or Dropbear if they failed or died.

## 2. Ways the access point can fail to appear, and the line that tells them apart

The watcher's cause codes are in `install/wifi-watch.sh` (`ww_classify`); all of these are
covered by `install/wifi-test.sh` with a fake kernel [V].

| # | Failure | Distinguishing evidence | Watcher cause | First step |
| --- | --- | --- | --- | --- |
| 1 | usb1 glue/PHY did not come up | no `musb-ark e0400000.usb: host mode (controller reset, VBUS power-cycled)`; no `musb-hdrc.*` under `e0400000.usb` (summary.txt `== musb`) | `nousb` | 4 (refused if no musb-hdrc device: logged) |
| 2 | Wi-Fi chip did not enumerate (power-up from reset, the contract's suspect) | `host mode …` present, no `usb 2-1: new high-speed USB device`; or `usb 2-1: device descriptor read/64, error -71` / `device not accepting address`; summary has no `2-1 0bda:c811` | `nousb` | 4 |
| 3 | enumerated late | `usb 2-1` line later than ~2 s (good boot 1.60 s) | none if before 30 s, else `nousb` | 4 |
| 4 | rtw88 probe or firmware failure (run29) | `rtw_8821cu 2-1:1.0: failed to download firmware` / `invalid fw checksum` / `three-strikes`; summary `2-1:1.0 … driver ` (empty) | `unbound` | 3 |
| 5 | rtw88 bound, no netdev | `2-1:1.0 … driver rtw_8821cu`, no wlan0 | `nowlan` | 3 |
| 6 | flash carry refused (no host key, UBIFS mount failed, root copy mismatch) | `flash carry: userdata: …` / `stock root: …; our root image: …`; `/run/p2000-carry.why` | `nocarry` | none (nothing to recover without it) |
| 7 | flash carry still waiting for wlan0 | `flash carry: no wlan0 address after 150 s` only if every repair failed | (wlan0 causes above) | 3/4 |
| 8 | hostapd binary not attached (modules image missing, autostart off) | autostart `modules failed …` or `autostart off`; `hostapd: /run/p2000-modules/bin/hostapd did not appear` | `nohostapd` | none |
| 9 | hostapd refuses the configuration / channel / regulatory domain | hostapd.log `Could not set channel`, `Channel 36 … not allowed`, `Configured channel (36) not found`; kernel `cfg80211: … regulatory.db` | `hostapd` (dead) | 1 (then 2 with the essential-settings fallback) |
| 10 | hostapd runs, AP never enabled | operstate not `up` **and** hostapd's last AP event is not `AP-ENABLED` (e.g. stuck in `HT_SCAN`, `AP-DISABLED`, `INTERFACE-DISABLED`) | `apdown` | 1 |
| 11 | hostapd exits later | pid file's process gone; hostapd.log `CTRL-EVENT-TERMINATING` or nothing | `hostapd` | 1 (after two checks 10 s apart) |
| 12 | wlan0 disappears later (USB disconnect, driver error) | `usb 2-1: USB disconnect`, rtw88 errors | `nousb`/`unbound`/`nowlan` | 3/4 |
| 13 | udhcpd or Dropbear not running | `udhcpd failed to start`, `dropbear failed to start` | `dhcp` / `ssh` | 2 |
| 14 | init's network start still running at the deadline | no `/run/p2000-net.status` yet | `netwait` / `carrywait` | none: waited for (30 s more), then normal checks |
| 15 | LIVI skipped because the carry was late | autostart status `config skipped (… no carry archive)`, `livi not started` | (after the AP is up) | `p2000-autostart livi-late` once |

Regulatory domain [V `install/verify.sh` CMDLINE]: `cfg80211.ieee80211_regdom=AU` is on the forced
command line and the initramfs carries the regulatory database; a regdb problem is case 9 and no
retry fixes it (the cap bounds it) [I].

## 3. Design

### 3.1 The watcher (`install/wifi-watch.sh`, `/lib/p2000/wifi-watch.sh`)

Started once by init, in the background, right after the flash carry library and before the
network start (`init-nand.patch`). Healthy = wlan0 exists, hostapd's pid alive, the AP up
(operstate `up`, or hostapd's last AP event `AP-ENABLED`), udhcpd and Dropbear running.

- **Boot**: read-only checks every 2 s until healthy or **30 s**. Today's good cold start was
  healthy at 12.4 s and the slowest recorded network start (with a stick) at 15.97 s
  [V `docs/KERNEL_612.md:1055`]; 30 s is about twice that. A start still in progress
  (`netwait`/`carrywait`/`nohostapd`) gets 30 s more without any action. The kernel log is
  kept at the deadline (`kmsg-01-deadline-Ns.txt`).
- **Ladder**, cheapest step first, next step if the cause stays (15 s settle each):
  1 restart hostapd; 2 the network step again (wlan0 address, hostapd, udhcpd, Dropbear, each
  only if not running; the same command lines as init's `net_up`, test-checked); 3 rtw88's
  USB interface unbound and bound (authorized 0/1 if it will not bind); 4 usb1's
  `musb-hdrc.N.auto` (the child of `e0400000.usb`) unbound and bound, so the glue's
  `set_mode` soft-resets the controller and power-cycles VBUS through GPIO 117 (10 ms low,
  300 ms settle), exactly as at boot [V `src/musb_ark.c:107-136`, `musb_core.c:2533-2536`].
  GPIO 117 is never touched directly (the glue holds it), only usb1's controller is touched
  (usb0, the stick, is checked untouched by the test).
- Steps 1-2 never run while init's own network start is running; after steps 3/4 the network
  step runs only if init's had already finished before the step, so there is never a second
  hostapd [V tests].
- **Bounds**: at most **6 steps per boot**, at most **2 of them step 4**. When every step that
  applies failed, the next round starts 60 s later at the earliest; at the cap it stops acting
  and only records. Then: a check every 10 s, two failed checks in a row before acting.
- `p2000-autostart livi-late` (new, `install/p2000-autostart-nand`) once the AP is up, if the
  finished autostart had skipped LIVI for want of the carry: steps 7 and 9 only, once.
- Off: `/run/p2000-wifi-watch.off`, or `p2000-wifi-watch.off` on a stick (state still recorded).
- Never: NAND writes, MCU traffic, GPIO sysfs (test-checked by grep).
- The flash carry now waits **150 s** for wlan0 instead of 60 s (`FC_WLAN_WAIT_S`), so a repaired
  wlan0 still gets its carry, and records why it failed in `/run/p2000-carry.why`.

### 3.2 The RAM record and the dump (`install/diag.sh`, `/lib/p2000/diag.sh`)

- `/run/p2000-diag/` (RAM, 0700): `events.log` (init's and the watcher's notes; 64 KiB per
  generation, one older generation kept), `kmsg-NN-*.txt` (at most 8: the deadline and before
  each step).
- **Hot plug**: once the NAND root is in use, a FAT stick plugged in is mounted (as before,
  `-o sync`), the update hygiene still applies, and instead of the line-by-line boot logs the
  record is written to `p2000-diag/runN/`: `summary.txt` (root, carry/net status, watcher
  status, autostart status, wlan0 state, USB devices and their drivers, musb devices,
  processes, sockets, memory, mounts, interrupts), `events.log`, the kernel log snapshots and
  `kmsg-now.txt`, `coldboot.txt`, `net.log`, `hostapd.log`, `dropbear.log`, `autostart.log`,
  `mcu.log`, `ui.log`, `livi-core.log`, `openp2000-keys.log`, `README.txt`, then `done.txt`
  ("saved at T s, N files"). The copy (about 1 MB at most) runs with the stick remounted
  without `-o sync`, then `sync`; the stick is then remounted read-only (safe to pull) and stays
  mounted until pulled (with `p2000-diag.on` on it, it stays writable for the kernel-log
  follower instead); a pulled stick is lazily unmounted and the next one gets `runN+1`.
  While quiet, init polls every 5 s (one `sleep 5`); before quiet every 2 s as before.
  A stick present at start gets the record too, next to the boot logs, once the autostart is done.
- **Masking**: addresses by openp2000-carplay's rules; LIVI logs dropped by its keyword rule, the
  system logs by the key=value form of it (init's own "same network name and passphrase as the
  stock system" stays); every line holding the live passphrase/PSK or the credential dropped
  (values in a 0600 file in RAM for `grep -F`, deleted after). Never copied: `/carry`,
  `/data/p2000-ssh`, LIVI's `config.json`, `hostapd-essential.conf`.
- Confirmation: kernel line `p2000-612: diag: record saved to … safe to remove`,
  `/run/p2000-diag.status`, `done.txt` on the stick. **No on-screen confirmation**: fbcon is
  unbound once the UI starts (`carplay-outer.sh prep`), so console text is not visible [I].

### 3.3 The 135 s "init quiet"

Cause [V]: the install init goes quiet when `{ net status present or n >= 60 } and { a stick is
mounted or n >= 60 }`. It was written for the stick-root kernel, which needs a stick; the NAND
init inherited it, so without a stick it waited 60 rounds of the main loop (2 s sleep plus the
heartbeat work every third round), about 130 s after init started: `init quiet at 135.31 s
(network status 0, stick not mounted)`.

Harmless for anything user-visible [V]: the root, the autostart, the network and the boot-log
save never wait for quiet. Its cost [I]: until quiet, PID 1 ran the heartbeat every ~6 s (two
full `dmesg` reads with greps, tails, about ten forks, console output nobody sees once fbcon is
unbound) during the first two minutes, i.e. while CarPlay connects.

Fix (`init-nand.patch`): with a root in use (`root_src` set) no stick is required; quiet comes
as soon as the network has a status (about 12-15 s on a good boot). Without any root the
~2 minute stick wait is unchanged. The quiet loop's single `sleep 60` became a 5 s poll for a
stick (hot plug). Tests: `nand-test.sh` "quiet as soon as the network has a status", "no root
in use: init keeps looking".

## 4. Tests [V]

- `install/wifi-test.sh` (new; run by `verify.sh` for the NAND variant): 28 checks. Good boot
  (no step, no tool run); hostapd gone later (step 1 after two checks); hostapd failing twice at
  boot (steps 1, 2; credential 0600 in 0700); rtw88 unbound (step 3, bind only; init's start
  finishes); bound without wlan0 (unbind + bind); no device on usb1 (step 4 on
  `musb-hdrc.1.auto` only, never usb0's); LIVI late once; usb1 that never returns (step 4 twice
  in all, the second after the 60 s pause); the cap (steps `123412`, then given up); `nocarry`,
  `nohostapd`, `netwait`, both off switches (no step); command-line parity with `net_up`; no
  NAND/MCU/GPIO access; dump with planted random fake secrets (passphrase, credential, host key,
  LIVI config password, an unrelated `psk=`): none reaches the stick; no carry file or
  config.json copied; staging and secrets list removed; MAC/IPv4/IPv6 masked; prose lines kept;
  bounded record; mask rules identical to openp2000-carplay's; livi-late (5 cases). Also run under
  the unit's own BusyBox 1.35 ash (Debian armel static, via binfmt): all pass except the parity
  check, which needs GNU `patch -o` (not in BusyBox).
- `install/nand-test.sh` (extended, now 92 checks: 5 new, 1 changed): late stick gets the record (not the
  line-by-line logs); quiet early with the NAND root; no early quiet without a root; hot plug,
  pull, second stick (`run1`, `run2`, async copy then read-only, lazy unmount, no `collect`), a hot stick with `p2000-diag.on` (stays writable), no fake
  secret of the fake `/carry` on the stick, addresses masked; every earlier check unchanged.
- `init-test.sh`, `autostart-test.sh`, shared `autostart-test.sh`: unchanged, pass.
- Build: `MCU_TX=1 NAND=1 install/build.sh` twice, identical hashes; `verify.txt` VERIFIED
  (install 289 checks, NAND 474). See `install/ARTIFACTS.md`.

## 5. In the car: collecting a record

1. With the unit running (no access point, or anything odd), plug in any FAT/FAT32 stick
   (an empty one is best; no special files needed).
2. Wait **30 s** (it is found within 5 s and written in a few seconds; the stick is then
   read-only), pull it.
3. On the Mac: `p2000-diag/runN/` — start with `summary.txt` and `events.log` (the watcher's
   causes and steps with times), then `kmsg-01-deadline-*.txt` and `kmsg-now.txt`.
   `done.txt` present = complete. Several plugs give `run1`, `run2`, ….
4. Remove the stick before the next cold start (a stick present at start makes the NAND root
   wait for it, normally under a second, and its boot logs are written too).

## 6. What changes on the unit

**Kernel only.** All changes are in the initramfs of the NAND kernels (`init`, `diag.sh`,
`wifi-watch.sh`, `flash-carry.sh`, `p2000-autostart`) and the install device trees (L2, see
`research/l2-cache-cold-boot.md`). The kernel id `f5577820…`, the modules image, the kmod tar
and therefore `rootfs.img` `a854ba16…` (MCU_READY=1) are byte-identical: flash
`zImage-install-nand-mcutx` with `update` = `kernel`; mtd6 stays.

## 7. Unverified [U]

- Nothing here has run on the unit. Every step's effect on real hardware is unknown; in
  particular step 4 (musb-hdrc unbind/bind) has never been exercised on 6.12: musb_remove and
  a second probe of the Inventra DMA and the glue's IRQ hand-over are untested here [U]. If
  bind fails, usb1 stays off until a restart (logged).
- That operstate is `up` exactly when the AP beacons on rtw88 [I from mac80211
  `ieee80211_start_ap` → `netif_carrier_on`]; the hostapd `AP-ENABLED` second opinion guards a
  wrong guess.
- The cause of the failed cold boot is still unknown; the record of the next one should name it.
- The 30 s deadline adds up to 30 s before LIVI if the network was late; `livi-late` covers
  LIVI, not a UI that already gave up waiting [I].
