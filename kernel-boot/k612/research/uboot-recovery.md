# Recoverability before flashing our own kernel: what the boot chain allows

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Date: 2026-11-25. Offline work only: nothing was sent to or written on the unit.
Labels: **[V]** verified in a file (path:offset or line), **[I]** inference,
**[U]** unknown / not shown.

Binaries studied (all from the vendor update package `vendor-update-v20221121.zip`, not in this repository,
extracted to a scratch directory):

| File | Size | SHA-256 (prefix) |
| --- | --- | --- |
| `uboot.bin` | 376552 | `4096889a...6601f8` (equals mtd1 and mtd2 in the NAND dump) |
| `Stepldr.bin` | 24068 | `e5e19fda...f9af8d` (at mtd0 offset 0x4000) |
| `Nboot.bin` | 2848 | differs from the 2844-byte first stage in mtd0 (nand-driver-port.md) |

Disassembly: `arm-linux-gnueabihf-objdump -D -b binary -marm` (image
`p2000-k419:0.3`). U-Boot is linked at 0x30000 (literal pools hold 0x30000 plus
file offset: the string at file 0x4553d is referenced as 0x7553d). Addresses
below are **file offsets**; add 0x30000 for run addresses.

**The source tree in `.local/research/linux-arkmicro/u-boot` is not the source of
our binary.** [V] It is U-Boot 2018.07 (`Makefile:2`; ark1668 boards; its docs
use an `update-magic` file and `run updatefromflash`). Our binary says
`U-Boot 2012.10 (root2025112110 - 10:29:16)` and uses a file called `update`.
Treat the source as hints only; everything below comes from the binary.

## 1. What triggers the vendor USB updater

**CORRECTED 2026-11-25 and 2026-12-02 (see 1a, 1b): the U-Boot code reading below
stands, but "a dead kernel can enter the updater" is NOT confirmed. User tests
show every successful flash was a restart from running Linux, and a cold-start
rehearsal with a different stick failed. Linux sets no flag for the updater.**

Code-level result: no Linux-set flag starts the updater. In U-Boot's board init it
runs before `bootcmd` when two conditions hold (`change-arkdata` unset, GPIO5
high) and the stick enumerates on usb0 with a FAT file `update`. [V]

- `update_from_media_to_flash(iface, dev)` is at 0xfb8 (name string 0x41fd0). Its
  three call sites are all in the board-init function that ends in the command
  loop: 0x1780 `(1,0)` USB, 0x1794 `(0,0)` MMC 0, 0x17a8 `(0,1)` MMC 1, each only
  if the previous returned < 0.
- Gate (0x172c-0x1774): run only if env `change-arkdata` is not set **and**
  `0x3ec54` returns non-zero. `0x3ec54` sets GPIO 5 as an input, reads it, and
  prints `##back car ...` (returns 0, updater skipped) or `###not back car ...`.
  So the updater is skipped while the reverse signal is asserted. Physical
  polarity not checked [U]: just do not flash with reverse engaged.
- Per medium it runs `usb start` (0x1038-0x1040), registers the FAT device, and
  reads a file named `update` (200 bytes, 0x10a8-0x10b8). A read error prints
  `... can't read update flag` and returns -1 (next medium). No file: nothing
  happens and boot continues.
- The vendor package's `update` file is the text
  `uboot\r\nkernel\r\nfilesystem\r\nuserdata\nbootanimation\n` (50 bytes). U-Boot
  does `strstr` for each token; each token independently selects partitions and
  files [V, 0x10dc-0x1560]:

  | Token | Partition(s) | File(s) |
  | --- | --- | --- |
  | `nboot` | S-Loader (`switchecc 1`): `NBoot.bin` at 0, `Stepldr.bin` at 0x4000 | not in our package's `update` |
  | `uboot` | U-boot-Env, U-boot, U-boot_back | `uboot-env.bin`, `uboot.bin` |
  | `kernel` | kernel | `zImage` |
  | `filesystem` | rootfs | `rootfs.img` |
  | `userdata` | userdata | `userdata.img` |
  | `bootanimation`, `bootlogo`, `reversingtrack`, `arkdata`, `uuiddata` | same names | named files |

  `UpConfig` (`NBOOT_UPDATE`, `UBOOT_UPDATE`) is referenced neither by U-Boot nor
  by anything in the stock rootfs (strings search of the binary and of the
  extracted UBIFS) [V]; it belongs to another tool [U].
- Each write is `fatload ... 0x4000000`, `nand scrub <off> <size>` (erases bad
  blocks too), `nand write 0x4000000 <off> <filesize>` (0xbd0-0xd0c). **No check
  that the file fits the partition** (0xcd4-0xce8 use only the file size): an
  oversize `zImage` runs into the next partition. Keep it at or below 0x400000
  bytes. The unit has 0 bad blocks in the dumped partitions, so `scrub` costs
  nothing here.
- Two-phase flow through env `updatereset` (0x11cc, 0x1338-0x13a4): the old value
  is read before the env is rewritten. Anything but `no` (including "not found")
  makes U-Boot set `updatereset=no`, `saveenv` and reset; the next boot (new
  U-Boot) runs the remaining tokens and sets `yes` again. This works with a
  missing or default env.
- The only Linux-to-U-Boot flags: `change-arkdata` (stock `change-arkdata` via
  `fw_setenv`; suppresses the updater once and applies `arkdata.ini`) and
  `factory_reset` (read by rcS, erases userdata). Neither starts the vendor
  updater. Stock `libMsnCommons.so` only has `sync && sleep 1 && reboot` and
  `fw_setenv` calls. The in-OS `UpdateDialog` flasher is not characterised [U].

**Static reading: with a kernel that never boots the unit should still enter the
updater** (it runs before `bootcmd` and does not touch mtd5), but see 1a: the user
observed otherwise, so treat recovery by stick as unproven. Power off, put a stick with the vendor
package files at its root (`update`, `uboot.bin`, `uboot-env.bin`, `zImage`,
`rootfs.img`, `userdata.img`, ...), power on, keep reverse disengaged. This is
how every custom image so far was flashed (FIRMWARE.md). Limits: U-Boot and
S-Loader must be intact; a full update resets userdata (SSH needs fresh
provisioning).

A partial `update` file (for example only `kernel`) follows from the code but
**has not been run on this unit** [I]; FIRMWARE.md claims no rootfs-only procedure.

### 1a. Follow-up: every gate between power-on and the updater

Observation to explain: a unit with a dead userspace (rootfs files without the
execute bit) never entered flash mode with an update stick. All below [V] from
`uboot.bin` unless marked.

**Call path.** Board init (function entered at 0x1680/0x1690, `r8` = global data;
no caller other than start-up) does: NAND and MMC init (0x16bc-0x16d4), env
(0xbb64), `loadaddr`, `mtdparts default` (0x1714-0x1728), then the gates, then
`disconfig ${screen}` and the command loop (0xcf40, `bootcmd` autoboot). Nothing
before 0x172c reads a UART, the MCU link, a key, a timer or a fixed SoC register
as a boot reason. Every `getenv` in that function: `loadaddr` (0x16f8),
`change-arkdata` (0x1730) and, in the updater, `updatereset` (0x11cc),
`filesize`, `*_size`, `nand_oobsize`. **No `factory_reset`, no `update*` gate.**

**The gates (0x172c-0x1780).**
1. `getenv("change-arkdata")` non-NULL (any value, even `0`) sets the "arkdata
   changed" path: prints `Is change-arkdata not update system!!`, deletes the
   variable, `saveenv` (0x174c-0x1758), and **skips the updater for this boot
   only**. Exact-name lookup, so `change-arkdata-name` (present on the unit) does
   not trigger it. The unit's 2026-11-23 env dump has no `change-arkdata`.
2. `0x3ec54`: GPIO 5 is set as input (`0x3921c(5,0)`; GPIO bank at 0xe4600000,
   direction register +0, data register +4) and `0x3ec54` returns 0 when the pin
   reads 0 (prints `##back car ...`), 1 otherwise. With reverse active-low, the
   updater is skipped while reverse is engaged **and on a bench unit whose GPIO5
   is low or pulled low**. Also drives GPIO 81 high (0x3ec64), meaning unknown.
3. Both true: `update_from_media_to_flash(1,0)` (USB), else `(0,0)`, `(0,1)`.
   There is no further condition, no key, no delay, no register compare.

**What it needs on the stick.**
- Only **usb0**: U-Boot's single MUSB controller is at 0xe0100000 (data struct
  at 0x511d0); usb1 (0xe0400000, the Wi-Fi dongle) is not initialised. Linux
  and the 6.12 DTS agree usb0 is the external port (`ark1668-p2000-spike.dts:196`).
- `usb start` (0x999c) = `0xd2a4` stop, `0xe000` init, `0x10064` scan. `0xe000`
  drives GPIO 99 high (output, 0xe004-0xe020: matches the vendor doc's "usb power
  gpio") and GPIO 76 low (0xe024-0xe040: "usb id gpio", host mode), waits 20 ms,
  then enumerates the root port (reset and 5 retries with 200 ms waits, 0xe2b0).
  So U-Boot enables port power and host mode itself [I: GPIO meanings from the
  vendor doc and names, not from a schematic]. Whether VBUS also passes through
  a switch that only the MCU sets up is **[U]** (but see 1b: U-Boot drives GPIO 126, Linux's VBUS pin, itself). `usb start`
  always returns 0, so a failed enumeration is silent.
- Device `usb` + empty device string (`":"`, 0x764c9) + empty partition: device 0,
  first FAT partition or whole-device FAT (`0x1068c`, `0x10608`, FAT boot-sector
  reader 0x30c08; error `FAT sector size mismatch` if sector size is not the
  device block size). **FAT12/16/32 only; no ext4, exFAT or NTFS.**
- File `update` (any case, root directory, first 200 bytes, offset 0) read by
  `file_fat_read_at` (0x31848 -> 0x30c08). Size 0 or read error: skipped. It
  needs at least one token (`strstr` for `nboot`, `uboot`, `arkdata`, `bootlogo`,
  `bootanimation`, `reversingtrack`, `kernel`, `filesystem`, `userdata`,
  `uuiddata`). **No version, date, hash or marker comparison anywhere**
  (0x10dc-0x1560, 0xbd0-0xd0c). Each token then needs its named file; if the
  `fatload` of that file fails the partition is skipped silently.
- A slow stick is a candidate: enumeration happens once, immediately after
  power-on, with at most about 1 s of reset retries; `usb_stor_scan` follows with
  no long wait [I]. A stick that needs several seconds after VBUS rises would be
  missed in U-Boot yet work in Linux.

**Stock Linux's update flow (stock rootfs, extracted and deleted).**
- The in-OS `UpdateDialog` (`libMsnCommons.so`) handles only **MCU** updates
  (`/tmp/mcuupdate/`, "Find MCU upgrade file, will update MCU?") and factory
  configuration (`MsnCoreApp`: "Find the factory configuration file, do you
  upgrade it?"). There is no SoC firmware flasher and no SoC-update flag in
  userspace. `UpConfig` appears nowhere in the rootfs.
- Linux writes U-Boot env in three places: `rcS` (`fw_setenv factory_reset 0`
  after a user-data reset), `libSetting.so` (`fw_setenv factory_reset 1`;
  `carback_camera_mode`), and `usr/bin/change-arkdata` / `changelogo`.
  `change-arkdata` (`write_mtd`, 0x14fdc-0x15174 of the ARM binary) writes the
  arkdata partition, then runs `fw_setenv arkdata_size 0x..`, then
  `fw_setenv change-arkdata 1` (immediate `#1`), then `fw_setenv change-arkdata-name`.
  **So Linux does set the one flag that skips the updater**, but U-Boot deletes it
  at the next boot (gate 1), so it can suppress the updater for **one** boot only.
  A unit could stay stuck only if `saveenv` fails at that boot (env erased or
  write error) or if something sets it again each boot; a bricked userspace
  cannot set it.
- Nothing in stock userspace touches `update`, `updatereset` or the bootloader
  partitions (`updatereset` is only in U-Boot).

### 1b. What stock Linux does between the stick and the restart (2026-12-02)

New user evidence: (1) a rehearsal stick (`update` = `bootlogo`, 16 KiB `bootlogo`
file, FAT32, 30 GB with a 135 MB file and folders) present through power-on, with
reverse on and off, did not run the updater (`bootlogo_size` stayed 0x3b33);
(2) every successful flash started with the stick inserted while stock Linux ran,
a popup, Yes, a restart, then U-Boot flashed.

Stock rootfs (UBIFS of `mtd6.a.bin` extracted to scratch, deleted afterwards),
`usr/bin/MsnCoreApp-original` disassembled with `arm-linux-gnueabihf-objdump`.
[V] unless marked.

- **The popup is the factory-configuration dialog, not a firmware flasher.**
  `MsnCoreApp::checkFactoryConfig(DiskDeviceType)` (0x3e694) is called from
  `onDiskDeviceStatusChange` / `onMediaFileChange` when a disk appears. It looks
  for the directory `msn_factory_configs/` on the stick (partition paths from
  `FileSystemService::getDiskPartitionPaths`, `/media/udisk*`, `/media/sdisk*`) and
  the files `IRKey.config`, `VirKey.config`, `FactoryConfig.ini`,
  `MsnProductInfo.ini`, `carplay_120x120.png`, `FangKong.config`. The vendor package
  contains `msn_factory_configs/{FactoryConfig.ini, MsnProductInfo.ini,
  carplay_120x120.png}`.
  Text: "Find the factory configuration file, do you upgrade it?"
  (`CopyFactoryConfigDialog`). It does **not** look for `update`, `zImage`,
  `rootfs.img` or a version.
- **On Yes** (0x3ec60-0x3f5xx): `mount -o remount,rw /`, `cp -f` the files to
  `/msnprofile/` (icon to `/etc/icon_120x120.png`), `rm -f` matching overrides in
  `/data/msncfg/`, optional `source <msnexport script>` branch, `sync && mount -o
  remount,ro /`; then the dialog "Factory configuration upgrade is successful, is
  it restarted?" and, if accepted, `RequestRebootSystem()` (0x3f0e8).
  `RequestRebootSystem` (libMsnCommons 0x6dd88) is only
  `system("sync && sleep 1 && reboot")` (unless reboot is locked). **No
  `fw_setenv`, no `/dev/mem` or `devmem`, no MCU message, no RTC/watchdog write, no
  RESTART2 argument, no `update` file handling** appears in that path. The only
  other `fw_setenv` users in the image are `rcS` (`factory_reset`),
  `libSetting.so` (`factory_reset`, `carback_camera_mode`, `dvr_mirror_type`,
  `backlight`, `track_setting`) and `change-arkdata` / `changelogo`. So stock Linux
  leaves U-Boot **no state beyond the files it copied and the restart itself**.
- The in-OS `UpdateDialog` is the MCU updater only (`/tmp/mcuupdate/`,
  `MCUUpdateName="NSX2000App.bin"` from `FactoryConfig.ini`).
- Restart mechanism: busybox `reboot` -> kernel restart. The 3.4 restart code was
  not recovered (the vendor zImage is LZO-compressed and did not unpack with
  `lzop`) [U]. In Limcet's 4.19 tree the restart is the watchdog
  (`drivers/watchdog/ark_wdt.c:182`, with soft-reset registers); the 6.12 port has
  no restart handler yet (KERNEL_612.md:1007). A watchdog reset resets the SoC but
  not the MCU or the stick's own power state [I].

**U-Boot side re-checked for anything a restart could set.**
- No read of a reset-cause, RTC, PMU scratch or fixed register before the updater:
  the start code (0x60-0x1e0) only sets up caches, stack and relocation; the
  `init_sequence` list (0x4f804-0x4f830) contains `0x37be0`, which drives GPIOs
  34, 91, 93 as outputs low and **126, 99 as outputs high**, 122-125 low; board init
  then does the two gates of 1a. No `readl`-and-compare against a constant exists
  on that path.
- **U-Boot enables VBUS itself at every start**: GPIO 126 is the USB0 VBUS pin in
  the 4.19/6.12 device tree (`ark1668-p2000-spike.dts:196-212`, `pwr-gpios` =
  global GPIO 126, `id-gpios` 76). `0x37be0` sets it high from `init_sequence`,
  long before `usb start`, and `usb_init` (0xe000) sets 99 high and 76 low again.
  This removes my earlier suspicion that VBUS comes only from Linux. It remains
  possible that the power switch is slow or shared [U].
- GPIO5 is read once, directly from the GPIO bank (0xe4600004 bit 5). Nothing in
  U-Boot waits for the MCU. Whether the MCU or the reverse circuit drives GPIO5
  differently after a SoC restart than after a cold start: [U], not decidable from
  the binaries.
- U-Boot has MCU UART routines (`uart%d notify mcu backcar onoff=%d`, `notify mcu
  update`, file offsets 0x3ef5c and 0x3f004, message bytes `0d 24 02 02 04 fb ...`
  and `arkupdate`) but **nothing calls them** (no `bl`, no pointer to either): dead
  code in this build. [V]
- Startup code in `usb_init`: the port is reset and the device descriptor read
  within at most 5 tries of 200 ms (0xe2b0); there is no wait for a slow stick
  after VBUS rises.

**What is therefore different between the working flows and the rehearsal**
(all [I]; none can be tested offline):
1. *Warm restart versus cold power-on.* After a Linux restart the stick has been
   powered and enumerated for a long time and may stay powered across the SoC
   reset; after a cold power-on it starts from nothing while U-Boot already
   enumerates within about a second. A large 30 GB (possibly USB 3) stick can need
   longer than the 1 s window; the old sticks were probably small.
2. *The stick itself.* Partition 1 must be the FAT file system holding `update`
   (U-Boot uses partition 1 of an MBR stick, or the whole device if there is no
   partition table); `fatload` is FAT only. The vendor update sticks were probably
   a single small FAT partition.
3. Not a difference in Linux state: Yes writes nothing U-Boot reads.
4. Unknown: whether the user's "after restarts" in the rehearsal included a Linux
   `reboot` with the stick already mounted. If it did and still failed, factor 1 is
   weakened and factor 2 (stick) or GPIO5 gains weight.

**Can the updater start without a working stock Linux?** The U-Boot code needs
nothing from Linux: both gates are an env variable and a GPIO, and the stick must
enumerate and read as FAT in U-Boot. So Linux is not required by the code. It is
**unproven** that a cold power-on works at all, because every observed success was
a restart from Linux and the one cold test failed. Do not rely on stick recovery
for a dead kernel until a cold-start test with the exact recovery stick succeeds.

**"Flash from Linux, then restart" for our own kernel.** Linux has no way to start
the updater except to restart with a suitable stick in place, which is the
observed working flow; there is no flag to set. A running 6.12 could do the same
(`reboot`, with a watchdog or other restart handler added) with the vendor update
stick inserted, and the popup is only a convenience of stock. A 6.12 that can write
mtd5 itself would not need the updater at all.

**Tests that settle it (each needs the user's go-ahead):**
- Recovery-stick rehearsal in the working direction: stock Linux running, stick
  with `update` = `bootlogo` + `bootlogo` inserted, restart with `reboot`. If
  `fw_printenv bootlogo_size` changes, a Linux restart with a ready stick works and
  the earlier cold failure is a power-on or stick-readiness effect.
- Same stick, cold power-on after 30 s off, with the stick known to have worked
  warm. If it fails, the cold-start window is the likely cause; then repeat with an
  older small single-partition FAT32 stick to separate stick size from timing.
- Read-only: `fw_printenv` (no `change-arkdata`), `devmem 0xe4600004` bit 5 (GPIO5)
  and `mount | grep udisk`/`fdisk -l` on the failing stick to see partition 1 and
  its type.

## 2. Stepldr: how it picks and loads U-Boot

[V] from `Stepldr.bin` main at 0x2290.

1. The boot ROM runs `Nboot` (DDR init, "NandOS_Loader", "Launch Stepldr...") from
   mtd0, which starts `Stepldr` at mtd0 offset 0x4000. [V strings; Nboot flow not
   disassembled]
2. `Stepldr` main first calls `0x3500`: SD attempt (host 0, then 1; FAT32; file
   `UBOOT.BIN`, up to 0x80000 bytes to 0x30000, then jump). No card or file: it
   returns. [V 0x3500-0x3640]
3. A second routine at 0x50cc ("USB HOST Booter", same load and jump, `Usb not
   Found`) has **no caller** (no `bl`/`blx` to it, no pointer to it in the image):
   dead code. [V]
4. NAND init (0x1da0) fills a geometry struct (0xe028). `Stepldr` then reads the
   spare area of **page 0 of block 1 (U-boot, 0x20000) and of block 5 (U-boot_back,
   0xa0000)** and takes the last 4 bytes of the OOB (offset `oobsize-4` = 60..63).
   Selection (0x2370-0x23bc):

   | primary flag | backup flag | loaded from |
   | --- | --- | --- |
   | 0x55aa55aa | any | U-boot (block 1) |
   | not 55aa | 0x55aa55aa | U-boot_back (block 5) |
   | 0x55bb55bb | not 55aa | U-boot |
   | not 55aa/55bb | 0x55bb55bb | U-boot_back |
   | otherwise | | U-boot |

   The unit's U-boot flag is 0x55aa55aa [V: `.local/nand-raw-20261124/mtd1.rawdump`,
   page 0 OOB bytes 56..63 = `ffffffffaa55aa55`]. The U-boot_back flag was not
   dumped (no raw dump of mtd2) [U].
5. Load: from the selected block it reads `(0x20000+0x7ffff)/0x20000 = 4` good
   blocks, 256 pages, to **0x30000, a fixed 512 KiB** (the whole partition),
   skipping blocks whose spare byte 1 is not 0xff. A page with an ECC error
   prints `ECC Error.` and **loading continues**. Then `Launch uboot...` and
   `blx 0x30000`. [V 0x22e8-0x2540] **No size from env, no CRC, no magic check.**
6. Therefore `Stepldr` does **not** fall back to `U-boot_back` when `U-boot` is
   merely bad: a bad image with a 55aa flag is loaded and jumped to. The fallback
   is by flag only, and only the updater sets flags. [V]
7. The updater's U-Boot write is a ping-pong (0x11cc-0x1338, helpers 0xd30,
   0xe68, 0xf10): `0xd30` reads the two OOB flags (`nand read.oob 0x2000000
   0x20000` and `0x3000000 0xA0000`) to find the active copy; the **inactive copy
   is written first**, then `nand write.oob` stamps the flag (0x55bb55bb via
   0xf10, 0x55aa55aa via 0xe68), then the other copy is written. **Both copies end
   up with the new `uboot.bin`.** Meaning of 55aa/55bb ("complete"/"intermediate")
   is [I]. `U-boot_size`/`U-boot_back_size` env vars (0x5bee8 on the unit) are
   not used by Stepldr.

## 3. U-Boot environment

[V] unless noted.

- **One copy**, no redundancy, no flag byte. `saveenv` (0xbc68-0xbd6c, `env_nand.c`
  line 245) exports the env, puts CRC32 of 0xffc bytes in the first 4 bytes,
  erases from 0x120000 (U-boot-Env, mtd3 offset 0) and writes 0x1000 bytes. The
  rest of mtd3 is 0xff in the dump.
- Format: `u32 crc` (little-endian) = `zlib.crc32(data)` of the following 0xffc
  bytes; data = `name=value\0 ...`, final `\0`, 0xff padding. Checked: package
  `uboot-env.bin` stores `0xe01ffccf` and the unit's `mtd3.a.bin` stores
  `0xfb4ccadd`; both equal `zlib.crc32(env[4:0x1000])`. The unit's env differs
  from the package: `*_size` variables from the updater, `change-arkdata-name=
  arkdata_5.ini`, `setbootargs` with `loglevel=3 lpj=2285568` (set by
  `fw_setenv`), `stdin/stdout/stderr=serial`.
- Bad CRC: `env_relocate` (0xbb64) calls the default-env loader with `!bad CRC`.
  The compiled-in default (file 0x4210c) is only `backlight=30`, `screen=0`,
  `bootcmd=run nandboot`, `bootdelay=0`, `baudrate=115200`. `nandboot`,
  `setbootargs`, `mtdparts`, `mtdids` are missing, so `run nandboot` fails: **no
  Linux boot** (a serial prompt, which we cannot see). The updater still runs
  first, and a package with the `uboot` token rewrites the env from
  `uboot-env.bin`, so a vendor USB update repairs it.
- Writers: (i) stock `fw_setenv` (`usr/bin/fw_printenv` symlinked; `etc/fw_env.config`
  says `/dev/mtd3 0x120000 0x1000 0x20000 2`, an offset outside the 0x40000
  partition, yet **it works on the unit**: the 2026-11-14 install set `setbootargs`
  with `fw_setenv` and read it back (`docs/evidence/ssh-supervisor-live-update.json`
  lines 61 and fast-start-release.json:133), and the 2026-11-23 dump holds a valid
  CRC at mtd3 offset 0 with that value; why the offset works: [U]); (ii) U-Boot
  `saveenv`; (iii) the updater.
- A tool writing a valid env: payload of at most 0xffc bytes (`name=value\0`
  joined, final `\0`, pad 0xff), prepend `struct.pack("<I", zlib.crc32(payload))`,
  erase mtd3's first block, write the 0x1000 bytes at offset 0. Stock `fw_setenv`
  already does this: use it.

## 4. USB boot from U-Boot (our `uboot.bin`)

[V] command table at 0x54ce8-0x5510c (struct: name, maxargs, repeatable, fn,
usage). Present: `go`, `bootz`, `bootnand`, `bootmmc`, `bootspi`, `fatload`,
`fatls`, `fatinfo`, `fatwrite`, `ext4load`, `usb`, `usbboot`, `mmc`, `nand`
(strings for `read`, `write`, `scrub`, `info`, `read.oob`, `write.oob`), `ubi`,
`run`, `setenv`, `printenv`, `saveenv`, `mw`, `md`, `cp`, `cmp`, `crc32`,
`mtdparts`, `switchecc`, `update`. **Absent: `bootm`, `source`/`autoscr`, `echo`,
`sleep`, `reset`, `itest`, `test`, `if`/`then`, `tftp`, `loadb`, `ubifsload`.**
Simple parser: `;` separates commands and a failing command does not stop later
ones.

- **MUSB host is enabled and works**: the updater runs `usb start` and
  `fatload usb` at every boot, and the user has flashed from sticks many times.
- `usb start` (0x999c-0x99f0) always does stop, init and storage scan, with no
  "already started" guard. The updater leaves USB running when it finds no
  `update` file (no stop on that path, 0x10d0-0x156c), so when `bootcmd` runs a
  stick that was present at power-on is already enumerated [V code, I effect].
- `bootz` (0x23b0): `bootz <addr>`, no FDT argument. A bad magic returns 1
  silently, so the next `;` command still runs. It calls the `0xd2a4` cleanup
  (stops USB) before jumping.
- `bootnand` (0x21c4) = `nand read 0x1000000 <kernel offset> <kernel_size env, else
  partition size>; bootz 0x1000000`.
- Our 6.12 config has `ARM_APPENDED_DTB`, `ARM_ATAG_DTB_COMPAT` and
  `..._CMDLINE_FROM_BOOTLOADER` (`kernel-boot/k612/verify.sh:18-19`), so the ATAG
  command line from U-Boot's `bootargs` is merged [config V; not run via U-Boot].

Draft (not run). Variant A adds no `usb start`, so no extra time with no stick:

```
usbargs=setenv bootargs <6.12 command line, in the style of setbootargs>
usbk=mw.l 0x1000024 0 ; fatload usb 0 0x1000000 k612.img ; run usbargs ; bootz 0x1000000
bootcmd=run usbk ; run nandboot
```

Variant B starts `bootcmd` with `usb start ;` (a second full enumeration; cost
unmeasured [U]; the vendor flow already pays one per boot).

- `mw.l 0x1000024 0` clears the zImage magic first. After a warm reboot RAM at
  0x1000000 still holds the last kernel, and a failed `fatload` would let `bootz`
  boot that. With the magic cleared `bootz` returns and `run nandboot` follows.
- Name the stick kernel differently from `zImage`; a stick that also holds the
  vendor `update` file triggers the updater before `bootcmd`.
- Keep each variable below about 200 characters (CBSIZE unknown [U]; the
  expanded `setbootargs` is about 430 characters and works).
- Time with no stick: a failed `fatload` only (milliseconds) in A [I]. With a
  stick: reading about 4.4 MB over USB 2.0, roughly 1-3 s [I].
- The stick must be inserted before power-on (no hot-plug wait, no `sleep`).
- The Linux-side `musb-storage-hang` issue does not affect U-Boot's load.

## 5. Boot ROM recovery on ARK16xx

- [V] `.local/research/linux-arkmicro/doc/ARK1668E启动模式说明.docx`: the ARK1668E boot
  ROM samples four **hardware strap pins B0-B3**. `B3:B2` = 00 no update and boot
  from the medium chosen by `B1:B0` (00 SD1, 01 USB0 host, 10 USB0 device full
  speed, 11 USB0 device high speed); 01 USB0 update; 10 SD1 update; 11 no update,
  direct boot. With `B3:B2` = 11 or an update mode, `B1:B0` selects the flash
  (00 NAND, 01 eMMC, 10 SPI NOR, 11 SPI NAND). Typical: `1100` straight from NAND,
  `0100` USB0 update else NAND, `1000` SD1 update else NAND.
- [V] `doc/升级说明.txt`: an **empty** chip is upgraded from an SD card with
  `ARKSDLDR.bin` as the first file; a non-empty chip takes SD (checked first) or
  USB updates. It also describes a console route (`env default -f -a && saveenv
  && reset`) for the 2018 U-Boot: no console or `reset` command here.
- [I] our SoC is ARK1680 (`Ark1680 SoC` string in Nboot); the 1668E document may
  apply. Where the straps sit on the P2000 board, and whether any USB0 boot
  option can be selected without soldering, is [U]. `ARKSDLDR.bin` (in the package)
  burns `Nboot`, `Stepldr` and `Uboot.bin` from SD [V strings], useful only if an
  SD slot wired to the SoC is reachable (memory note: the only slot belongs to the
  MCU).
- No UART or USB download mode of the boot ROM is described in the sources.

## 6. Options, ranked by risk

What cannot be recovered in software: `Nboot`/`Stepldr` (mtd0) and both U-Boot
copies (no console, no reachable SD slot; open the unit, straps or JTAG [U]).
Everything else (env, kernel, rootfs, userdata) is recoverable by the vendor USB
updater at power-on.

| Rank | Option | What is written | If wrong or power fails | Recovery |
| --- | --- | --- | --- | --- |
| 1 | **(a) Env only: USB-first `bootcmd`, `run nandboot` fallback**, written by stock `fw_setenv` (proven on this unit, with read-back) | 2-3 variables; mtd3 only (erase one block, write 0x1000 bytes) | Power loss between erase and write: env erased or partial, bad CRC, default env, no Linux boot (updater still runs). Bad command text: later `;` commands still run, so `run nandboot` still boots | Full vendor package on a stick (`uboot` token rewrites env and restores `*_size`). The vendor env is stock, so this is also the cleanest rollback of the env change |
| 2 | **Kernel only via the vendor updater** (stick with `update` listing `kernel`, plus `zImage`; or the full package with our `zImage`) | mtd5 only, by U-Boot's own NAND writer (the full updates have always used it) | Bad kernel: no boot, updater runs next power-on. Power loss mid-write: partial kernel, same. Oversize image overwrites rootfs: hard limit 0x400000 | Stick with the stock `zImage`/`update`. A partial `update` is unrun on the unit [I]; the full package is proven but resets userdata |
| 3 | Kernel written from stock Linux (`flashcp`, `flash_eraseall` exist; no `nandwrite`) | mtd5 | As rank 2, with a less proven 4 MB write path | Updater |
| 4 | **(b) Custom U-Boot in mtd1**, stock in mtd2 | mtd1 and OOB flag | Stepldr does not verify content: a bad primary with a 55aa flag is loaded and the unit is dead. The only fallback is the flag, which stock Linux cannot write (no OOB-write tool) | None without opening the unit. Not needed: stock U-Boot has `usb`, `fatload`, `bootz`, `mw`, `run` |
| 5 | Rewrite `Nboot`/`Stepldr` | mtd0 | Brick | Straps or SD route only |

**Recommended.** Keep the updater as a safety net, but after the follow-up in
1a do not treat it as proven for a dead kernel; never write mtd0-mtd2.

1. Do (a) first, so 6.12 test kernels boot from a stick with **no NAND write at
   all**, and the stock unit boots when the stick is absent. Before writing: save
   `fw_printenv` output; write with stock `fw_setenv`; read back; confirm the CRC
   from a read-only mtd3 dump. Do it on stable power (not while cranking).
2. When 6.12 should live in NAND: write mtd5 with the vendor updater (rank 2),
   image at or below 4 MiB, with the stock `zImage` on a second stick for rollback.
3. Skip (b) and rank 5.

Before relying on the updater as the net (each needs the user's go-ahead, none
needs a console): confirm that a stick without `update` is ignored and that a full
vendor stick still flashes after the env edit.

Open items [U]: U-boot_back OOB flag value; physical polarity of GPIO 5;
`usb start` cost with no stick; how `fw_setenv` reaches mtd3 despite the 0x120000
offset; whether a kernel-only `update` file behaves as the code reads; strap pins
on the board.

## Rehearsal: a no-op boot-logo update from a stick (prepared 2026-11-25, not run)

Purpose: show on this unit, from a cold start, that U-Boot's power-on updater reads a
stick and writes NAND, without changing anything that matters.

- The `update` token loop: `uboot` absent (0x311ac `strstr(buf, "uboot")` fails) jumps to
  0x313a0, which only does `setenv updatereset yes`; the two-boot `updatereset=no` flow
  belongs to the `uboot` token alone [V]. So a `bootlogo`-only file writes mtd8 and the env
  (`bootlogo_size`, saved by U-Boot's own `saveenv`), and nothing else; userdata untouched.
- The bootanimation partition is entirely erased on this unit (all 3 MiB 0xff), so it
  cannot be rewritten with identical content; the logo partition can.
- Stick files (`.local/rehearsal-bootlogo/`, ignored): `update` = `bootlogo\r\n`
  (sha256 736e934e…); `bootlogo` = the first 16 KiB of the stock mtd8 dump
  (sha256 7f38ea6d…): the stock JPEG (0x3b33 bytes, end marker at 0x3b31) plus erased
  padding, so the flash content is unchanged. The only trace is `bootlogo_size` going
  from 0x3b33 to 0x4000: the proof that the updater ran.
- Procedure: both files at the stick's root (FAT32), reverse not engaged, the unit fully
  powered off, then on with the stick in the usual port. Afterwards, under stock
  (read-only): `fw_printenv bootlogo_size updatereset change-arkdata`. Then delete
  `update` from the stick on the Mac (otherwise every power-on repeats the write).
- If `bootlogo_size` is still 0x3b33: the updater did not run or did not see the stick;
  next checks are GPIO5 (`devmem 0xe4600004` bit 5) and the stick's FAT type.

### Rehearsal results (on the unit, 2026-12-02)

- **Cold starts** (stick in, reverse engaged and not, unit restarted by power): no update;
  `bootlogo_size` stayed 0x3b33.
- **Warm restart** from running stock Linux (`sync && sleep 1 && reboot` over SSH, the
  same call stock's popup makes), same 30 GB FAT32 stick already enumerated as
  `/dev/sda1`: **the updater ran**: `bootlogo_size=0x4000`, `updatereset=yes`,
  `change-arkdata` unset, mtd8 byte-identical to the stock dump.
- So U-Boot's updater, NAND writer and `saveenv` work on this unit, and the gate between
  the two cases is the stick being seen at power-on, not a Linux flag. Recovery of a unit
  whose Linux cannot reboot it still depends on a cold start finding the stick: untested
  with a small/fast stick. Delete `update` from the stick before the next power-on.
- **MCU restart** (car button held; `bootlogo_size` first set back to 0x3b33 with stock
  `fw_setenv`, env CRC checked: only `filesize` differs from the stock dump): **no update**,
  `bootlogo_size` stayed 0x3b33. The MCU restart behaves like a cold start for U-Boot's
  stick detection. With this 30 GB stick only a Linux `reboot` flashes.
- **Cold start with a new fast stick** (2026-12-05: SanDisk Ultra 3.2Gen1 32 GB, factory
  FAT32 on MBR partition 1, files `update` + `bootlogo` only beside SanDisk's factory files):
  **no update screen** (user observation; `bootlogo_size` not yet re-read). Stick speed or
  size is therefore unlikely to be the gate. (A first guess, "VBUS is off at power-on", is
  ruled out by 1b: U-Boot drives GPIO 126 high itself.)

- **Correction (2026-12-06): cold starts DO flash.** Reading the env on 2026-12-06 found
  `bootlogo_size=0x4000` with the env back in U-Boot's sorted order, although it had been
  reset to 0x3b33 with `fw_setenv` (which appends the variable last) after the MCU-restart
  test. The user is not sure whether a Linux reboot happened in between, so it was reset
  again (`fw_setenv bootlogo_size 0x3b33`, variable last, no CRC error) and the user did one
  **cold start with the old 30 GB stick** (`update` + `bootlogo`): afterwards
  `bootlogo_size=0x4000`, `filesize=4000`, env sorted again. **U-Boot's updater ran on a cold
  start.** A boot-logo-only update shows no visible "upgrading" screen (16 KiB write), so
  "no screen" is not evidence of no flash: always read `bootlogo_size`. The 2026-12-02
  cold-start and MCU-restart "no update" readings came from the same stick, so what differed
  then is open [U]: how the unit was powered off/on (ACC-off with the MCU in STOP mode vs a
  full power removal), or the GPIO 5 level at that moment.
- **Repeat (2026-12-06):** reset again to 0x3b33 (variable last, 34 variables, no CRC
  error), second cold start with the same old stick: `bootlogo_size=0x4000`, env sorted.
  **Two of two cold starts flashed.** Next: a real recovery stick (stock `zImage` with the
  `kernel` token) before any 6.12 kernel goes into NAND.

### Why only a Linux restart flashes: offline re-check (2026-12-05)

Run addresses (file offset + 0x30000), `uboot.bin` 4096889a…, objdump in `p2000-k419:0.3`.

- **GPIO5 gate** `0x6ec54` [V]: sets GPIO 5 to input (`0x6921c(5,0)`), GPIO 81 to output
  high, then reads bank-0 RDATA `0xe4600004` bit 5 once (`0x690f8`). 0 prints `##back car
  ...` and the updater is skipped; 1 prints `###not back car ...`. No pull-up, debounce,
  delay or retry. GPIO 5 is the reverse input; on the unit it follows the MCU's 13/13 reverse
  bit by a fixed ~450 ms (kernel-boot/README.md, docs/vendor-system/MCU.md), so it is very likely an MCU
  output, and the MCU powers the SoC (PC0/PC11) ~200 ms after its own init.
- **USB connect wait** `usb_lowlevel_init` `0x53eb8` (only caller: `usb_init` `0x3e000`, only
  reached from the updater's `usb start`) [V]: polls MUSB DEVCTL (`+0x60`) bit 2 with
  `udelay(1)` for a default 1,000,000 iterations (`0x811d4`), so **about 1 s** for a device to
  connect, then prints `usb_lowlevel_init … us timeout` and fails.
- **`usb_update_delay`** env variable (`0x53ee8`-`0x53f3c`) [V]: if set and non-zero (decimal,
  clamped to 10) it adds N × 1,000,000 iterations (~N s) to that wait, then **deletes itself
  and runs `saveenv`**. A vendor knob for slow sticks, and one-shot.
- `usb start` appears nowhere else (default env: `bootcmd=run nandboot`), so the variable is
  consumed only when the updater's gates passed and USB was started.

So the remaining explanations are (a) GPIO 5 reads low at power-on (MCU not yet driving the
reverse output; after a Linux restart the MCU is running and drives it high) or (b) the stick
needs more than ~1 s to connect after a cold power-on. [I]

**Test that separates them (needs the user's go-ahead; one stock `fw_setenv`):** on stock
Linux, `fw_setenv usb_update_delay 10`, check with `fw_printenv`; power off fully, rehearsal
stick in, cold start; then read `usb_update_delay` and `bootlogo_size`:

| After the cold start | Meaning |
| --- | --- |
| `usb_update_delay=10` still set, `bootlogo_size=0x3b33` | USB never started: the gate skipped the updater, i.e. GPIO 5 read "back car" at power-on (`change-arkdata` is unset). Stick recovery from a cold start is impossible with this U-Boot. |
| variable gone, `0x3b33` | USB started with a 10 s wait but the stick still was not read: neither (a) nor simple timing. |
| variable gone, `0x4000` | Timing: the 1 s connect window was too short; `usb_update_delay` fixes it, but only once per setting. |

## Recovery stick: stock kernel only (prepared and run 2026-12-06: works)

Purpose: prove the `kernel` token on this unit from a cold start before any 6.12 kernel
goes into mtd5. The write puts back the bytes already there, so a good run changes nothing.

- Stick files (`.local/recovery-kernel/`, ignored): `update` = `kernel\r\n` (8 bytes, sha256
  `1c2d7e92…`), `zImage` = the vendor package's (3,255,848 bytes, `04dc369f…`). Nothing
  else matching another token (delete the rehearsal `bootlogo`/`update` from the stick).
- Unit state, read-only over SSH 2026-12-06: `kernel_size=0x31ae28` (= the zImage size);
  `/dev/mtd5` = this zImage byte for byte followed by 0xFF to 4 MiB; whole partition sha256
  `4a4ea038…`, equal to the 2026-11-23 and 2026-11-25 dumps.
- U-Boot's per-partition writer (`0x30bd0`) [V]: find the partition, `fatload` the file
  (a failure returns before any erase), `setenv kernel_size <filesize>`, `nand scrub` the
  whole 4 MiB, `nand write 0x4000000 <off> <filesize>`. A power loss mid-write leaves a
  partial kernel that the same stick repairs on the next cold start.
- Marker so a flash is visible: before the cold start set `kernel_size` to `0x320000`
  (stock `fw_setenv`; larger than the file and inside the partition, so a boot without a
  flash just reads extra 0xFF padding). After a flash it reads `0x31ae28` again.
- Checks afterwards: `kernel_size`, env order, and a streamed read of `/dev/mtd5` with the
  same sha256 `4a4ea038…`. Then remove the stick (or its `update`).

### Result (on the unit, 2026-12-06)

- Before: `kernel_size=0x31ae28`, mtd5 sha256 `4a4ea038…`; marker set with stock
  `fw_setenv kernel_size 0x320000` (variable last, 34 variables, no CRC error).
- Stick: the new SanDisk 3.2Gen1 32 GB (factory FAT32), `update` = `kernel\r\n` + stock
  `zImage` only. Cold start, not reversing. **The user saw the vendor upgrade screen**
  (unlike the 16 KiB boot-logo rehearsals).
- After: stock 3.4 booted normally; `kernel_size=0x31ae28`, `filesize=31AE28`, env re-sorted
  by U-Boot (34 variables, no CRC error), `updatereset=yes`, `change-arkdata` unset;
  **mtd5 sha256 `4a4ea038…`, unchanged**.
- So a kernel-only `update` works from a cold start with no help from Linux: U-Boot erased
  and rewrote the kernel partition from the stick and the unit booted it. This is the
  recovery path for a 6.12 kernel in mtd5 that does not boot (U-Boot and S-Loader stay
  untouched). Keep this stick (or its two files) as the recovery stick; remove it from the
  unit for normal use, since every cold start with it inserted rewrites the kernel.

## 7. The `filesystem` token: how U-Boot writes the root partition (2026-12-06, offline)

Read from `uboot.bin` (vendor zip, SHA-256 `4096889a…6601f8`, the bytes in mtd1/mtd2) with
`arm-linux-gnueabihf-objdump -D -b binary -marm --adjust-vma=0x30000` in `p2000-k419:0.3`, in a
scratch directory. **Run addresses** below (file offset = address − 0x30000); string literals
resolved from the pools. Nothing was run on the unit. Labels as at the top of this file.

**Dispatch** (`update_from_media_to_flash`, 0x30fb8). After the 200-byte read of `update`, each
token is a `strstr` (0x641b0) on that buffer, in this fixed order [V]:
`nboot` 0x310e0 → `uboot` 0x311ac (two-phase `updatereset`, reset at 0x31384) → `arkdata`
0x313b0 → `disconfig ${screen}` 0x313ec → `bootlogo` 0x31408 → `bootanimation` 0x31438 →
`reversingtrack` 0x31470 → **`kernel` 0x314a8** → **`filesystem` 0x314d8** → `userdata` 0x31508 →
`uuiddata` 0x31538 (partition `Unicode`, file `Uuidcode.ini`) → `saveenv` 0x31564 (0x3bc68,
strings `saveenv`/`env_nand.c`) → 0x68c64 (not identified, no strings) → return to board init.
Without `uboot` the branch at 0x311b8 skips the two-phase part: `updatereset=yes` is set
(0x313a0) and there is no reset in the updater, so the boot goes on to `bootcmd` with what was
just written [V code; the 2026-12-06 kernel run booted the new kernel this way].

So with `update` = `kernel\r\nfilesystem\r\n` both are written in **one power-on, kernel first,
then the root**, then the environment is saved once. The writer's return value is ignored by the
dispatcher (0x314d4 follows the call at 0x314d0 directly): a failed `zImage` load does not stop
the `filesystem` step, and vice versa [V].

**`filesystem` uses the same per-partition writer as `kernel`** [V]: 0x314f0–0x31500 call
**0x30bd0** with r0/r1 = interface/device, r2 = `"rootfs"` (pool 0x31654), r3 = `"rootfs.img"`
(0x31658); `kernel` passes `"kernel"`/`"zImage"` at 0x314c0–0x314d0. The writer:

| Address | What it does |
| --- | --- |
| 0x30be8–0x30bf0 | 0x30a28: walk the `mtdparts` list, `strcmp` (0x63cc0) each name with r2; no partition → return, nothing done. Fields used: name +8, **size +16, offset +20** |
| 0x30c00–0x30c08 | 0x30964: `fatload usb|mmc <dev> 0x4000000 rootfs.img` (`fatload usb %d %x %s`, 0x309b4 loads 0x4000000) through `run_command` (0x3ce3c); non-zero → **return before any erase** |
| 0x30c3c–0x30c58 | `getenv("filesize")`, parsed base 16 (0x64c5c) |
| 0x30c5c–0x30c84 | `sprintf("%s_size", name)`, `sprintf("0x%x", filesize)`, `setenv` (0x380f8): **`rootfs_size=0x<file size>`** (the kernel token sets `kernel_size`) |
| 0x30c88–0x30cc0 | `sprintf("nand scrub 0x%x 0x%x", offset, size)` = `nand scrub 0x5a0000 0x6a00000`: the **whole** partition, 848 PEBs, bad-block markers included; printed as `cmd=…`, run; non-zero → return, no write |
| 0x30cc4–0x30cd0 | `strncmp(name, "rootfs", 6)` (0x63ce8, literal 0x751a5) — **the result in r0 is never used**: 0x30cd4 reloads the file size from the stack and r0–r3 are overwritten for the next `sprintf`; there is no branch. The comparison changes nothing; `rootfs` is written exactly like `kernel` [V] (a removed special case, [I]) |
| 0x30cd4–0x30d04 | `sprintf("nand write 0x%x 0x%x 0x%x", 0x4000000, offset, filesize)`, run |

Consequences:

- **No size check** [V: between 0x30c3c and 0x30d04 the file size is only formatted, never
  compared]: a `rootfs.img` larger than 0x6a00000 (111,149,056 bytes) would be written on into
  userdata (mtd7). `make-stick.sh` refuses any image over 848 PEBs.
- **A short image leaves the rest of mtd6 erased** [V]: the scrub erased all 848 PEBs, the write
  covers the file size only. Our `rootfs.img` (634 PEBs) leaves 214 PEBs blank, which UBI
  accepts read-only (nandsim, `research/nand-root-image.md` section 5).
- **Environment**: `rootfs_size` is saved by the `saveenv` at 0x31564. Its only other user is the
  `uboot` token's keep-list at 0x71fec (`arkdata_size`, `bootlogo_size`, `bootanimation_size`,
  `reversingtrack_size`, `kernel_size`, `rootfs_size`, `userdata_size`, `backlight`, `screen`;
  referenced from 0x315dc and the relocation table only), which carries them over an
  environment rewrite. `bootcmd` (`run nandboot` = `run setbootargs ; bootnand`, vendor
  `uboot-env.bin`) does not read it [V].
- **RAM**: the whole file is loaded at 0x4000000 before the erase [V]. Files flashed this way
  before: the vendor `rootfs.img` (100,925,440 bytes, 770 PEBs) and the 2026-11-08 SSH2
  package's (102,105,088 bytes, 779 PEBs; "flashed from USB on the tested unit",
  the retired `firmware/custom/README.md`); the 2026-11-14 r3 build's is 102,236,160 (780 PEBs; the README
  names r3 as the last USB flash, [I] that it is this build). Ours is 83,099,648; the r10 root for
  `recovery-root` is 102,367,232 (781 PEBs, 262,144 bytes more than 2026-11-08) [I: fits; not
  flashed by U-Boot so far].
- **ECC**: only `nboot` switches ECC (`switchecc 1` at 0x310f4, back with `switchecc 0` at 0x3119c); `rootfs` is written with
  the default ECC, the one Linux reads with [V].
- **`nand write`** in U-Boot 2012.10 is `nand_write_skip_bad` [I, from that version's source;
  the binary's command table was not traced]; the unit has 0 bad blocks in mtd6, so no shift.
- **Power loss** during the root write: the kernel is already new; the root is partial (missing
  LEBs or no UBI). The NAND kernel then refuses the volume (`nand-root.sh`: corrupted / not
  attached) and uses a stick root if one is there; the same stick still holds `update` (the NAND
  init renames it only when the volume in use is that `rootfs.img`), so the next cold start
  writes both again [I].
- Time for an 83 MB load, a 106 MiB scrub and the write: not measured [U].

Implemented in `install/make-stick.sh` (`install-root`, `recovery-root`, both need
`--allow-rootfs`) and in the NAND init's update rule (`install/nand-root.sh`,
`nand_update_hygiene`); procedure and rehearsal in `install/README-stick.md`; plan in
`research/stick-free-install.md`.
