# A boot without Wi-Fi/CarPlay (2026-12-09): causes, the watcher's gaps, a record that survives

Date: 2026-12-09. Offline work: the unit was not contacted from this session. The evidence of
the healthy boot was collected read-only by the owner's session and is quoted here without
addresses or secrets. **Nothing below is installed on the unit; it ships in a later image, and
none of the new code has run on hardware.**
Labels: **[V]** verified (file, build or offline test), **[H]** seen on the unit (the healthy
boot's logs, the owner's report), **[I]** inference, **[U]** unknown.

## 1. The report

Build r2 (kernel id `bb4da9c8…`, NAND root, stick-free). On one **cold start** the unit showed the
OpenP2000 home screen (so the root, the autostart and the UI ran) but, in the owner's words, "did
not start wifi and had no carplay". The owner waited **a few minutes**, restarted, and on the next
boot the phone connected [H, owner]. The impression is from the phone side: nobody looked for the
`carplay_…` network. The logs are in RAM (`/run/p2000-diag`, `/var/log`), so the failed boot left
nothing [V `install/diag.sh`]. This is the second report of this kind; the first (2026-12-06,
`research/wifi-recovery-and-diag.md`) led to the watcher that r2 carries. **So this failure
happened with the watcher installed**, which narrows the causes (section 4).

## 2. The healthy boot, for comparison [H]

| Uptime | Event |
| --- | --- |
| 1.65 s | `musb-ark e0400000.usb: host mode (controller reset, VBUS power-cycled)` |
| 1.88 s | `usb 2-1: new high-speed USB device` (RTL8821CU, 0bda:c811) |
| 2.05 s | `rtw_8821cu 2-1:1.0: Firmware version 24.11.0` (probe; wlan0 exists) |
| 2.73 s | cfg80211 regulatory database loaded (`cfg80211.ieee80211_regdom=AU` on the command line) |
| 3.3–4.3 s | NAND root, flash state `ubi2:p2000-state` mounted (`UBIFS recovery needed`/`completed`: every start follows a power cut), 232 KiB free |
| 4.41–6.08 s | flash carry built (userdata on mtd7 mounted read-only, the access point files from our root image) |
| 6.09 s | `net: start`; 6.38 s `random: crng init done` |
| 9.27 s | `wlan0 up as …` (`ifconfig wlan0 up` took about 3 s: rtw88 power-on and firmware download) |
| ~14.0 s | hostapd in the background (about 4.7 s), udhcpd, `p2000-ssh boot`; SSH ready 14.13 s |
| 15.4 s | init quiet (network status 0); watcher: `carrywait` 3 s, `netwait` 7 s, `ok` 15 s, 0 steps |
| 21.9 s | LIVI started; 26.6 s autostart done |

Two things in that evidence that matter beyond timing:

- **`/var/log/hostapd.log` does not exist** although hostapd runs with `-f /var/log/hostapd.log`
  [H]. Cause [V]: `k419/hostapd/hostapd.config` had no `CONFIG_DEBUG_FILE`; hostapd then accepts
  `-f` and ignores it, and with `-B` everything it prints after start is lost. Built both ways
  in the build container: only the build with the option has the `-f   log output to debug file`
  usage string. Consequences: no hostapd message ever reached a log; the watcher's "second
  opinion" (`AP-ENABLED` in the log) and its `last:` reason never had anything to read; a station
  joining left no trace anywhere.
- Side finding, unrelated to Wi-Fi: `openp2000-services: exec: line 202: nice: not found`, the web
  interface exits right after its start on r2 [H]. Not touched here.

## 3. How the access point starts and what watches it [V]

`init` (`initramfs/init` + `install/init.patch` + `install/init-nand.patch`) sources
`flash-carry.sh`, `diag.sh`, (new) `bootlog.sh`, `wifi-watch.sh`, starts the watcher in the
background, mounts the root and the flash state (`nand-root.sh`), then `carry_start`: a
background subshell builds `/carry` (`flash_carry`) and runs `net_up`: wait for wlan0 (60 s),
`ifconfig wlan0 … up`, `hostapd -B …` (`/bin/hostapd` waits for the real binary from the
modules image), `udhcpd`, `p2000-ssh boot`, then writes `/run/p2000-net.status`.

The watcher (`wifi-watch.sh`): reads only until healthy or 30 s; a start still in progress gets
30 s more; then the ladder, 15 s settle per step: 1 hostapd restart, 2 the network step, 3 rtw88
unbind/bind, 4 usb1's `musb-hdrc` unbind/bind (VBUS cycled by the glue, 10 ms low). At most 6
steps and 2 usb1 re-binds per boot; after a failed round 60 s pause. Worst case on a boot where
nothing helps: steps at about 30, 45, 60, 77 s, round over at 94 s, steps 5 and 6 at about 154
and 169 s, given up at 184 s [V `wifi-test.sh` "cap"]. **A repairable access point is therefore
back within about 45–95 s; the owner waited longer than the whole ladder.**

## 4. What can give "no CarPlay for a whole boot, fine on the next", and what the watcher does

Nothing here is proven: no record of the failed boot exists. The percentages are a ranking, not
a measurement. Given the home screen, a cold start and a wait of minutes:

| # | Failure | Mechanism, where | r2's watcher | Rank |
| --- | --- | --- | --- | --- |
| A | **Access point up, the phone never got as far as joining** | Wireless CarPlay starts over Bluetooth: the phone must connect to the unit (BlueZ on the H5 UART, `research/bt-uart-rx-loss.md`: receive loss is a known intermittent on this port [H 2026-11]), LIVI's helper must answer, then the phone joins the access point. A Bluetooth controller that did not come up, a bluetoothd/LIVI start that failed, or a phone that did not auto-connect all look like "no Wi-Fi, no CarPlay" from the phone | **Blind.** The watcher checks only wlan0, hostapd, udhcpd, Dropbear; status `ok` | ~40 % [I] |
| B | **Wi-Fi chip not usable from power-up and the USB steps did not bring it back** | Chip not enumerated on usb1, or rtw88's firmware download failing on musb errors (`ep2 RX three-strikes`, -71: run29, `docs/KERNEL_612.md`); the cold-boot contract's main suspect | Detected (`nousb`/`unbound`/`nowlan`) at 30 s; steps 3/4. **Step 4 has never run on hardware**; VBUS is low for only 10 ms; two re-binds, then it gives up at about 3 min | ~25 % [I] |
| C | **The network start hung** | `net_up` blocked in `ifconfig wlan0 up` (rtw88 power-on over a stalled usb1) or in hostapd before it went to the background | **Gap (fixed, section 6).** Cause `netwait` has no step, so the watcher waited for ever and did nothing | ~10 % [I] |
| D | **Access point "up" by sysfs but not on the air** | hostapd alive, operstate `up`, but rtw88 not beaconing (beacon/reserved-page download failed) | **Blind**: health is inferred from operstate; no station count without the hostapd log | ~10 % [I] |
| E | **The flash carry failed or hung** | userdata's UBIFS mount (read-only UBI, journal replayed in RAM; `ubi1 … cannot reserve enough PEBs` is printed every boot), a read error making our root's copy fail its SHA-256 check, `/carry` appearing meanwhile | Recorded (`nocarry`/`carrywait`), **no step applies**: nothing to start an access point from | ~7 % [I] |
| F | **hostapd refused or died** | Channel 36 refused because the regulatory domain was not applied yet, a configuration item, a crash. AU/36 is neither DFS nor no-IR and the database is loaded 3 s before hostapd, so an intermittent refusal is unlikely | Steps 1–2 (with the essential-settings fallback), every round, until the cap. No reason was ever logged (section 2) | ~4 % [I] |
| G | hostapd binary absent (`nohostapd`) | the modules image not attached by the autostart | recorded, no step; the autostart's own failure would show on the screen | ~2 % [I] |
| H | Entropy, the flash state, `p2000-state flash-sync` | `crng init done` 6.38 s, before hostapd; the access point passphrase is read from the carry, not generated per boot on this unit; flash-sync only copies settings files | – | ~1 % [I] |
| – | Warm restart with the chip still powered | ruled out: a cold start [H, owner] | – | – |
| – | The MCU resetting the SoC mid-boot | ruled out: the home screen stayed for minutes [H, owner] | – | – |

Why A leads: the watcher on r2 repairs or at least retries B, F within the first one to three
minutes, and the owner waited that long; A and D are the cases it cannot see at all. Why B stays
second: it is the only cause with direct evidence on this hardware (run29), and its repair steps
are the untested ones.

One latent problem found on the way, not this unit's [V `flash-carry.sh` `fc_passphrase`]: an
image whose template has no passphrase reads 16 bytes from `/dev/random` on its first start, which
blocks until `crng init done`; fine in the healthy boot's timing (6.38 s), noted for a unit where
the RNG initialises late.

## 5. What survives the boot now (`install/bootlog.sh`, `/bin/p2000-bootlog`)

In the flash state (`/r/state`, UBIFS `p2000-state`, already written for settings;
`research/persistent-state.md`), in its own 0700 directory `diag/` (outside `root/`: never bound
or copied into the Debian root, untouched by `p2000-state flash-sync`):

- `history`: one line per event, `N KIND at=Ts steps=S usb=U cause=CODE k=KERNEL`. A healthy boot
  appends **one** line (`ok`, with the uptime at which the access point was healthy) and writes
  nothing else. Other kinds: `noap` (not up at the watcher's deadline), `recovered`, `failed`,
  `gaveup`, `down` (lost later), `nosession`. N is the last line's number + 1 (a boot that wrote
  nothing, e.g. switched off before 15 s, is not counted).
- `rec-N.txt`: the record of a boot whose access point failed, written at the deadline and again
  when a recovery round changes the outcome (at most 3 writes per boot, in place); the newest
  **3** boots are kept.
- `sess-N.txt`: the record of a boot whose access point was up but which had **no CarPlay
  session 240 s after the start** (the watcher's `ww_session_check`: no `active session` line in
  LIVI's core log). Cause code: `nophone` (no phone connected over Bluetooth, no station on
  wlan0), `btnosta` (a phone connected over Bluetooth, none joined the access point: case D or
  the phone's side), `stanosession` (a station joined, no session). One slot, the newest only: a
  drive without the phone writes it too and must not push out a failed boot's record. No step is
  taken for it.
- A record (at most 16 KiB): the event and cause, watcher status, carry and network status, which
  daemons run (hostapd, udhcpd, Dropbear, LIVI's three, bluetoothd, Avahi, the UI), hostapd's pid
  file state, wlan0 (operstate, `ifconfig`, stations with an ARP entry), USB devices and drivers,
  musb, Bluetooth (adapters, rfkill, `bluetoothctl show`: powered/discoverable/pairable), counts of
  LIVI's key log lines, tails of the autostart status, `net.log`, `hostapd.log`, the watcher's own
  hostapd output, the RAM `events.log`, LIVI's core log, bluetoothd's log, the MCU log, and the
  kernel log filtered for USB/musb/rtw88/UBI/NAND/Wi-Fi/Bluetooth/error lines (as much of its end
  as fits).
- **Never** in it: the carry, LIVI's files, pairing data. Every line passes `diag.sh`'s mask with
  the live secrets loaded (lines holding the passphrase from the carry or the flash state, a PSK
  or the credential are dropped; `key=value` secret lines are dropped; LIVI's log uses its
  stricter rule; IPv4/IPv6/MAC addresses masked), then the network name's suffix and SSH key
  fingerprints are masked [V tests with planted secrets].
- **Write and wear budget.** Healthy boot with a session: one appended line (about 60 bytes: one
  data node and one inode node, about three 2 KiB pages under `-o sync`), and every 32 boots a
  rewrite of at most 8 KiB. Failed boot: at most 6 lines and 3 records of at most 16 KiB. Boot
  without a session: the `ok` line, one `nosession` line, one record. Space: at most
  (3 + 1) × 16 KiB + 8 KiB = 72 KiB, plus one record while it is replaced; nothing is written
  with less than 96 KiB free (232 KiB free on the unit today [H]). Wear [I]: even 16 KiB on every
  one of 10 boots a day is about 1.3 LEBs a day spread over the volume's free blocks, a few
  erases per block per month against an SLC rating of 10⁵. Written as `NAME.new`, synced,
  renamed. Nothing without a flash state mounted read-write; off with `/run/p2000-bootlog.off` or
  `p2000-bootlog.off` on a stick.
- Code style: BusyBox ash, every function that sets a variable has a subshell body (checked
  statically and by comparing the calling shell's variables before and after) [V].
- The same history and records go into the stick dump as `bootlog.txt` (`diag.sh`).

## 6. Changes to the recovery

1. **`netstuck` (case C).** 60 s after the watcher first saw init's network start running (a
   good start needs 8 s) the cause becomes `netstuck`, and **one** step per boot is allowed: the
   `ifconfig`, and a hostapd that has no live pid file, are killed. Nothing is started: `net_up`
   then reaches its own failure handling (its fallback hostapd, or status 1) and the ordinary
   ladder applies. A hostapd that is serving is never killed, and the network step never runs
   beside a running `net_up` (no second hostapd) [V three tests]. Risk: a process blocked
   uninterruptibly in the kernel cannot be killed (then nothing changes); the step runs only in a
   state where the old code did nothing at all, at about 80 s at the earliest. Healthy boots
   never reach it.
2. **hostapd's messages.** `CONFIG_DEBUG_FILE=y` in `k419/hostapd/hostapd.config` (the `-f` that
   init and the watcher already pass now writes `/var/log/hostapd.log`, in RAM: station joins,
   `AP-ENABLED`, errors; a few lines per connection). The watcher's own hostapd starts keep their
   output in `/var/log/hostapd-watch.log`. This changes the hostapd binary and so the kernel id of
   the next build. With a log present the watcher's `AP-ENABLED` second opinion starts to work as
   designed; it can only prevent a step, not cause one.
3. Not changed, on purpose: the step-4 VBUS timing, the caps, the 30 s deadline, anything for
   cases A and D beyond recording. They need the record of a real failure first.

Healthy boots: no new step, no tool run by the watcher, one appended line at the moment the
access point is healthy, written by the watcher's background shell (not PID 1); boot time is
unchanged [V `wifi-test.sh` "good boot", "bootlog: a healthy boot"].

## 7. Tests [V]

`install/bootlog-test.sh` (new, 18 checks) and `install/wifi-test.sh` (33 → 50 checks), run from
a copy without spaces in its path: on the Mac (bash as sh), under dash, in the build container
(`p2000-k419:0.3`) and under the unit's own BusyBox 1.35 ash there. All pass, except under BusyBox
the three checks that need GNU `patch -o` (as before this change). `nand-test.sh` 129,
`init-test.sh` 22, `autostart-test.sh` 48, `ssh-access-test.sh` 31: pass in the build container
(on the Mac `nand-test.sh` has one host-tool failure and `ssh-access-test.sh` needs the container;
both the same before this change). hostapd builds with the new option in the container.
**Not run: the image build and `install/verify.sh`** (this worktree has no kernel build output);
`inner.sh` and `verify.sh` are extended for the two new files and the new test.

## 8. To check on the car (first boots of the image that carries this)

- `p2000-bootlog` after a normal boot: one new `ok` line with a plausible time (about 15 s), the
  free space unchanged within a few KiB, no record.
- `/var/log/hostapd.log` exists and shows `AP-ENABLED` and the phone's join.
- A drive with CarPlay connected leaves no `nosession` line; a start without the phone leaves one
  `nosession … cause=nophone` line and `sess-N.txt`.
- The flash state's mount time and `KiB free` at start are as before.
- `netstuck` and step 4 remain unexercised on hardware until a real failure triggers them.

## 9. After the next failed boot

**With today's r2** (no persistent record yet): before switching off, plug **any FAT stick** into
the unit, wait 30 s, pull it. `p2000-diag/runN/` holds `summary.txt`, `events.log`, the kernel
logs, `livi-core.log` (`research/wifi-recovery-and-diag.md` section 5). This works without SSH.
If the access point is in fact up (case A), SSH works; read-only:

```sh
cat /run/p2000-wifi.status /run/p2000-net.status
cat /run/p2000-diag/events.log
cat /var/log/net.log
tail -n 80 /newroot/tmp/livi-core.log
cat /proc/net/arp
p2000-root bluetoothctl show
dmesg | grep -i -E 'usb 2-1|rtw|musb|bluetooth|hci|hostapd|wlan0'
```

**With the image that carries this change**, also read-only:

```sh
p2000-bootlog            # the history and which records are kept
p2000-bootlog last       # the newest record
p2000-bootlog rec N      # boot N's record(s)
p2000-bootlog all        # everything
p2000-bootlog now        # the record as it would be written now (RAM only, nothing saved)
```

If SSH is unreachable because the access point is down, nothing needs to be done during the
failed boot (leave it running 4 minutes so that the record is complete, or less: the first copy is
written at 30–60 s). **On the following boot**, over SSH: `p2000-bootlog all`; the failed boot is
the `noap`/`failed`/`gaveup` or `nosession` line before the current boot's `ok`. Without SSH on
that boot either, a FAT stick plugged in while the unit runs receives the same text as
`bootlog.txt`.

Questions for the owner next time: did the phone's Wi-Fi list show `carplay_…`; did the phone show
the car under Bluetooth as connected; how long after switching on was the phone in the car.
