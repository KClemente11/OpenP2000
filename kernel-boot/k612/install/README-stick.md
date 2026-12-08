# Preparing the USB stick that installs (or recovers) the kernel

This is the guide to the OpenP2000 installer stick: a USB stick that puts the OpenP2000 kernel
and root file system on a P2000 head unit through the unit's own U-Boot updater, and that puts
the original system back. OpenP2000 contains no vendor software; the two recovery modes need
the vendor's update packages, which you supply yourself (`P2000_STOCK_ZIP`,
`P2000_UNIT_ROOT_ZIP`).

Tool: `kernel-boot/k612/install/make-stick.sh` (macOS, POSIX sh). Date: 2026-12-06.
Background: `kernel-boot/k612/research/uboot-recovery.md` (how the vendor U-Boot reads
the stick; proven kernel-only recovery run, 2026-12-06).

## What the stick does

At every power-on, before Linux starts, the vendor U-Boot looks for a file `update` on the
first FAT partition of the USB stick. The words in it say which partitions to rewrite. In its
default modes this tool only ever writes the word `kernel`, so the only partition that can
change is the kernel partition (mtd5, 4 MiB). The two root modes (`install-root`,
`recovery-root`, only with `--allow-rootfs`) write `kernel` and `filesystem`: the kernel
partition and then the **whole root file system partition** (mtd6, 106 MiB). The two logo
modes write `bootlogo` alone (the 512 KiB boot-logo partition, mtd8). U-Boot, S-Loader and
your user data (mtd7: SSH identity, settings) are never touched by any mode.

| Mode | Files written to the stick | Purpose |
| --- | --- | --- |
| `install` | `zImage` (the 6.12 kernel), `update` (8 bytes, `kernel` + CR LF), plus any runtime files you name | put 6.12 in the kernel partition and carry the OpenP2000 files |
| `recovery` | `zImage` (the stock 3.4 kernel from the vendor package, SHA-256 `04dc369f...46f9fc`, 3,255,848 bytes), `update` (same 8 bytes) | put the stock kernel back |
| `install-root` (`--allow-rootfs`) | `zImage` (a NAND install kernel), `rootfs.img` (our root image, `rootfs-nand/build.sh`), `update` (20 bytes, `kernel` CR LF `filesystem` CR LF), plus runtime files | 6.12 in the kernel partition and our root in mtd6: no stick needed afterwards |
| `logo` | `bootlogo` (default `branding/bootlogo.jpg`, the OpenP2000 logo, or a file you name), `update` (10 bytes, `bootlogo` CR LF); nothing else | the boot logo U-Boot shows (mtd8, 512 KiB); `research/boot-branding.md` |
| `logo-stock` | `bootlogo` (the vendor's logo cut from an mtd8 dump, pinned SHA-256 `3220d3cc…`, 15,155 bytes), the same `update` | put the vendor logo back |
| `recovery-root` (`--allow-rootfs`) | `zImage` (stock 3.4, pinned as above), `rootfs.img` (the root the unit runs today: the 2026-11-19 r10 package's, 102,367,232 bytes, SHA-256 `54ba3d1c…`; package `d733cb00…`), `msn_factory_configs/` (that package's three vehicle files, pinned), `update` (the same 20 bytes) | put the unit back to its present stock system, kernel and root |

Files in the stick's top directory for the installed 6.12 kernel (`zImage-install` from
`kernel-boot/k612/install/build.sh`; `research/install-kernel-size.md`,
`research/cold-boot-contract.md`):

| File | Needed | Made by | What it does |
| --- | --- | --- | --- |
| `p2000-root.sqsh` | yes | `kernel-boot/k612/rootfs/build.sh` (`kernel-boot/build/k612/rootfs/`) | the root file system (UI, services, LIVI). Without it the screen shows a banner asking for the stick. |
| `p2000-modules.sqsh` | yes | `install/build.sh`, **same build as the zImage** (`kernel-boot/build/k612/install/`) | kernel modules (Bluetooth, MFi I2C, sound, video decoder), Bluetooth firmware, hostapd, `p2000-mcu-ready`. The zImage names its SHA-256; `make-stick.sh install` refuses any other copy, and the unit refuses one from another build. |
| `p2000-openmmi.conf` | optional | `kernel-boot/k612/rootfs/p2000-openmmi.conf` | settings (right-hand drive etc.) |
| `p2000-carry.cpio` | optional | **the user**, per unit, from the unit's own files (never from this repo; see `research/cold-boot-contract.md` section 3) | Wi-Fi access point and SSH identity, as a kboot jump passes them. Private: host key, credential hash, Wi-Fi passphrase lie unencrypted on the stick. Must not contain `seed` (refused). This script never writes or deletes it. |
| `p2000-mcu-ready.enable` | optional, empty | by hand | the autostart sends the MCU ready command (13/59) once. With the default `zImage-install` the MCU port is receive-only and the tool refuses (status `mcu-ready failed (port cannot transmit ...)`); only the `-mcutx` kernels can transmit. Status: `sent (enabled by p2000-mcu-ready.enable on the stick)` |
| `/etc/openp2000/mcu-ready.enable` | in the **root image**, not on the stick | `rootfs-nand/build.sh MCU_READY=1` | the same as the stick file, for a boot without a stick (our root in NAND): the iDrive keys need the ready frame after a cold start. The image for this unit is built with it (user approval 2026-12-06); the default image has none. Status: `sent (enabled by /etc/openp2000/mcu-ready.enable in the root)` |
| `p2000-mcu-ready.off` | optional, empty | by hand | vetoes both enable files: nothing is sent to the MCU (status `off (p2000-mcu-ready.off on the stick)`). Without any of the three files: `off (no p2000-mcu-ready.enable on the stick, no /etc/openp2000/mcu-ready.enable in the root)` |
| `p2000-autostart.off` | optional, empty | by hand | no automatic start (console stays; it is shown instead of the boot splash). The `update` rename still happens. |
| `p2000-diag.on` | optional, empty | by hand | full diagnostics for the whole run (snapshots every 2 s, stick stays `-o sync`): the forced command line cannot carry `p2000.diag=1`. Also shows the text console instead of the OpenP2000 boot splash from the stick mount on (`research/boot-branding.md`). |
| `p2000-ssh.on` | optional, empty | by hand | NAND kernels: SSH on for this start whatever Settings > SSH access says (recovery without a screen). Only the logins that already exist work (the page's password, the userdata owner credential and keys); nothing new is authorised. Read once, when the network starts; a stick plugged in later changes nothing (`/bin/p2000-ssh`, `research/ssh-access.md`) |
| `p2000-ssh.off` | optional, empty | by hand | NAND kernels: SSH off for this start (wins over `p2000-ssh.on` and the saved choice) |
| `p2000-diag/runN/` | written by the unit | init | `kmsg.log` (boot log), `coldboot.txt` (cold-boot register fixups), `snap-quiet.txt`. The NAND kernels write the first two only once the autostart is done (the root is mounted first), or at the stick mount with `p2000-diag.on` |

## Usage

```
sh kernel-boot/k612/install/make-stick.sh install  /Volumes/STICK kernel-boot/build/k612/install/zImage-install \
     kernel-boot/build/k612/install/p2000-modules.sqsh \
     kernel-boot/build/k612/rootfs/p2000-root.sqsh kernel-boot/k612/rootfs/p2000-openmmi.conf
sh kernel-boot/k612/install/make-stick.sh recovery /Volumes/RECOVERY
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx kernel-boot/build/k612/rootfs-nand/rootfs.img
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs recovery-root /Volumes/ROOTRECOVERY
```

Options: `--dry-run` (all checks, prints the plan, writes nothing), `--force` (replace an
existing `zImage`/`update` and accept stray token-named files; shows what was there first).

Everything is checked before anything is written; each failure prints a reason and exits
non-zero:

- the volume is a mounted, external, removable, non-virtual FAT32 volume, partition 1 of
  an MBR disk (the updater reads partition 1); the internal disk, disk images, exFAT/NTFS/
  FAT16 and GPT disks are refused. The script never formats or repartitions.
- install: the kernel is at most 0x3E0000 (4,063,232) bytes and carries the ARM zImage
  magic `0x016F2818` at offset 0x24. (The updater does not check size, so a larger file
  would run into the root file system partition.) Recovery: the zImage inside the vendor
  zip must match the pinned size and SHA-256. The vendor package is not in this repository:
  set `P2000_STOCK_ZIP=/path/to/vendor-update-v20221121.zip` (your own copy).
- `update` contains only `kernel`. The script refuses a stick whose existing `update`
  selects other words, or which already holds files named for other updater words
  (`bootlogo`, `rootfs.img`, `userdata.img`, `uboot.bin`, ...) unless `--force`; it never
  deletes them. It refuses runtime files with those names.
- an existing `zImage` or `update` is shown (size, SHA-256) and kept unless `--force`.
- install with a zImage from `install/build.sh`: the `p2000-modules.sqsh` given (or already on
  the stick) must be the one built with it (its SHA-256 is in the zImage's appended device
  tree, `p2000,modules-sha256`). A runtime file named `p2000-carry.cpio` is refused.

After writing it removes any `._*` sidecars it created for those names, runs `sync`, re-reads
the files from the volume and compares SHA-256 and size, prints a summary and does **not**
eject. Eject yourself: `diskutil eject /dev/diskN` (the command is printed).

Root modes, in addition (all before anything is written):

- `--allow-rootfs` is required for `install-root` and `recovery-root` and refused with the
  other modes. `update` is exactly `kernel\r\nfilesystem\r\n` (20 bytes); an existing
  `update` with any other word, or stray files named for other words (`userdata.img`,
  `uboot.bin`, `Uuidcode.ini`, ...), are refused without `--force`; an existing `rootfs.img`
  is shown and kept unless `--force`.
- `install-root`: the zImage passes the size and magic gates, carries `p2000,kernel-id` in its
  appended device tree (a NAND install kernel) and its zImage proper has the SHA-256 its own
  device tree names (`p2000,zimage-sha256`). `rootfs.img` passes `rootfs-nand/check-ubi.py`
  (every EC/VID header and CRC, both volume tables, every static LEB's data CRC; geometry
  compared field by field with the stock geometry recorded in `check-ubi.py`
  (`STOCK_GEOMETRY`, measured once on the vendor `rootfs.img`; with `P2000_STOCK_ZIP` set also
  with that package's `rootfs.img`), is at most 688 PEBs (our root's cap: the last 160 PEBs
  of mtd6 are the `p2000-addon` partition; U-Boot does not check the size), has one static
  volume `rootfs` of at most 664 reserved PEBs (688 − 4 − 20 bad-block reserve), and its
  squashfs holds
  `usr/lib/p2000-kmod/<that kernel id>/` with `p2000-kernel-id` and the four module groups
  (directory tables read on the Mac: needs Python 3.14 or the `zstd` command). A stick holding
  `p2000-nand-root.off` is refused (the unit would then run the stick root, not the new one).
- `recovery-root`: the stock zImage as `recovery`; the r10 package must have the pinned
  SHA-256, its `rootfs.img` the pinned size and SHA-256 and pass `check-ubi.py` (structure and
  geometry), and its three `msn_factory_configs/` files their pinned hashes. Neither package
  is in this repository: `P2000_STOCK_ZIP` and `P2000_UNIT_ROOT_ZIP` name your own copies.

## Flash procedure (install)

1. Build or pick the 6.12 `zImage` and the runtime files. Keep the **recovery stick** (below)
   ready first. Do not start without it.
2. Put a small, plain FAT32 stick (MBR, one partition) in the Mac. Run `make-stick.sh install`
   with `--dry-run` first, then without it. Read the summary: every line must say `ok`.
3. `diskutil eject` the stick.
4. In the car: **gear not in reverse** (the updater is skipped while the reverse signal is on).
5. Switch the unit **completely off** (a cold start: all power removed or the car off long
   enough that the unit is really off). A Linux `reboot` is not the same thing and is not
   what this procedure tests. Insert the stick, then switch on.
6. A kernel update shows the vendor upgrade screen (the small boot-logo updates showed none;
   the kernel one did on 2026-12-06). Wait until it finishes and the unit restarts by itself.
   Do not cut power while the screen is up: a half-written kernel is repaired by the recovery
   stick, but avoid it.
7. The stick re-flashes the kernel on **every** cold start while the file `update` is on it.
   The installed 6.12 kernel renames it to `update.done` at its first stick mount, if it holds
   only `kernel` and the stick's `zImage` is the kernel that is running (init, whatever the
   autostart switches; the result is in `/run/p2000-update.status` and the boot log). A
   read-only stick is opened for the rename only; a write-protected one keeps `update`. Until
   you have seen `update.done` on the stick, take it
   out as soon as the unit is up. Check on the Mac afterwards that the stick has no `update`.

## Recovery procedure (6.12 does not start)

U-Boot and S-Loader stay intact, so U-Boot's updater still runs before the kernel starts.

1. On the Mac: `make-stick.sh recovery /Volumes/RECOVERY` on a second stick. Keep this stick
   permanently; do not put anything else on it. Never add other words to its `update`.
2. In the car: not in reverse. Switch the unit fully off, insert the recovery stick, switch on.
3. The upgrade screen appears while U-Boot erases and rewrites the kernel partition; then the
   stock system starts. This is exactly the run that worked on 2026-12-06 (stock kernel written
   back, partition unchanged).
4. Remove the stick. With it inserted, every cold start rewrites the kernel again.

Limit: this restores the **kernel** only. It does not change the root file system or user data.

## Root flash: our root into mtd6 (`install-root`)

Background: `research/stick-free-install.md` (the plan step by step and how to judge each
step), `research/uboot-recovery.md` section 7 (how U-Boot writes `filesystem`). Do the
**rootfs recovery rehearsal** below first, and keep both recovery sticks (`recovery` and
`recovery-root`) ready.

1. Build: `MCU_TX=1 NAND=1 rtk proxy sh kernel-boot/k612/install/build.sh`, then
   `MCU_READY=1 rtk proxy sh kernel-boot/k612/rootfs-nand/build.sh` (the root's
   `/etc/openp2000/mcu-ready.enable`: without a stick nothing else enables the MCU ready frame,
   and the iDrive keys stay dead after a cold start) (`install/ARTIFACTS.md` names the
   current hashes). The root image must carry the module tree of the kernel you flash with it;
   the gate checks this.
2. A plain FAT32 stick (MBR, one partition, at least 128 MB free). `make-stick.sh --dry-run
   --allow-rootfs install-root /Volumes/STICK <zImage-install-nand-mcutx> <rootfs.img>`, read
   the plan, then the same without `--dry-run`. Every line of the summary must say `ok`. Put no
   `p2000-carry.cpio` and no `p2000-nand-root.off` on it. `p2000-diag.on` (empty) is useful for
   this first boot: the boot logs then reach the stick even if the unit stops early.
3. In the car: not in reverse, unit fully off, insert the stick, switch on. The upgrade screen
   stays up longer than for the kernel alone (an ~83 MB file is read, 106 MiB erased and
   written; time not measured). Do not cut power while it is up.
4. The unit then boots 6.12 with our root from NAND. With the stick still in, the NAND init
   renames `update` to `update.done` once the root in use is this `rootfs.img` (the squashfs
   super block on the stick and in NAND compared; `/run/p2000-update.status`, boot log
   `stick: update renamed to update.done (kernel and root flash)`). Until you have seen
   `update.done` on the stick, take it out as soon as the unit is up.
5. Then switch off, remove the stick, cold start **without any stick**: Wi-Fi and CarPlay
   must come up, and SSH if it is on for this unit (images ship with SSH off; it runs when
   Settings > System > SSH access is on, or on a unit provisioned before that page existed:
   `docs/SSH.md`) (the boot log says `flash carry: ... from our root image (usr/share/p2000-stock
   ...)`: that directory holds the project's own Dropbear and access point files, the name is
   kept for installed kernels; SSH with the pinned `known_hosts` must not warn), the autostart
   status says
   `mcu-ready sent (enabled by /etc/openp2000/mcu-ready.enable in the root)` and the iDrive keys
   work.

The access point passphrase is per unit and is in no image: the unit reads it from its flash
state (`/r/state/wifi/passphrase`), or makes 16 characters from the kernel RNG and saves them
there. It is never printed. To keep a unit's existing passphrase, put it into that file once
or build that unit's image with the private input `AP_PASSPHRASE_FILE`
(`rootfs-nand/build.sh`, `install/flash-carry.sh`).

## Back to the present system (`recovery-root`)

`make-stick.sh --allow-rootfs recovery-root /Volumes/ROOTRECOVERY` on a dedicated stick (keep
it; nothing else on it). Cold start with it, not in reverse: U-Boot writes the stock kernel and
the r10 root, and the stock system starts. **The stock system never renames `update`**: take
the stick out as soon as the stock system is up, or every cold start writes both again. User
data is not touched, so the SSH identity, the owner credential and the settings in `/data`
stay. Root-side state of today's unit that is not in the r10 image comes back as in the image
(`research/stick-free-install.md` section 1: crash logs, the DHCP lease file, an unused
`etc/p2000-early-drivers.sh`, and the vehicle files `msnprofile/FactoryConfig.ini`,
`MsnProductInfo.ini`, `etc/icon_120x120.png`, which the stock UI takes from the stick's
`msn_factory_configs/` when it asks "Find the factory configuration file, do you upgrade it?":
answer yes [I]).

## Rootfs recovery rehearsal (before the first `install-root`)

Purpose: prove on this unit, while nothing is at stake, that a `filesystem` flash from a cold
start works and that `recovery-root` really gives back today's system. It writes the present
root (the r10 image the unit already runs) over itself, and the stock kernel over the 6.12
kernel.

1. Before: note under the present system (6.12 from NAND, or stock): over SSH, read-only,
   `fw_printenv kernel_size rootfs_size` under stock if convenient; the SSH host key fingerprint
   the Mac sees (`ssh-keygen -F` with the pinned `known_hosts`, nothing new accepted).
2. `make-stick.sh --allow-rootfs recovery-root` on the ROOTRECOVERY stick, cold start with it.
3. Expect: the upgrade screen (longer than the kernel run), then the **stock** system with the
   stock UI. Take the stick out once the stock UI is up. If the stock UI offers the factory
   configuration from the stick, accept it.
4. Check: SSH connects with the pinned `known_hosts` and **no host-key warning**; owner login
   works (userdata untouched); the stock UI, the iDrive controller and stock CarPlay work as
   before; `fw_printenv rootfs_size` = `0x61a0000` (102,367,232, the file size: proof that
   this U-Boot wrote mtd6); `kernel_size` = `0x31ae28`.
5. Then put 6.12 back with the kernel stick (`install`, `zImage-install-nand-mcutx` +
   `update` = `kernel`) as on 2026-12-06, and confirm the cold start with Wi-Fi, SSH and
   CarPlay from the stock root (unchanged path).

If step 3 shows no upgrade screen, nothing was written: check the stick (MBR, FAT32, files at
the top) and the reverse signal. If the stock system does not start after a visible upgrade,
the same stick writes both partitions again at the next cold start; the vendor's full update package
(your own copy; it is not in this repository) is the last resort (it resets userdata, so SSH
would need fresh provisioning).

## Rules (read once)

- Never add other words to `update`. Words are `nboot`, `uboot`, `arkdata`, `filesystem`,
  `userdata`, `uuiddata`, `bootlogo`, `bootanimation`, `reversingtrack` and `kernel`; the others
  rewrite boot loaders or erase user data. This tool writes `kernel`, `filesystem` only in
  the two root modes with `--allow-rootfs`, and `bootlogo` alone in the two logo modes; never
  any other.
- Keep a second, known-good recovery stick. Do not use the install stick as the recovery stick.
- Every stick re-flashes at each cold start while `update` is present. Hot reboots from Linux
  also flash when the stick is already known to the unit, so remove or rename `update` when done.
- Large (30 GB+) or slow sticks worked here, but a small plain FAT32 stick is the safest choice.

## Boot logo (`logo`, `logo-stock`)

`make-stick.sh logo VOL` writes the OpenP2000 logo (`branding/bootlogo.jpg`) as `bootlogo` and
`update` = `bootlogo\r\n`. A cold start then makes U-Boot erase the 512 KiB `bootlogo`
partition and write the file (no upgrade screen for a file this small); the new logo shows from
the following power-on. Proof: `fw_printenv bootlogo_size` = the file size (0x26c1). **Take the
stick out (or delete `update`) after that start**: nothing renames a `bootlogo` update, so every
cold start with it rewrites mtd8. Any other picture: `branding/make-bootlogo.py encode` (400x240
or smaller, multiples of 16), then `make-stick.sh logo VOL my.jpg`; the script refuses a file
that `make-bootlogo.py check` refuses (progressive, not 4:2:0, more pixels than the stock logo,
over 64 KiB) and anything over the 512 KiB partition. Back to the vendor logo:
`make-stick.sh logo-stock VOL .local/nand-612-20261125/mtd8.a.bin` (the JPEG is cut at EOI and
checked against its pinned SHA-256; `bootlogo_size` becomes 0x3b33 again).

## What could not be determined

- How the per-unit `p2000-carry.cpio` is produced: only the reading side exists (init takes
  it from the stick when no kboot carry is present). With the plain `zImage-install` there is
  no access point, SSH or wireless CarPlay after a cold start without it; the NAND kernels
  build the carry from the unit's own flash instead (`install/flash-carry.sh`).
- The `update.done` rename has only run offline (`install/init-test.sh`,
  `install/autostart-test.sh`), not on the unit.

## Test record (2026-12-06, on a disk image, no real stick)

A 64 MB FAT32 image with MBR (`hdiutil create -layout MBRSPUD`) in a scratch directory,
attached, exercised, detached and deleted. The test-only switch
`P2000_STICK_TEST_ALLOW_IMAGE=1` skips only the internal/removable/virtual gates (the image
is, by design, none of them); never set it for a real stick. Without it the script said:
`is a disk image / virtual device; refusing`. `recovery /` (the internal disk) said
`is on an internal disk; refusing`.

With the switch set:

| Case | Result |
| --- | --- |
| `--dry-run install` with 2 runtime files | all checks passed, plan printed, volume unchanged (empty) |
| kernel of 4,096,000 bytes | refused: over the 4,063,232 limit |
| 100 KB file without the zImage magic | refused: magic not found |
| `install` (2,000,000-byte test zImage + 2 files) | wrote 4 files, `update` = `6b65726e656c0d0a`, all SHA-256 verified, no `._*` left |
| `install` again, no `--force` | refused, showed existing size and SHA-256 |
| `--force install` | replaced and verified |
| existing `update` = `uboot kernel filesystem` | refused without `--force` (selects other partitions); `--force` replaced with 8-byte `update` |
| stray `BootLogo` / `rootfs.img` on the volume | refused without `--force`, files never deleted |
| runtime file named `rootfs.img` | refused |
| `recovery` | stock kernel taken from the vendor zip, SHA-256 `04dc369f...46f9fc` matched; written and verified (3,255,848 bytes) |
| `recovery` with a missing zip / a zip whose `zImage` is not the stock one | refused (not found / wrong size) |
| path that is a folder inside the volume | refused (not the top of a mounted volume) |
| ExFAT image | refused: not FAT32 |
| GPT-partitioned FAT32 image | refused: not MBR |

Not exercised: a real removable USB stick (the removable/USB-bus gates passed their
negative cases only), FAT12/16 volumes, the `df` free-space note, and a stick with a
differently-cased `ZIMAGE`/`UPDATE` (the lookup is case-insensitive in code only).

### Root modes (2026-12-06, on a disk image, no real stick)

A 300 MB FAT32 MBR image, the same test-only switch; 23 cases and 28 checks, all passing in two
runs (`research/stick-free-install.md` section 6): `--allow-rootfs` required for both root modes
and refused with the others; `install-root` refused for a kernel without `p2000,kernel-id`, a
kernel whose id has no module tree in the image, a zImage not matching its own
`p2000,zimage-sha256`, a kernel over 0x3E0000, a `rootfs.img` with one data bit flipped (data
CRC), one larger than mtd6, the vendor UBIFS image, a stick with `p2000-nand-root.off`, an
`update` selecting `userdata`, a stray `userdata.img`, existing files without `--force`; written:
exactly `zImage`, `rootfs.img` and the 20-byte `update` (`6b65726e656c0d0a66696c6573797374656d0d0a`).
`recovery-root` refused with another package or extra arguments; written: stock `zImage`
`04dc369f…`, r10 `rootfs.img` `54ba3d1c…`, `msn_factory_configs/` (3 files) and the same
`update`. `install` and `recovery` unchanged (8-byte `update`). Not exercised: a real stick, a
volume too full for the 102 MB image.

### Logo modes (2026-12-06, on a disk image, no real stick)

A 64 MB FAT32 MBR image, the same test-only switch, deleted afterwards; 21 cases, all as
expected (`research/boot-branding.md` section 1.4): refused without the switch (disk image);
`--dry-run logo` wrote nothing; `logo` wrote exactly `bootlogo` (`c037df81…`, 9,921 bytes) and
`update` = `626f6f746c6f676f0d0a`; again without `--force` refused, with `--force` replaced;
`logo-stock` from the mtd8 dump wrote the 15,155-byte stock JPEG (`3220d3cc…`); refused: a dump
with one bit changed, `logo-stock` without a file, a progressive JPEG, a 1280x480 JPEG, a 4:4:4
JPEG, a PNG named `.jpg`, a 600 KB file, two files, an existing `update` that also selects
`kernel` (replaced with `--force`), a stray `rootfs.img` (without `--force`), `--allow-rootfs`
with `logo`. `install` and `recovery` dry runs unchanged.
