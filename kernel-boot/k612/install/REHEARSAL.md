# Rehearsing the install image with kboot before flashing it

Date 2026-12-06. Nothing here has been run; every step needs the user's go-ahead
(it jumps the unit). Background: `research/cold-boot-contract.md` sections 0 and 5.8.

## Why

`zImage-install` started by kboot from the running stock system finds stock's hardware state.
Every cold-boot fixup in its device tree (`/coldboot`) was written to be a **no-op on stock's
state**, except OSD1's buffer address, which is moved on purpose. So a kboot run shows, in the
kernel's own log, whether the fixup table agrees with the unit, without flashing anything. A
power cycle returns to stock. It does not test what only a cold start can (U-Boot's register
state, a fixup that hangs on an unclocked block, the MCU ready flag).

The install kernel ignores kboot's command line and ATAGs (`CONFIG_ARM_ATAG_DTB_COMPAT` off,
`CMDLINE_FORCE`), exactly as with U-Boot: no carry archive, so **no Wi-Fi and no SSH after the
jump**. Results come from the screen and from the stick.

## Stick

The usual 6.12 test stick (FAT32), with **no `update` file** (nothing to flash), plus an empty
`p2000-autostart.off` so that only the kernel, the fixups and the console run (the module image
is then not needed; the `update` hygiene still runs and must report `none on the stick`).

## Commands (from the Mac, SSH control session to the stock system up)

Possible today with the existing options of `kernel-boot/unit.sh`:

```sh
# 1. kboot stages and validates the image, then cancels (nothing jumps):
K612_OUT=kernel-boot/build/k612/install K612_IMAGE=zImage-install WIFI_COUNTRY=AU FB=0x0b400000 \
  sh kernel-boot/unit.sh dry-run-612
# 2. the jump:
K612_OUT=kernel-boot/build/k612/install K612_IMAGE=zImage-install WIFI_COUNTRY=AU FB=0x0b400000 \
  sh kernel-boot/unit.sh jump-612 --confirm
```

Caveat of `jump-612`: it still builds the carry archive under stock and passes it as `initrd=`.
The install kernel never sees it (no ATAG merging), so the archive (SSH host key, credential
hash, Wi-Fi passphrase, a fresh seed) lies unreferenced in RAM that 6.12 reuses as free memory.
Nothing is credited or written anywhere, but if that is not acceptable, apply
`install/unit-jump-install.patch` (a `jump-install` command: same staging, kboot dry run as a
gate, no carry, no initrd) and use instead:

```sh
git apply kernel-boot/k612/install/unit-jump-install.patch     # once; unit.sh is shared
FB=0x0b400000 sh kernel-boot/unit.sh jump-install --confirm
```

## What to compare

On the screen (photo) the heartbeat shows the `cold:` lines; on the Mac afterwards, the stick's
newest `p2000-diag/runN/coldboot.txt` (all `p2000-coldboot:` lines; `kmsg.log` beside it).

| Block | Expected line(s) | Means |
| --- | --- | --- |
| `sys` | `sys: 18 of 18 as after stock Linux, 0 changed` | gates, resets, clock selects, pads equal stock's |
| `uart2` | `uart2: already set up (+030 & 00000201 == 00000201), left alone` | stock's MCU UART set-up kept |
| `lcdc` | `lcdc +080: 0b658000 -> 0b400000` (only if stock had OSD1 panned), then `lcdc: 10 of 11 as after stock Linux, 1 changed`; or `11 of 11 ..., 0 changed` | only OSD1's address moves |
| `gpio` | dumps only, no `->` line | nothing is written |
| any | no `left untouched` / `bad entry` / `cannot map` line | every block was reached |
| stripe | `stripe painted at 0xb400000 (81920 bytes)`, a green stripe at the top of the screen | the fixups finished |
| console | the 6.12 console on the screen (from 0x0B400000) | simplefb and fbcon work on OSD1 |

**Do not flash** if any `->` line appears other than `lcdc +080`, if a block says `left
untouched`, if any `p2000-coldboot:` error line appears, or if the console does not appear on
the screen. Each of those means the table disagrees with the unit's stock state (or a block was
not reachable) and would act differently than designed on a cold start. Also do not flash if
the log line `stick: update ...` says anything but `none on the stick` (the stick was not the rehearsal
stick).

After reading the stick: power-cycle (stock comes back; nothing was written to NAND).

## Result (on the unit, 2026-12-06): passed

`unit.sh jump-install --confirm` (after `git apply install/unit-jump-install.patch`), image
`zImage-install` `eeb5286a…`, stick: SanDisk 3.2Gen1 with `p2000-root.sqsh` `d6c4ed38…`,
`p2000-autostart.off`, `p2000-diag.on`, no `update`. kboot dry run complete, then the jump.
Logs: `kernel-boot/build/k612/logs/session-20261206/rehearsal-run1/` (local, ignored).

- Screen (user): coloured stripes, then the 6.12 console, updating. The green stripe is
  painted once into the console's own buffer (`stripe painted at 0xb400000`) and scrolls away.
- `coldboot.txt` (85 lines): `sys: 18 of 18 as after stock Linux, 0 changed`; `uart2: already
  set up (+030 & 00000201 == 00000201), left alone`; `lcdc +080: 0b658000 -> 0b400000`, `lcdc:
  10 of 11 as after stock Linux, 1 changed`; gpio dumps only; no `left untouched`, error or
  `cannot map` line.
- Kernel log: the forced command line as built; `Machine model: P2000 Linux 6.12 install`;
  memory 184320K; simplefb at 0xb400000 1280x480, console 160x60 at 0.17 s; both MUSB
  controllers in host mode; `ark-restart` loaded (`restart handler ready`, WTCON 0x0); the
  stick enumerated at 1.3 s, `sda1` at 2.4 s; `stick: update none on the stick`; `no carry
  archive: no Wi-Fi or SSH this boot`; stick root mounted at 9.0 s; `autostart off`. No oops,
  panic or warning. (The squashfs xattr and overlayfs xattr lines are the known ones.)
- So every do-not-flash condition is clear. Not covered, as stated above: U-Boot's register
  state, the MCU ready flag, Wi-Fi from reset, and `reboot` through the watchdog (loaded,
  not triggered).
