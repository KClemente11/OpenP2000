# kernel-boot: the OpenP2000 operating system

This directory is the operating system of OpenP2000, an open source alternative OS for P2000
MMI head units (aftermarket CarPlay and Android Auto units for BMW CIC-era cars, ARK1668 SoC).
It holds the Linux 6.12 kernel with its own and ported drivers, the BusyBox initramfs, the
trimmed Debian root for the unit's NAND, the installer stick, the OTA tool, the web interface
and the branding. The UI and the CarPlay stack come from the OpenP2000 fork of LIVI (by Lasse
Heitgres, GPL-3.0), kept as a patch series in `k612/research/patches-proposed/`.

OpenP2000 contains no vendor software. It runs on the unit's original boot loaders (Nboot,
Stepldr, U-Boot), installs through the unit's U-Boot updater, talks to the original MCU
firmware and uses the unit's own Apple authentication chip for CarPlay. Some SoC drivers are
ports of the chip maker's GPL kernel source (ArkMicro, with Hantro and TI code), from
ArkMicro's 4.19 SDK as published by Wh1terat, read from the copy kept by yogihybo's P305 project (an independent open source project for the Limcet P305 unit, not affiliated with Limcet).

| Part | Where |
| --- | --- |
| The current system: Linux 6.12, root images, installer, OTA, web interface, branding | [`k612/`](k612/README.md), [docs/KERNEL_612.md](../docs/KERNEL_612.md) |
| Installing on a unit and going back to the original system | [`k612/install/README-stick.md`](k612/install/README-stick.md) |
| Dated research notes | `k612/research/` |
| The earlier stages, kept as the record: `kboot` (below) and the Linux 4.19 diagnostic image (`k419/`) | this file, [docs/KERNEL_419.md](../docs/KERNEL_419.md) |

The rest of this file is the record of the two earlier stages (2026-11-16 to 2026-11-19).
They ran from the original firmware, which is not part of this repository: `kboot.ko` is
built and checked against the vendor kernel in the vendor update package, which the user
supplies (`P2000_STOCK_ZIP`). "Stock" and "vendor" below mean that original firmware.

## kboot: boot another kernel without writing NAND (earlier stage)

`kboot.ko` is a module for the unit's running vendor Linux 3.4.0. It loads a
zImage, optionally with an appended device tree, from a file such as the USB
stick, then shuts devices down the way the `reboot` command does and jumps to
it. Nothing persistent changes: the image is staged in RAM. If anything goes
wrong, a power cycle boots the stock system from NAND as usual.

It exists because the boot chain offers no NAND-free route on this unit:

- The vendor kernel has kexec compiled out (`sys_kexec_load` is a stub).
- Stepldr only loads `UBOOT.BIN` from the SoC's `mmc0` controller. The
  unit's SD slot is on the MCU board and is read by the MCU itself.
- Stepldr's "USB HOST Booter" routine is never called.
- A USB-first U-Boot boot command would need a NAND environment write.

### How it works

1. Reads the image into pages at or above `low_limit` (24 MiB by default;
   the copy only writes page 0 and `dest` + image size, 16 MiB + about
   3–7 MiB), so the copy can never overwrite them.
2. Builds an ATAG list (core, memory, command line) for physical page
   0 + 0x100, as U-Boot does. The default command line is the running
   kernel's; `extra=` appends to it.
3. Without `go=1`, prints the plan, frees everything and fails the load on
   purpose (`Operation canceled`). That is the dry run.
4. With `go=1`, runs `kernel_restart_prepare()` (reboot notifiers and device
   shutdown) and `syscore_shutdown()`. It then calls the vendor
   `soft_restart()` into `src/kboot_stub.S`, which copies the pages with the
   MMU and caches off and enters the kernel with r0 = 0, r1 = machine type,
   r2 = ATAGs.

Verified against the vendor kernel binary (the decompressed `zImage` from the
pinned vendor archive):

- `soft_restart()` disables the outer cache, cleans the caches, switches to
  the identity map and clears SCTLR I/C/A (`cpu_proc_fin`). `cpu_v7_reset`
  then clears SCTLR.M and jumps to the physical address.
- `machine_shutdown()` is a no-op on this uniprocessor kernel.
- The machine type is 4200 (`ARK1680`).

### Build

```sh
P2000_STOCK_ZIP=/path/to/vendor-update-v20221121.zip rtk proxy sh kernel-boot/build.sh
```

The vendor update package is not in this repository. The script reads the vendor kernel
from the user's copy (SHA-256 pinned) only to check the module against it.

The script builds against vanilla Linux 3.4, configured to match the vendor
kernel: uniprocessor, no preemption, module unload, no modversions, runtime
p2v patching, `PAGE_OFFSET` 0x80000000 and ARM unwind tables. The tarball is
SHA-256 pinned. The build is accepted only if `build/verify.txt` ends with
`VERIFIED`, which requires all of the following:

- `struct module` is 0x148 bytes with `init` at 0xbc and `exit` at 0x140, as
  in the vendor `ark1680_musb.ko`, `musb_hdrc.ko` and `galcore.ko`;
- vermagic is exactly `3.4.0 mod_unload ARMv7 p2v8`;
- every undefined symbol is exported by the vendor kernel;
- the module uses only relocation types the 3.4 ARM loader applies.

### Staged tests on the unit

These need an authenticated SSH control session at `~/.ssh/p2000-ctl`:

```sh
ssh -F /dev/null -M -S ~/.ssh/p2000-ctl -o ControlPersist=4h -fN root@192.168.43.1
```

1. `sh kernel-boot/unit.sh dry-run` uploads the module and the stock zImage to
   `/tmp/kboot` and checks them by read-back. It loads the module without
   `go`, prints the plan and expects `insmod_status` to be non-zero
   (canceled), with no `kboot` module left loaded.
2. `sh kernel-boot/unit.sh jump-stock --confirm` boots the **same** stock 3.4
   kernel through kboot, with `kboot=1` appended. `sh kernel-boot/unit.sh check`
   then reports `KBOOT_BOOT=yes` only if this boot came through kboot. U-Boot
   does not run on this path, so the U-Boot boot logo should not appear.
3. Only after step 2 works: a 4.19 kernel (the ArkMicro `linux-arkmicro` tree (P305 project copy))
   with our 1280×480 RGB888 panel timings and an appended DTB.

### Status

**Dry run passed on the unit (2026-11-16).** Module SHA-256
`a7274fa8ad67173ad225bcc63692f623d1b6b7f1112f8cbbe9bf9970bb28791a`.

- It loaded on the vendor kernel and read the stock zImage (3,255,848 bytes,
  795 pages).
- It staged the stub at physical 0xA85D000 and the list at 0xA868000.
- It built the ATAGs: machine 4200, 180 MiB at 0, and the running command line
  plus `kboot=1`.
- It cancelled as designed and left no module loaded.
- No kernel errors followed, and the UI and CarPlay kept running.

The vendor kernel lacks `KALLSYMS_ALL`, so `unit.sh` passes `mach=4200` and
the current `/proc/cmdline`. BusyBox `insmod` quotes values that contain
spaces itself.

**First jump to the stock kernel hung (2026-11-16, module `a7274fa8…`).**
Wi-Fi dropped about 14 s after the jump started. The screen stayed frozen on
the UI and Wi-Fi never returned, so the user power-cycled the unit, which then
booted normally from NAND. The stock kernel never re-initialised the display,
so the hang came either during device shutdown or very early after the jump.
Nothing more can be told without a console.

That attempt called `kernel_restart_prepare()` while the UI, CarPlay, GPU,
audio and Wi-Fi users were still running. The stock `reboot` runs
`umount -a` and kills every process first (`/etc/inittab` plus BusyBox init).
The next build therefore adds:

- `jump-stock` mirrors that: `killall5 -15`, then `killall5 -9`, then `sync`,
  before loading kboot;
- coloured progress stripes painted into the framebuffers at each stage
  (1 red, 2 green, 3 blue from the module; 4 yellow, 5 white from the stub),
  so the screen shows how far a hung attempt got;
- `fbinfo` (read-only `FBIOGET_*` ioctls) to find the framebuffer physical
  addresses, and `mark-test` to check that a stripe is visible during a dry
  run.

`fbinfo` ran on the unit (approved). Use **`FB=0x0b400000` only**:

- fb0 is at 0x0B400000 (8 MiB, just above `mem=180M`), XRGB8888, stride
  5120, panned to y=480. It is likely the visible UI layer.
- fb2 is at 0x09000000, inside kernel RAM.
- fb1, fb3 and fb4 report 4.7 MiB each, yet their start addresses are only
  4 KiB apart (0x080C9000, 0x080CA000, 0x080CB000). Painting them would
  overwrite kernel memory.

The first `mark-test` (module `02f40a00…`) failed safely with `-ENOMEM`
while staging, before painting anything. It held every page below the old
64 MiB limit, and most free memory (50 MiB) was below it. The default is now
24 MiB (module `6b41d4b2…`), still above the copy destinations. The rerun (module `6b41d4b2…`) staged everything and painted stripe 1, but
the user saw nothing. Reading `/dev/fb0` back showed the stripe present in
both halves on top of the home screen, with alpha 0 (`0x00FF0000`), whereas
the UI pixels are opaque (`0xFF……`). fb0 uses per-pixel alpha, so the markers
are now opaque ARGB (module `04962173…`). With it, `mark-test` painted the
band (read back from fb0 in both halves), and **the user confirmed seeing it
on the screen (2026-11-16 11:00)**.

**Second jump (2026-11-16 11:01, module `04962173…`, `killall5` first).**
Wi-Fi dropped at 11:02:04. The user saw only a red stripe at the stage-1
position, the same place and colour as the leftover `mark-test` stripe, and no
green. About 30 s later the unit rebooted by itself, without a power cycle,
through U-Boot (`check`: `KBOOT_BOOT=no`). No process held the watchdog, and
its first register reads 0.

Reading of both jumps:

- `kernel_restart_prepare()` does not complete. The vendor version runs the
  reboot notifiers (`0x805f9210`), disables usermode helpers, then calls
  `device_shutdown()` and `syscore_shutdown()`, so the second
  `syscore_shutdown()` kboot made was redundant and is removed.
- The self-reset is most likely the vehicle MCU, after the killed
  `MsnCoreApp` stopped its heartbeat. The P305's MCU has an `onHeartBeatTimer`
  link and drives the SoC reset (GPIOB14). In jump 1 the processes were alive
  and nothing reset the unit.

The next build (module `cd397c40…`) adds `shutdown=0`, which skips the kernel
shutdown entirely and goes straight to `soft_restart()`. It also changes
stage 1 to magenta. `unit.sh jump-stock-hard` keeps all processes (and so
the MCU link) alive, runs `ifconfig wlan0 down`, writes a cyan stripe to
`/dev/fb0` (rows 288–319), then jumps with `shutdown=0`.

**Third jump: the handoff works (2026-11-16 11:25, module `cd397c40…`,
`jump-stock-hard`).**

- The user saw the progress stripes, and they stayed on screen until a manual
  restart, so U-Boot never ran.
- Wi-Fi came back without a power cycle, so the stock kernel booted through
  kboot and `MsnCoreApp` got as far as starting `hostapd`.
- The UI never redrew the screen.
- The access point asked for a password.

A normal boot uses `ssid=carplay_xxxx` with the vendor default passphrase.
`MsnCoreApp::enableHostApd` derives the SSID from a cached address, so the
kboot boot most likely brought up a different `carplay_…` name with the same
passphrase. A repeat (11:31) showed the same `carplay_xxxx` SSID with the
passphrase rejected, so the access point beacons but its WPA handshake
fails. The likely cause is that the warm jump did not reset the Wi-Fi chip.
The stock kernel has no initramfs support, so it cannot carry its own logger.
**Fifth jump (2026-11-16 20:26, module `cd397c40…`,
`RMMOD_WIFI=1 … jump-stock-hard`).** It stopped `hostapd` and `udhcpd`,
unloaded `wlan_rtl8821cu`, then jumped.

- All six stripes appeared: magenta, green, blue, yellow, cyan, and a pink
  stripe at the white stage-5 position. So the driver unloaded, and the stub
  copied the image and entered the kernel.
- `carplay_xxxx` came back, but the passphrase was still rejected.

Unloading the driver does not fix the access point, so a Wi-Fi chip left
uninitialised is no longer the leading explanation (`rmmod` does not cut the
chip's power, so it is not fully ruled out).

The Wi-Fi firmware generates the beacons by itself, and association is
handled in the kernel driver. The WPA handshake, however, needs the
userspace `hostapd` to answer in time. So a single cause could explain both
the missing handshake and the missing UI: a stalled or starved userspace,
for example from an interrupt storm by a device the warm jump left running.

Logs from the stock kernel's kboot boot remain out of reach:

- There is no network access in that boot.
- The stock kernel has no initramfs and no framebuffer console.
- The restart erases RAM.

A 4.19 kernel with its own initramfs could write its log to the USB stick
and to the screen.

Each on-unit step needs the user's approval first. Open risks:

- A vendor driver's shutdown hook could hang. The `reboot` command uses the
  same path, which lowers but does not remove this risk.
- A device without a shutdown hook could keep DMA running into the
  destination range during the copy.
- How long the hardware watchdog allows, if it is armed, is unmeasured.

## Diagnostic Linux 4.19 image (`k419/`, earlier stage)

`k419/build.sh` builds a small Linux 4.19.192 image from the ArkMicro 4.19 tree (P305 project copy)
(`github.com/yogihybo/linux-arkmicro`, pinned to commit `fee2b89e…`), for kboot
to boot. It produces `build/k419/zImage-diag`: zImage, built-in initramfs and
appended DTB, about 2.8 MB. Its job is to report how a fresh kernel finds the
hardware after the jump. It is not a usable system.

What it contains:

- **Device tree** (`k419/ark1668_p2000_diag.dts`): the ARK1668 SoC tree with
  only timer, interrupt controllers, GPIO, `uart0` and the external USB port
  (`usb0`, forced to host mode) enabled.
  - NAND, MMC, display controller, PWM (backlight), watchdog, audio, GPU,
    video and other UARTs are disabled.
  - Every clock node loses its `index-value`, `div-value`, `inv-value` and
    `clk-can-change`. The ArkMicro clock driver would otherwise rewrite those
    registers during early boot (including the live LCD pixel clock divider);
    now it only reads them.
  - Two `simple-framebuffer` nodes cover the two halves of the vendor fb0 at
    0x0B400000 (ARGB8888, stride 5120). The display controller keeps scanning
    out what the vendor kernel left, so the kernel console appears on screen
    without a display driver.
- **Kernel config**: built from `ark1668_defconfig`.
  - Removed: modules, MTD/NAND/UBI, MMC, watchdog, the ArkMicro LCD and
    display drivers, PWM, sound, media, Wi-Fi and the USB gadget stack.
  - Added: `APPENDED_DTB` with `ATAG_DTB_COMPAT`, so the memory size and
    command line come from kboot's ATAGs. Also simplefb with fbcon, USB
    storage, VFAT and devtmpfs.
- **Initramfs** (`k419/initramfs/init`, static BusyBox from Debian bookworm
  armel):
  - mounts the first FAT USB stick it finds;
  - every 2 s, up to 150 times, writes `p2000-diag/runN/snap-NNN.txt` with
    dmesg, `/proc/interrupts`, iomem, platform devices and drivers, USB
    devices, clocks and GPIOs, then syncs;
  - copies `fb0` to `fb1`, so the console shows whichever half is scanned out;
  - never reboots.

`build/k419/verify.txt` must end in `VERIFIED`. It checks:

- the config symbols above;
- the absence of NAND, MMC, LCD, watchdog and PWM code in `System.map`;
- the clock properties removed from the DTB;
- the disabled nodes and `usb0` in host mode;
- the zImage magic and the appended DTB;
- that the image fits kboot's 7 MiB limit.

The built-in drivers that bind are:

- the PL310 L2 cache and the two PL192 VICs;
- the clock tree (read-only, as above) and pin control (pin groups only, no
  hogs);
- the four GPIO banks, whose probe only disables GPIO interrupts;
- the DMA controller, whose probe stops channels left running;
- `uart0` and the timer;
- the `usb0` NOP PHY and MUSB glue, which soft-resets the controller and
  power-cycles the port's VBUS (GPIO 126; ID pin GPIO 76);
- the two simple framebuffers.

The P305 project's live GPIO table for the same vendor kernel lists GPIO 117/126 as
`usb_pwr` and 1/76 as `usb_id`.

Unit steps, each needing the user's approval:

1. `FB=0x0b400000 sh kernel-boot/unit.sh dry-run-419` stages the image
   through kboot and cancels (expect "appended DTB found").
2. With a FAT32 stick in the unit's USB port and no phone connected:
   `FB=0x0b400000 sh kernel-boot/unit.sh jump-419 --confirm`. It uses the
   same pre-jump steps as `RMMOD_WIFI=1 jump-stock-hard`. Expected: the
   stripes, then a black text console. The vehicle MCU may reset the unit
   about 25 s after the jump (no heartbeat); otherwise the user restarts it.
   Afterwards the stick holds `p2000-diag/runN/`.

Not established: whether 4.19's timer, VIC and USB come up on this board after
a warm jump, and whether the MCU resets the unit and when. Writing to the stick
at the moment of a reset can leave its FAT dirty, so use a spare stick.

**4.19 dry run passed on the unit (2026-11-17, module `cd397c40…`, image
`85da14f0…`).**

- kboot found the appended DTB (15,777 bytes after a 2,778,688-byte zImage,
  683 pages to 0x1000000).
- It staged the stub at 0x2529000, above the 24 MiB limit and far from the
  copy's end at about 0x12AA000.
- The ATAGs give 180 MiB and the command line
  `console=tty0 loglevel=8 clk_ignore_unused rdinit=/init kboot=1`.
- The load cancelled as designed, and no module was left loaded.

Read-only GPIO check: exported GPIO 91 is an output at 1, matching the P305 project's
Bluetooth enable pin. The USB pins are held by the kernel and are not visible
without debugfs, which is not mounted and was left alone.

**First 4.19 jump: Linux 4.19 boots on the unit (2026-11-17 21:14, image
`85da14f0…`).**

- The user saw the stripes, then 4.19 kernel output on the screen. So kboot,
  the decompressor with appended DTB and ATAGs, the interrupt controllers,
  the timer and the console on the vendor framebuffer all work after the warm
  jump.
- The init loop kept reporting no USB stick, with no block devices, until the
  user force-rebooted. Nothing reached the stick.
- The unit did not reset by itself during the minutes 4.19 ran. Whatever
  reset it in jump 2 was not a plain missing heartbeat after the jump.

Cause: `musb_ark` looks its PHY up by node name (`usb0-phy` for `usb0`), and
in `ark1668.dtsi` that node is the one labelled `usb1_phy`. The diagnostic
tree enabled only the other one, so `usb0` never probed. The P305 project's board tree
enables both.

Image `f22c7b4a…` enables both NOP PHY nodes, and `verify.sh` now checks them.
The verifier's device-tree step also fails the build if it cannot run.
When no stick is found, `init` now prints the USB-related kernel messages,
the MUSB interrupt counts and the USB bus list on the screen every 30 s.

**Second 4.19 jump: logs on the stick (2026-11-17 21:22, image `f22c7b4a…`).**

- 4.19 started `init` 0.86 s after the decompressor and enumerated the SanDisk
  stick on `usb0` at 1.05 s. It mounted the stick at 2.98 s, then logged until
  91 s, when the user restarted the unit.
- The 42 snapshots are in `validation/k419-run1-20261117/` (ignored) and
  summarised in `validation/kboot-20261116/jump419-2-result.txt`.
- Kernel: 4.19.192 on a Cortex-A5 r0p1 at 690 MHz, with the L2C-310 (128 KiB)
  enabled and 180 MiB of RAM.
- The clocks were read back without being written: DDR 426 MHz, AHB 162 MHz,
  APB 81 MHz, LCD 40.5 MHz.
- No kernel errors, and no unexpected interrupts: only the timer, the two
  `usb0` lines and the DMA controller are requested.
- `usb0` uses GPIO 76 (`usb_id`, out low) and 126 (`usb_pwr`, out high), as
  the P305 project documented.

## Wi-Fi and SSH under 4.19 (earlier stage; built, not yet run on the unit)

The goal is to work on 4.19 live over the same network and SSH identity the
stock system uses: same SSID and passphrase, same address, same host key and
the same owner login. The existing host pin in `ssh/config/known_hosts` then
applies unchanged.

**kboot initrd support** (module `6b1e35e8…`):

- `initrd=PATH` loads a newc cpio archive to `initrd_addr` (default
  0x01700000, 1 MiB maximum, below `low_limit`) and passes it with
  `ATAG_INITRD2`.
- The 4.19 decompressor turns that into `linux,initrd-start/end`, and the
  kernel unpacks it over the built-in initramfs.
- kboot now zeroes every page it staged before freeing it, for example after
  a dry run, because the archive holds the host key.

**Carry archive** (`k419/carry.sh`): runs on the unit just before the jump and
writes `/tmp/kboot/carry.cpio`, mode 0600, in the 0700 kboot directory on
tmpfs. It never leaves the unit and is never printed.

- It refuses to run unless `/var/run/p2000-ssh-seed/ready` shows that the
  unit's random device was seeded this boot. It also checks that the BusyBox
  applets it uses exist.
- It carries:
  - `/usr/sbin/dropbear` and `/usr/sbin/p2000-seed`;
  - the host key `/data/p2000-ssh/dropbear_ed25519_host_key`;
  - the owner credential (`owner.credential`) and enrolled keys
    (`owner-keys/authorized_keys`), plus `/etc/p2000-ssh/authorized_keys` if
    present;
  - `/tmp/hostapd.conf`, `/etc/udhcpd.conf` and `wlan0`'s address and mask;
  - a fresh 512-byte sample of the unit's `/dev/urandom`.
- The persistent seed files (`seed`, `seed.in-use`, `seed.next`) are never
  carried.
- An emulated run against a mock unit produced the expected archive and modes.

**4.19 image** (`zImage-diag` `e2b2acc5…`, 4.15 MB):

- `usb1`, the internal Wi-Fi chip's port, is enabled in host mode. Its probe
  power-cycles the chip through GPIO 117.
- The Realtek 8811CU driver is built in with cfg80211 (the ARK platform block
  of its Makefile). `patches/0001-rtl8811cu-own-kconfig-symbol.patch` fixes
  its Makefile, which registered the object under `CONFIG_RTL8821CS`, so a
  built-in build produced nothing. The build resets the pinned tree and
  applies the patch each time.
- The initramfs adds a static `hostapd` 2.10, built from Debian bookworm's
  signed `wpa` source (`2:2.10-12+deb12u3`) with internal crypto, nl80211
  only, and no EAP or RADIUS. It also adds `/etc/passwd`, `group` and
  `shells` for root.
- `init` brings the network up from `/carry` in the background:
  1. credits the seed with `p2000-seed`, then deletes it;
  2. waits up to 60 s for `wlan0` and gives it the unit's address;
  3. starts `hostapd` with the unit's configuration, then `udhcpd`;
  4. recreates `/data/p2000-ssh/owner.credential` (0700/0600, root), as the
     owner Dropbear build requires;
  5. starts the unit's Dropbear with its host key on port 22, with forwarding
     disabled as on the stock unit.
- Each step reports to the screen. `hostapd`, Dropbear and the bring-up logs
  go into the USB-stick snapshots.

`unit.sh dry-run-419` and `jump-419` now build the carry archive on the unit
and pass it with `initrd=`. The dry run deletes it afterwards.

Open points: AP mode on channel 36 depends on the driver's own channel plan
(as with the stock driver). The Dropbear invocation and BusyBox applets should
be confirmed read-only on the unit before the first run.

**Read-only checks and the carry dry run passed on the unit (2026-11-18,
module `6b1e35e8…`, image `7006cd67…`).**

- BusyBox 1.25.0 has every applet `carry.sh` uses; `tr`, `head`, `cmp` and
  the checksum tools are absent.
- The seed marker reads `ready`.
- `/data/p2000-ssh` holds the host key, `owner.credential` and an empty
  `owner-keys`, so login is by owner password.
- The running server is the owner Dropbear, staged as a copy of
  `/usr/sbin/dropbear` in `/tmp/p2000-ssh-live` and started with
  `-F -E -j -k -T 3 … -p 192.168.43.1:22 -c session-shell.sh`. The 4.19
  launch now also passes `-T 3`.
- `hostapd.conf` uses `driver=nl80211`, `ctrl_interface=/var/run/hostapd`,
  5 GHz channel 36, 802.11n and WPA2-PSK/CCMP.
- `udhcpd.conf` keeps leases in `/data`, which is RAM under 4.19.
- The dry run:
  - `carry.sh` built a 275,536-byte archive (owner credential as the login
    material);
  - kboot staged it as 68 pages to 0x1700000, with the 4.15 MB image to
    0x1000000 (ending near 0x13F6000);
  - kboot cancelled, the archive was deleted and no module was left loaded.

**First Wi-Fi jump (2026-11-18 12:22, image `7006cd67…`): driver up, no
access point.** The stick's `run2` shows:

- The seed was credited, and `crng init` was done at 1.49 s.
- `usb1` power-cycled the chip through GPIO 117. The RTL8811CU enumerated
  at 1.56 s and the driver created `wlan0` (and `wlan1`); `wlan0` came up as
  192.168.43.1/24.
- `hostapd` then rejected the unit's configuration. Its 802.11u interworking
  items (`access_network_type`, `internet`, `asra`, `esr`, `uesa`,
  `venue_group`, `venue_type`) were not compiled in, so no access point
  started and Dropbear was not launched. The `carplay_xxxx` entry the user's
  Mac offered was its cached network.

This also casts doubt on the earlier reading that the stock-kernel jumps had
a beaconing access point whose handshake failed. That evidence was likewise
only the Mac's network list.

Image `f9a5b875…`:

- builds `hostapd` with `CONFIG_INTERWORKING` and `CONFIG_HS20`;
- retries with only the essential WPA2 settings if the unit's file is ever
  rejected;
- checks in `verify.sh` that `hostapd` parses every setting name the unit
  uses (`hostapd/unit-items.conf`, with placeholder values).

**Second Wi-Fi jump (2026-11-18 12:29, image `f9a5b875…`): configuration
accepted, channel refused.**

- `hostapd` parsed the unit's file, then refused channel 36: "Frequency 5180
  … not allowed for AP mode, flags … NO-IR".
- The chip's EFUSE channel plan is `0x7F` (worldwide). Under that plan this
  driver version allows no access point on 5 GHz, and no country was set.
  The stock driver, loaded without parameters, permits channel 36.
- In the driver's own regulatory table, Australia (`AU`) maps to 5 GHz plan
  `0x1B` (`RTW_CHD_5G_52`), where channels 36–48 are active.

`unit.sh` now requires `WIFI_COUNTRY` (for example `AU`) for `dry-run-419` and
`jump-419`, and passes `rtl8811cu.rtw_country_code=…` on the 4.19 command line.
The parameter is confirmed in `vmlinux`. Image `01fbe9b4…` also records the
driver's channel plan in the snapshots.

**Third Wi-Fi jump: SSH into Linux 4.19 on the unit (2026-11-18 12:36,
image `01fbe9b4…`, `WIFI_COUNTRY=AU`).**

- 65 s after the jump started, `192.168.43.1` answered and port 22 was open.
- The user joined `carplay_xxxx` with the usual passphrase and logged in with
  the owner password, with no host-key warning.
- Over SSH:
  - `uname` reports Linux 4.19.192, and the driver uses country `AU`, with
    channels 36–48 and 149–165 active.
  - `hostapd`, `udhcpd` and the unit's Dropbear run from `/carry`. Dropbear
    logged "Password auth succeeded for 'root'".
  - 160 MB of 173 MB were free.
  - The kernel log has only expected warnings (no `regulatory.db`, and
    Realtek rate and HALMAC version notices at probe).
- The record is in `validation/kboot-20261116/k419-ssh-session1.txt` and
  `jump419-5-result.txt`.

From here, 4.19 bring-up can be done live over SSH. Restarting the unit
returns it to the stock system.

## Display: the ARK1668 LCD driver with the P2000 panel (built, not yet run)

The panel setup comes from the live LCD controller registers the stock kernel
programmed. They were read over SSH from the running 4.19 boot with `devmem`
and saved in `validation/kboot-20261116/lcdc-regs-live.txt`.

| Item | Value |
| --- | --- |
| Panel | Parallel RGB888, 1280×480 |
| Horizontal (front porch / back porch / sync) | 60 / 10 / 16 pixels |
| Vertical (front porch / back porch / sync) | 5 / 4 / 5 lines |
| Pixel clock | 40.5 MHz (`lcdclk` = 324 MHz system PLL ÷ 8) |
| Refresh | 60.02 Hz |
| Polarity | HSYNC active high, VSYNC active low; DE and pixel clock not inverted |
| Graphics layer (OSD1) | ARGB8888, format 6, address `0x0B658000` |
| Colour adjust (VP) | `0x0040807B` |
| Layer priorities (`MODE_LCD_REG0/1`) | `0x03000204` / `0x00033001` |

**Device tree:** `lcd@e0500000` is enabled with these timings and VP values.
It deliberately has no `lcdcon-backlight`, no `power-control-gpio` and no
pin-control states, so the backlight, panel power and pin multiplexing are
not touched. The LCD clock divider stays as found, because `lcdclk` has no
`clk-can-change`. `simplefb` remains as a console fallback.

**`patches/0002-ark1668-lcdfb-p2000-priority-and-palette.patch`:**

- Without `lcd-priority`, it keeps the firmware's layer priorities; the
  driver's fixed default would clear REG1 bits 16–17.
- It keeps the bits outside the driver's timing fields in TIMING0–2. Stock
  TIMING0 has bit 30 set (`0x40F0243B`) and its meaning is undocumented.
- It adds an opaque 16-entry truecolor palette and `setcolreg`. The driver
  had neither, and the ARK framebuffer registers before `simplefb`
  (`subsys_initcall`), so the console would bind to it and dereference NULL.
  The P305 project's kernel had no framebuffer console.

**Predicted register state after probe, compared with the live dump:**

- Identical: TIMING0–2, CONTROL (`0x03600081`), OSD1 control, size and
  position, background colour, colour conversion, VP, dithering, priorities,
  the pixel-clock polarity (`SYS 0x70`), the pin-mux R group (`0x11111111`)
  and the clock divider.
- Intended differences:
  - OSD1 address: page 0 (`0x0B400000`) instead of `0x0B658000`.
  - Interrupt enable: the frame interrupt only (`0x1` instead of `0x189`).
  - OSD1 black colour key enabled (`0x01108080`). Only OSD1 is enabled, so
    keyed black shows the black background.

On the unit, the snapshots and `devmem` will show whether the result matches.

**First LCD-driver jump (2026-11-18 12:52, image `cd7ac334…`): black screen,
stopped in early boot.**

- The stripes gave way to a black screen and nothing followed: no Wi-Fi,
  and no new run on the stick.
- So the kernel stopped during the initcalls, in or after the LCD driver's
  probe, and before USB.
- The leading suspect is not yet established. The driver's "tmp test" block
  registers four extra framebuffers copied by `memcpy()` from its own
  `fb_info`, including list heads. Our kernel binds the framebuffer console
  to it, and the P305 project's kernel had no console.

For the next run, image `9840ab9f…`:

- `patches/0003-ark1668-lcdfb-p2000-start-on-request.patch` drops the
  boot-time initcall. The driver registers only when
  `/sys/module/ark1668_lcdfb/parameters/start` is written after boot, over
  SSH. `ark1668_lcdfb_init_fbinfo()` loses `__init`, since probe can now run
  after boot. The console stays on `simplefb`.
- `init` mounts the stick with `-o sync` and streams `/proc/kmsg` into
  `kmsg.log`, so a fault during the start reaches the stick.
- `netconsole` is built in, so it can be pointed at the operator's Mac over
  SSH before the start.

**Starting the LCD driver on request (2026-11-18 13:01, image `9840ab9f…`):
the crash, caught live.**

- The boot without the LCD probe answered over SSH 13 s after the jump.
- Netconsole was pointed at the Mac before writing `start`. It showed a
  NULL dereference 12 ms after the driver registered, and then the unit
  stopped answering.
- The driver installs its interrupt handler (`request_irq()`) before
  initialising the wait queue and work item that the handler uses.
- After the warm handover the frame interrupt is still enabled and pending
  (`INT_CTL 0x189`, `INT_STATUS 0x33`), so it fires at once. The P305 project
  boots cold from its own U-Boot, which leaves these interrupts off.
- This also explains the earlier black screen at boot.

`patches/0004-ark1668-lcdfb-p2000-irq-init-order.patch` initialises that
state first, and masks and clears the controller's interrupts before
installing the handler. Image `b89d24c0…` is built and verified.

**The 4.19 LCD driver drives the panel (2026-11-18 13:08, image `b89d24c0…`,
patches 0001–0004).**

- Writing `start` over SSH probed the driver with no fault. It created `fb2`
  (1280×1440 virtual, triple-buffered in the 10 MiB area at `0x0B400000`)
  plus the driver's four copies, `fb3`–`fb6`.
- The frame interrupt runs at about 60 Hz.
- The controller registers match the stock setup except for the intended
  changes: OSD1 on page 0, the black colour key, and only the frame interrupt
  enabled and cleared.
- TIMING0/TIMING1 bit 30 turns out to be live status. It moves between the two
  registers across reads of the stock state, so it is not configuration.
- The clock, pixel-clock polarity and pin-mux registers are unchanged.
- The evidence is in `validation/kboot-20261116/jump419-8-lcdstart-result.txt`
  and the register dumps there.

The user confirmed the picture looks right with the 4.19 driver in control:
a stable, correctly placed console.

**LCD driver back at boot (image `0397630a…`, built, not yet run).**

- With the interrupt fix in 0004, patch 0003 again registers the driver at
  boot, so the console binds to the ARK framebuffer directly.
- `LCD_BOOT=0` in `unit.sh` adds `ark1668_lcdfb.boot=0` to the command line,
  which restores the deferred start over SSH for debugging.

## Video layer (built, not yet run)

Research (the P305 project's notes and the 4.19 sources, summarised by a subagent):

- On the stock system, CarPlay and Android Auto decode H.264 with
  `/usr/lib/libmfc.so`, the Hantro decoder library. It is used by `sink`
  (Android Auto), `carplay`/`libScreenStream.so`, `MsnCoreApp` and others.
- `libmfc.so` needs `hx170dec` (ioctls 3/4, then direct register access
  through `/dev/mem`, completion by SIGIO) and `memalloc` (`_IOWR('k',1)`).
- The P305 project's 4.19 versions keep those numbers. Under 4.19, Android Auto video
  was confirmed on their hardware; CarPlay video was not.
- Decoded frames reach the screen through the LCD driver's video layers,
  `fb3` and `fb4`. Layer = framebuffer number, which is why the ARK driver
  must be `fb0`.
- The ioctls involved:
  - `ARKFB_INIT_VIDEO_DISPLAY` (`0x403c4f37`, format `0x11` = NV12);
  - `ARKFB_SET_FB_ADDR` (`0x40104f2a`, applied at the next vsync);
  - `ARKFB_SHOW_WINDOW_REAL` / `ARKFB_HIDE_WINDOW_REAL` (`0x4f2b` / `0x4f2c`).
- Video shows through where the UI paints black, via the OSD1 colour key.

First test, `k419/tools/videotest.c`, built into the image as
`/bin/p2000-videotest` (image `f75e665a…`):

- It allocates two contiguous NV12 1280×480 frames from `/dev/memalloc`
  (CMA) and fills them with eight vertical colour bars and a white border.
- It initialises `fb3` as a video layer exactly as the stock `libarkcmn`
  does, queues the frames with `ARKFB_SET_FB_ADDR`, shows the layer and
  flips between the two frames once a second.
- At the end it hides the layer before the buffers are freed.
- It needs no decoder, and touches only the video layer.

**Video layer test results (2026-11-18 13:20–13:27, image `f75e665a…`).**

- Boot with the LCD driver at boot: the console switched to the ARK
  framebuffer at 0.19 s with no fault.
- `fb3` (video layer 1) was configured correctly but never appeared, even with
  OSD1 cleared to transparent: the user saw a black screen.
- `fb4` (video layer 2) showed the full-screen bars, flipping every second.
  The user confirmed it on the screen.
- So `memalloc`, NV12 (`0x11`) and the vsync-applied `ARKFB_SET_FB_ADDR` all
  work under 4.19.
- With the stock layer-priority registers (`0x03000204` / `0x00033001`,
  preserved by patch 0002), only video layer 2 is composited. That is the
  layer the stock system last used.
- Video shows only where OSD1 pixels have alpha 0. Opaque black console
  pixels cover it, and the OSD1 black colour key does not make them
  transparent.

The user confirmed the bar colours in the expected order, so the NV12 chroma
order and colour conversion are correct.

## Hardware H.264 decode (works on the unit)

**Kernel:** image `57054adf…` enables `CONFIG_ARK_HX170DEC` (the P305 project's 4.19
driver, with its SIGIO `fasync` fix) and the `vdec@e0900000` node: IRQ 24,
`mfcclk` read-only, no animation memory, so its probe skips the boot-animation
path. `init` links `/tmp/dev/hx170` and `/tmp/dev/memalloc`, the paths the
stock `libmfc.so` opens.

**Test pack** (`k419/h264/build.sh` writes `build/k419/h264/`, 5.7 MB):

- **Library:** the unit's own `libmfc.so` (Hantro H264Dec API 1.1, reported by
  `H264DecGetAPIVersion`).
- **Runtime:** the unit's own loader, `libc` and `libdl` (glibc 2.27), all
  copied from the extracted stock rootfs and listed in `MANIFEST.sha256`.
- **Harness:** `p2000-h264test` (`k419/tools/h264test.c`), linked against
  that glibc and needing nothing newer than `GLIBC_2.4`.
- **Clip:** `clip.h264`, a 10 s 1280×480 30 fps Constrained Baseline stream
  from ffmpeg `testsrc2`.

**What the harness does:**

1. Loads the stream into a `memalloc` buffer.
2. Decodes it with `H264DecInit` / `H264DecDecode` / `H264DecNextPicture`.
3. Hands each picture's physical address to `ARKFB_SET_FB_ADDR` on `fb4`,
   with no copy.
4. Checks the picture layout at run time first: it prints the raw words,
   matches width and height against `H264DecGetInfo`, and accepts a physical
   address only inside the CMA pool.

**Emulation result:** the stock loader, glibc and `dlopen(libmfc.so)` all
worked; the run stopped only where `/tmp/dev/memalloc` was needed.

`unit.sh h264-test`, on the running 4.19 boot, uploads the pack to
`/tmp/h264` with read-back hashes, runs the harness with the console layer
kept transparent, and prints its log and the decoder's kernel messages.

**Unit result (2026-11-19, image `57054adf…`, `validation/kboot-20261116/h264-run1.txt`):**

- `hx170dec` probed at boot: product ID `0x6731`, revision 2.57.8, IRQ 40
  (Linux number), misc minor 63.
- `H264DecInit` returned 0, and `H264DecGetInfo` reported 1280×480.
- `H264DecPicture` layout: words 0/1 are the width and height, word 6 is the
  user-space address and word 7 the physical address of the NV12 picture
  (first picture at `0x04500000`). The decoder used four 1,077,248-byte
  picture buffers from CMA.
- 300 pictures were decoded and shown on `fb4` in 10.0 s (30.0 fps, paced by
  the harness), with 0 decode errors. All `memalloc` buffers were freed at the
  end.
- The user confirmed the moving test pattern played on the panel.

So the stock CarPlay/Android Auto decoder library works unchanged on the 4.19
kernel, end to end, from the stream to the panel with no copy. The 30 fps
figure is the harness's pacing, not the decoder's limit; the decoder's
unpaced throughput has not been measured yet.

## MCU listener (works on the unit)

The protocol work is in [docs/vendor-system/MCU.md](../docs/vendor-system/MCU.md#socmcu-link-static-analysis-2026-11-19).
Image `d9410abb…` (VERIFIED) adds a receive-only view of the MCU link:

- **uart2 enabled, receive-only.** `&uart2` (`0xE8000000`, `vich` 12) is
  enabled with no pinctrl state, so the pin mux the stock boot set is left
  alone. Patch 0005 adds the device-tree property `p2000,rx-only` to the ARK
  UART driver: every control-register write has its transmit-enable bit
  cleared, `start_tx` discards queued bytes (tty echo included) and
  `break_ctl` does nothing. The MCU therefore receives nothing from 4.19.
- **`p2000-mculisten`** (`k419/tools/mculisten.c`) opens the port read-only,
  115200 8N1 raw, and prints each valid frame with a time stamp and a
  decoding: keys 13/21, status 13/13 (ACC, reverse = bit 1, headlights =
  bit 0), version 13/32, 16/16 camera overlay, 16/10 radar, 16/11
  steering. It also watches GPIO 5 (reverse, active low) through a read-only
  `/dev/mem` mapping, without requesting the line. It was tested on the Mac
  through a pseudo-terminal with the November capture's frames, noise, a
  corrupt frame, a split frame and back-to-back frames.
- **init** finds uart2's tty by address (4.19 numbers ports first come, first
  served), starts the listener before Wi-Fi, logs to `/var/log/mcu.log`, and
  copies the log plus `/proc/tty/driver` counters into each stick snapshot.
- `unit.sh mcu-log` prints the log, the serial counters (the MCU port's `tx`
  must stay 0) and the driver's probe lines.

What to expect: after a kboot jump the MCU has not restarted, so its ready
flag is still set and key events (13/21) should arrive when the controller is
turned or pressed. The MCU also re-sends 13/13 about every 8 s because it
never gets 13/54. Reverse should show as GPIO 5 and 13/13 bit 1 together.

**Unit result (2026-11-19, image `d9410abb…`, kboot from stock with ignition
on, `validation/k419-mcu-20261119/mcu-log.txt`):**

- 63 frames in about 145 s, all with valid checksums, sequence numbers `ba`
  to `fa` with no gaps, no bytes skipped. The MCU port's counters ended at
  `tx:0 rx:595`: nothing was sent to the MCU.
- With no 13/54 from the SoC, 13/13 arrived every 8.1 s, payload `0c`
  (ACC on, constant bit, not reversing, headlights off).
- **Controller:** turning it produced key 03 (7 clicks, about 55 ms apart)
  and key 04 (10 clicks), each a press/release pair 4 ms apart. The MCU
  ready flag survived the jump, as expected. Menu and CD presses, which
  the user also made, produced **no** UART frame, so those buttons reach
  the stock system some other way, or not at all on this MCU build.
- **Reverse, twice:** 13/13 with bit 1 set (`0e`) first, 16/16 `01` (rear
  overlay) 400 ms later, then GPIO 5 went low **about 450 ms after the
  13/13** frame. On release GPIO 5 went high about 450 ms after 13/13
  cleared. The four transitions lagged by 446 to 452 ms. While reversing,
  16/11 steering and 16/10 radar arrived every 0.6–0.7 s (all zero:
  wheel straight, no parking sensors reporting).

The fixed 450 ms lag in both directions matches the MCU outputs that change
about 500 ms after a camera view starts (PA1 or PC7 in the static analysis).
So GPIO 5 is very likely driven by the MCU, not by the reverse wire directly
(inferred from timing; the board trace is not confirmed). Either way the
UART's 13/13 bit 1 is the earlier of the two reverse signals.
