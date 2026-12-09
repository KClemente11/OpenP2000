# Linux 4.19 on the unit: status and plan

> This is the record of the earlier stage (2026-11-19). OpenP2000 now runs
> Linux 6.12; see [KERNEL_612.md](KERNEL_612.md). The 4.19 kernel was run with
> the unit's original firmware as userspace, which is not part of this
> repository; "stock" and "vendor" below mean that original firmware.

Goal: replace the vendor Linux 3.4 kernel on the unit with the ArkMicro 4.19 SDK, P305 project copy
(github.com/yogihybo/linux-arkmicro, pinned commit `fee2b89e`), installed, running
the product userspace. A later port of the result to 6.1 is a possible follow-on,
so our changes stay small, documented patches plus device tree.

Stage-by-stage results and commands are in
[`kernel-boot/README.md`](../kernel-boot/README.md); the MCU link is in
[MCU](vendor-system/MCU.md). Inventories behind this plan (2026-11-19, local, ignored):
`validation/userspace-kernel-inventory-20261119/inventory.md` (what the stock
userspace needs from the kernel, from the byte-stock `rootfs.img`) and
`validation/limcet-419-survey-20261119/survey.md` (what the P305 project's tree provides
and has shown on its unit).

## Proven on this unit under 4.19

All through `kboot.ko` from a running stock system (RAM only, no NAND writes),
with a BusyBox initramfs:

| Area | Result |
| --- | --- |
| Boot | 4.19.192 boots; USB-stick logging; netconsole |
| Network | the unit's own access point and owner SSH (same host key) |
| Display | ARK LCD driver at 60 Hz with the console on the panel (patches 0002–0004) |
| Video layer | NV12 from CMA on `fb4` with correct colours, vsync flips |
| Decode | stock `libmfc.so` on hx170: 300 frames at 1280×480, paced 30 fps, 0 errors |
| MCU | receive-only uart2 (patch 0005): keys, status, reverse; `tx` 0 |
| Reverse input | GPIO 5 (active low) follows the MCU's 13/13 bit1 by about 450 ms |

## What the P305 project has shown (same SoC and boot chain)

The P305 project is yogihybo's independent open source project for the
Limcet P305 unit, like mine for the P2000. It is not Limcet's and does not
speak for Limcet.

From the project's documents, mostly a user's verbal confirmations in a test diary:
stock MsnCoreApp/`sink`/`blueware` run on 4.19 with a swapped NXP 6.2.4
`libGAL` and their own galcore; the LCD after adding the 3.4 framebuffer
ioctls; H.264 decode with Android Auto video; ALSA audio; Wi-Fi AP with
wireless CarPlay and Android Auto connecting; Bluetooth; RTC. They boot their own
U-Boot 2018.07 from the SoC's SD slot with root on SD/USB ext4 and never
install to NAND. Open on their side: aftermarket reverse camera (RN6752 /
ITU656), wired Android Auto, wired CarPlay beyond detection, and NAND beyond a
correct bad-block scan (no page reads or UBI attach shown). Their SD route is
closed to us: our SD slot is on the MCU board.

Leads and traps from the survey:
- `ark_wdt` at the pinned commit starts a 15 s hardware reset at probe and
  nothing feeds it. Any image enabling it must feed `/dev/watchdog` or patch
  the probe. Our image keeps it disabled, so there is no restart path yet.
- Their tree carries a vendor `galcore.ko` 5.0.11.28018 built for 4.19.192, the
  same version as the stock `libGAL`, never used by the P305 project. If it loads with a
  matching config, the unmodified stock GPU and DirectFB libraries may run.
- Their committed `ark1668_defconfig` is not the configuration they booted.

## What the stock userspace needs (summary)

Boot: `inittab` → `rcS` (proc, sysfs, ramfs, `mdev -s`, UBI `/data`) → console
shell runs `/etc/profile` → `MsnFirstInit`, galcore, `MsnCoreApp` →
`/etc/all.sh` (memalloc, hx170dec, musb, gadgets, otg) and `/etc/hostapd.sh`
(Wi-Fi module). rcS never mounts `/dev`, so devtmpfs must automount.

| Priority | Needs |
| --- | --- |
| UI boots | UBI/UBIFS root and `/data`; `ttyS0` console; `arkfb0..4` with the ARKFB `'O'` ioctls, `/dev/ark_display`, `/proc/display`; galcore matching libGAL 5.0.11; SysV IPC, VT console; `ttyS2` MCU, `ttyS1` encryption adapter (4800); an evdev input; ALSA card 0 (`hw:0,0`, `hw:0,1`); a restart handler |
| Wireless CarPlay / AA | memalloc + hx170dec **as modules at `/lib/modules/3.4.0/`** (scripts `insmod … \|\| exit 1`); `fb4` video ioctls; musb host + a 4.19 `wlan_rtl8821cu` module under the stock file name; cfg80211 AP; `ttyHS1` at 1.5 Mbaud + `gpio91` (stock global numbering) + legacy BSD ptys for the userspace Bluetooth stack; `/dev/i2c-0` with i2c-dev for the MFi chip; ALSA capture |
| Wired CarPlay | MUSB dual-role with runtime `mode` at `/sys/devices/platform/musb-ark1680.0/musb-hdrc.0/mode`; usbfs; the vendor `g_ncm.ko`/`g_eap.ko` with the iAP2 function (`/dev/iap`), loadable at the 3.4.0 paths |
| Nice to have | reverse camera (`/dev/carback`, `/dev/dvr`, RN6752), PWM backlight paths, BD37033 sound processor, MMC/USB media, mtd access to arkdata/bootlogo/env |

Main traps: hard-coded `/lib/modules/3.4.0/*.ko` paths and module
insert/remove checks against `/proc/modules`; legacy platform-device names in
sysfs paths (`musb-ark1680.N`, `pwm-backlight`, `i2c-gpio.1`) that a device-tree
kernel names differently; serial, GPIO and I2C numbering must match 3.4.

## Kernel choice

4.19's upstream long-term support ended in December 2024 (CIP keeps a 4.19
branch). On kernel.org's releases page (last updated 2026-02-25) the long-term
kernels run to: 6.1 and 6.6 December 2027, 6.12 and 6.18 December 2028; mainline
is at 7.4-rc as of 2026-11-19. 6.12 is the preferred long-term target: it ties for
the latest projected end of life, mainline `rtw88` has supported the RTL8821CU
over USB since 6.2, the Hantro V4L2 decoder is mature, and the vendor drivers the
stock userspace needs (ARK framebuffer ioctls, `hx170dec`/`memalloc`, galcore, the
iAP2 gadget, ARK audio, the NAND controller) port to it with less API churn than
to later kernels. Mainline does not support the ARK1668 itself; that support
comes from the ArkMicro 4.19 tree (P305 project copy). 4.19 remains the working reference for what the
hardware and the stock userspace need.

A Linux 6.12 spike checks this on the unit: [`kernel-boot/k612/`](../kernel-boot/k612/README.md)
(minimal machine support, the ported ArkMicro timer, a self-contained device
tree; 2.0 MB image). It booted on the unit through kboot on 2026-11-19 and
showed its console and heartbeat (user-confirmed on screen), so the timer port
and mainline VIC, PL310 and simplefb work on the ARK1668.

## Plan

Each stage runs through kboot and the USB stick before anything touches NAND.
Unit actions are confirmed step by step.

1. **Stock UI on 4.19 from a USB stick.** Put the byte-stock rootfs on an ext4
   stick partition, boot 4.19 by kboot with root on the stick and a RAM `/data`.
   Build 4.19 drivers as modules under the stock file names in
   `/lib/modules/3.4.0/`, and keep any rootfs overlay to the few scripts that
   cannot be satisfied by the kernel. Bring up in order: framebuffers and
   `/dev/ark_display`, galcore (try the vendor 4.19 build first), input, ALSA,
   serial ports. The stock app transmits to the MCU (13/59 ready, settings),
   so the MCU port must leave receive-only mode here. Done when MsnCoreApp
   draws its home screen and responds to the controller.
2. **Wireless CarPlay and Android Auto end to end.** Wi-Fi module under the
   stock name, `ttyHS1` + `gpio91` + BSD ptys for Bluetooth, `i2c-0` for MFi,
   ALSA capture, decode modules. Done when a phone projects with audio.
3. **Wired CarPlay and the reverse camera.** Port the vendor iAP2 gadget, match
   the MUSB sysfs names; ITU656/RN6752 and `/dev/carback`. Both are unsolved
   upstream of us.
4. **NAND, read-only.** MTD partitions forced read-only (UBI then attaches in
   read-only mode); check page reads and ECC against the 3.4 layout, attach
   UBI, mount the stock UBIFS root read-only.
5. **Install.** Requirements: a cold boot from the stock U-Boot (the device
   tree and drivers must now set the clocks, pin mux and LCD that the 3.4 kernel
   used to set); the watchdog fed or its probe patched, and a restart handler;
   a kernel that fits the 4 MiB kernel partition (appended DTB, no bundled
   userspace) or a U-Boot environment change; the stock UBIFS root. Recovery is
   the vendor USB updater, which U-Boot runs without the kernel but which
   resets userdata (SSH needs fresh per-unit provisioning afterwards).

Open questions carried along: the reset about 25 s after all stock userspace
was killed under 3.4 (not explained by the MCU or stock watchdog code), and
whether the encryption adapter on `ttyS1` matters when its heartbeat stops.
