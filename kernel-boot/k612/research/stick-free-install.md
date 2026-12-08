# Stick-free install: our root into mtd6

> **Changed 2026-12-08.** This note records the design as built on its date. Since then the root image carries no vendor file and no vendor archive is a build input. `/usr/share/p2000-stock/` (the name is kept because installed kernels read it) holds the project's own files: Dropbear from `ssh/owner/build` and the access point files `rootfs-nand/ap/hostapd.conf` and `udhcpd.conf`, written for this hardware, with no passphrase. The access point passphrase is per unit: `/r/state/wifi/passphrase` in the flash state, else 16 characters from the kernel RNG saved there, never printed (optional private build input `AP_PASSPHRASE_FILE`). The UBI geometry is checked against constants recorded in `check-ubi.py` (`STOCK_GEOMETRY`); `STOCK_ZIP` is only an optional cross-check. Vendor packages come only from the user (`P2000_STOCK_ZIP`, `P2000_UNIT_ROOT_ZIP`), to restore or cross-check the user's own unit. Paths under `firmware/` below were removed from the repository. Current description: the headers of `rootfs-nand/build.sh`, `install/flash-carry.sh` and `install/make-stick.sh`.

Date 2026-12-06. Built and checked offline (host harnesses, QEMU with nandsim, a FAT32 disk
image); **nothing here has run on the unit and nothing was written to any NAND.** Labels:
**[V]** verified in a file, build or test (path or command), **[I]** inference, **[U]** unknown
until the unit shows it. Artifacts and hashes: `install/ARTIFACTS.md`. Stick procedures:
`install/README-stick.md`. U-Boot's `filesystem` token: `research/uboot-recovery.md` section 7.

Goal: 6.12 in mtd5 (done) **and our root in mtd6**, so the unit cold-boots to Wi-Fi, SSH and
CarPlay with no stick at all. Flashing mtd6 removes the stock root, which the cold-start carry
reads today (`research/cold-start-credentials.md` section 2). The user decided that the access
point template (with the vendor-default passphrase) may be taken from the stock image at build
time and placed in our root image; it never appears in sources, logs, tests or notes.

## 1. Which root is in mtd6 today

Method [V]: per-file SHA-256 manifests (regular files, link targets) of the 2026-11-25 dump
`.local/nand-612-20261125/mtd6.a.bin` (`.b` gives the same) and of candidate images, extracted
with ubireader in `p2000-rootfs-tools:0.1` in a scratch directory; only hashes left the
container. ubireader reads the UBIFS index only and misses journal-only updates, so the
journal-aware list taken from the same dump on 2026-11-25 (`stockroot-612.sha256`, 1,042 files)
was used for the final comparison; both agree on the files below. Candidates: the vendor
`rootfs.img` (v20221121), the 2026-11-08 SSH2 package (flashed from USB), the
`firmware/modified/system/main` build, the 2026-11-14 r3 build, the 2026-11-19 r10 package, and
the build manifests of all 56 builds under `firmware/modified/system/`.

**Result: the unit runs the 2026-11-19 r10 root** (installed file by file over SSH,
the retired `firmware/custom/README.md`) plus run-time and per-install files [V]. Against r10 only 7 paths
differ, none from r10 is missing, and all 1,133 links are equal:

| Path | Why it differs |
| --- | --- |
| `data/minidump/err-5.log`, `err-6.log`, `data/udhcpd.leases` | written at run time by stock |
| `msnprofile/FactoryConfig.ini`, `msnprofile/MsnProductInfo.ini`, `etc/icon_120x120.png` | equal to the r10 package's `msn_factory_configs/` files (BMW CIC group, `firmware/vehicles/mmi3g-ccc-cic-nbt-ntg/FactoryConfig.ini`): the stock UI copies them from the flash stick |
| `etc/p2000-early-drivers.sh` | left over from r3, unreferenced (`docs/evidence/release-20261115.json`) |

Next closest are the r7 and r9 builds (9 paths each); the 2026-11-14 r3 build differs in 26,
the 2026-11-08 package in 29, the vendor image in 57, the `main` build in 55 (its Dropbear
`80589c44…` and its `etc/p2000-ssh/authorized_keys` are not on the unit).

What `flash-carry.sh` reads from the stock root, on the unit and in r10 [V]:
`etc/hostapd/hostapd.conf` 640 bytes (the vendor template, the same file in the vendor image and
every custom image; hash in `build-info.txt` only), `etc/udhcpd.conf` `710b5889…` (2,927 bytes,
the same everywhere), `usr/sbin/dropbear` `f254f80c…` (248,016 bytes, the owner build, static
ARM EABI5, no interpreter, no dynamic section; not in the vendor image), and **no**
`etc/p2000-ssh/authorized_keys` (login is the owner credential from userdata, as seen on
2026-12-06).

**Pin** [V]: the 2026-11-19 r10 package `P2000-SSH2-USB-Free.zip` (then tracked in Git; removed 2026-12-08, the user's own copy is named with `P2000_UNIT_ROOT_ZIP`)
SHA-256 `d733cb00636f44e70bc828c9ae0ea722645a88c49e79f60110bff1037800efff`, its `rootfs.img`
SHA-256 `54ba3d1c68ff2fdd85a5173c6963b64a011ef94db9396f5e3e9d53beb106031e`, 102,367,232 bytes
(781 PEBs); the same file is `firmware/modified/system/native_ui_fast_start_20261119_r10/rootfs.img`
in the main checkout. Its `zImage` is the stock kernel `04dc369f…`.

[U] whether the unit's root changed after the 2026-11-25 dump (nothing in the notes says so;
the 6.12 work since then ran from RAM and the stick).

## 2. What was built

- **Root image** (`rootfs-nand/build.sh`): the trimmed root plus `/usr/share/p2000-stock/`
  holding `etc/hostapd/hostapd.conf`, `etc/udhcpd.conf`, `usr/sbin/dropbear` copied from the
  pinned r10 `rootfs.img` at build time (optional `etc/p2000-ssh/authorized_keys`: absent), and
  a `SHA256SUMS`; directories 0700, files 0600, Dropbear 0700, root:root. The build checks the
  two public files against pinned hashes, Dropbear is a static ARM executable, the template is
  for `wlan0` with an 8..63-character passphrase (counted, never printed), the modes inside the
  finished squashfs (`unsquashfs -lls`), and the module trees by reading the UBI image back
  (`check-ubi.py --kmod-id`). `build-info.txt` records path, size, mode and SHA-256 of each
  copied file, never contents; `/etc/p2000-root-nand` names the source image hash.
- **NAND kernels** (`install/flash-carry.sh`, `install/nand-root.sh`, `install/init-nand.patch`):
  see sections 3 and 4. Kernel id `f5577820…`, modules and kmod tar unchanged.
- **Stick script** (`install/make-stick.sh`): `install-root` and `recovery-root`, both only with
  `--allow-rootfs` (`install/README-stick.md`).

## 3. Boot path with our root in mtd6

Sources of the carry (`flash-carry.sh`), in order [V `install/nand-test.sh`, nandsim]: kboot's
`/carry`; `p2000-carry.cpio` on a stick present at start; then the flash: the SSH identity and
login **only from userdata** (unchanged); Dropbear, the template and DHCP from the **stock root
in mtd6 if it is one and usable** (today's path, same message as before), **else from the root
in use's `/r/ro/usr/share/p2000-stock/`** (NAND root or the trimmed root on a stick), every
copied file checked against its `SHA256SUMS`. Same RAM-only rules: `umask 077`, `/carry` 0700,
files 0600, nothing printed but names and reasons.

To make "the root in use" known, the NAND init now mounts the root **first** at the stick
mount, then runs the update rule, the carry and the autostart.

| Case | What happens |
| --- | --- |
| Our root in mtd6, no stick | no USB storage within 1 s → NAND root at once, autostart; carry: userdata (one UBIFS `-o ro` mount) + the NAND root's copy (`stock root: volume rootfs on rootfs is static, not a UBIFS volume`); `net_up` [V nandsim `own`] |
| Our root in mtd6, stick with the old full root (`d6c4ed38…`) | the stick is mounted (polled every 0.25 s), then `root_up`: **the NAND root wins**, because `root_up` tries NAND first unless the stick holds `p2000-nand-root.off`; the stick's `p2000-root.sqsh` is not used; carry as without a stick [V nandsim `own-stick`, nand-test] |
| The same with `p2000-nand-root.off` on the stick | the old stick root is used; it has no copy and mtd6 has no stock root, so no Wi-Fi/SSH (reason in the log) unless `p2000-carry.cpio` is on the stick [V nandsim `own-stick-off`] |
| Stock root in mtd6, trimmed root on a stick | stock root read as today (stock wins); if the stock root is unusable, the stick root's copy [V nand-test] |
| A USB disk without a FAT file system | the wait ends 3 s after its block device appears, not 15 s [V nand-test] |

**Boot logs** [V nand-test]: without `p2000-diag.on`, `kmsg.log` and `coldboot.txt` are written
to the stick once the autostart status says `done` (or there is no root or autostart, or after
~2 min); init goes quiet only after that. With `p2000-diag.on` they are written at the stick
mount, before the root, as before. On 2026-12-06 these writes took 4.2 to 10.5 s before the root
mount on every boot with a stick; with no stick nothing changes. The install (non-NAND) kernels
still write at the mount (their initramfs changed only for the MCU ready flag, section 8).

**Update rule** [V nand-test, 7 cases]: `kernel` alone is renamed by `stick_hygiene` as before.
`kernel` + `filesystem` (any order and line ends, ≤ 64 bytes) is renamed to `update.done` only
when the stick's zImage is the running kernel, the NAND root is in use, and the NAND volume is
the stick's `rootfs.img`: the EC/VID headers of the image's PEB 2 (static volume 0, LEB 0) and
the squashfs super block (96 bytes: sizes, table offsets, inode count, time) on the stick equal
the first 96 bytes of `/dev/ubiblock0_0`. Otherwise `kept (...)` with the reason.

## 4. U-Boot and the `filesystem` token (summary)

From `uboot.bin` [V, `research/uboot-recovery.md` section 7]: `filesystem` calls the **same
writer (0x30bd0)** as `kernel` with `rootfs`/`rootfs.img`; it loads the whole file to
0x4000000, sets and saves `rootfs_size=0x<file size>`, erases **all of mtd6** (`nand scrub
0x5a0000 0x6a00000`) and writes the file size only, so a shorter image leaves the rest erased;
**no size check**; the `strncmp(name, "rootfs", 6)` at 0x30cc4–0x30cd0 has no effect (result
unused). Order in one power-on: `kernel` then `filesystem`, then `saveenv`, then the boot goes on.

## 5. The plan on the unit, step by step

Prerequisites: the artifacts of `install/ARTIFACTS.md` (check the hashes); three sticks made by
`make-stick.sh`: **RECOVERY** (`recovery`, kernel only, the existing one), **ROOTRECOVERY**
(`--allow-rootfs recovery-root`), **INSTALLROOT** (`--allow-rootfs install-root` with
`zImage-install-nand-mcutx` `0c3e49cc…` and `rootfs.img` `a854ba16…` (MCU_READY=1), plus an empty
`p2000-diag.on`); a second stick with the trimmed root for step 2. Every flash is a cold start,
not in reverse. Ask before each unit action (`AGENTS.md`).

| Step | Action | What it proves | How to judge | Way back |
| --- | --- | --- | --- | --- |
| 1 | **Rootfs recovery rehearsal**: ROOTRECOVERY over today's unit (`README-stick.md`) | a `filesystem` flash from a cold start works on this unit with a 102 MB file; `recovery-root` gives back today's system; userdata survives a root flash | upgrade screen; stock UI; SSH with the pinned `known_hosts`, no warning, owner login; controller; `fw_printenv rootfs_size` = `0x61a0000`, `kernel_size` = `0x31ae28`; take the stick out once up | ROOTRECOVERY again; last resort the vendor full update (resets userdata) |
| 2 | New NAND kernel with the stock root: kernel stick (`install`, `zImage-install-nand-mcutx` `0c3e49cc…`, with `p2000-modules-nand.sqsh` copied as `p2000-modules.sqsh`, which the script's gate 4 asks for) and the new trimmed root `p2000-root-nand.sqsh` `91adc607…` copied as `p2000-root.sqsh` (it carries the modules itself), no `p2000-diag.on` | the new init on hardware with nothing irreversible: root mounted right at the stick mount, logs after the autostart, carry still from the stock root, `kernel`-only rename | kernel log (in `kmsg.log` after the autostart): `stick ... mounted; boot logs ... once the autostart is done`, `root:` before `stick: update renamed`, `flash carry: ... from the stock root`; autostart `done` earlier than 29.4 s (2026-12-06 trimmed-root run); SSH and CarPlay | RECOVERY (stock kernel; the stock root is still there) |
| 3 | **INSTALLROOT** (`kernel` + `filesystem`) with `p2000-diag.on` | U-Boot writes our 634-PEB image; the NAND kernel attaches it read-only and uses it; the carry comes from userdata and `/usr/share/p2000-stock` | longer upgrade screen; `ubi0: attaching mtd6`, read-only, `volume rootfs static`; `NAND root mounted ... (p2000 NAND root: Debian trixie armhf, trimmed (rootfs-nand))`; `root: NAND`; `flash carry: ... from our root image (usr/share/p2000-stock, ...; stock root: volume rootfs on rootfs is static, not a UBIFS volume)`; `stick: update renamed to update.done (kernel and root flash)`; SSH without a host-key warning; CarPlay | ROOTRECOVERY (stock kernel and root). The kernel-only RECOVERY stick is **no longer** a way back: the stock kernel needs the stock UBIFS root |
| 4 | Cold start **with no stick** | the goal: no stick needed | Wi-Fi `carplay_<4 hex>` (the same SSID as on 2026-12-06), SSH, CarPlay with sound; over SSH, read-only: `/run/p2000-root.src`, `/run/p2000-autostart.status`, `dmesg` for the root mount and carry times | as step 3 |
| 5 | Integrity of the written volume, over SSH at idle, read-only: SHA-256 of the first `data_bytes` of `/dev/ubiblock0_0` | U-Boot wrote every byte (skip-check means UBI did not check the data CRC) | equals `p2000-root-nand.sqsh` `91adc607…` (80,166,912 bytes) | — |
| 6 | Start-up time without and with a stick (no `p2000-diag.on`) | what the root-first order and NAND reads give | autostart `done` and `SSH ready` times against the 2026-12-06 runs | — |

A re-flash of only the 6.12 kernel later (`install`, `update` = `kernel`) keeps our root in mtd6.

## 6. Tests (offline, each run twice)

- Builds: two consecutive full builds (four install kernels, both module images, root image)
  gave identical SHA-256 for all nine artifacts [V]; `verify.sh`: install 283 checks, NAND 429,
  both VERIFIED (run by `build.sh` each time).
- `install/nand-test.sh` (in `verify.sh`): 84 checks pass, among them: our root in mtd6 without
  a stick (carry from userdata + the NAND root's copy, modes, contents, one UBIFS mount, no fake
  secret in the output); a copy file not matching `SHA256SUMS` and a template that is a link
  refused; stock root wins over a stick root's copy; a broken stock root falls back to it; our
  root + old full stick root (NAND wins) and with `p2000-nand-root.off` (refused, logged); boot
  logs deferred / at once with `p2000-diag.on` / at once without any root; no-FAT 3 s; 0.25 s
  polling; the seven update-rule cases.
- `install/nandsim-test.sh` (QEMU, nandsim with the unit's chip and partitions, all read-only):
  14 boots, 245 RESULT lines; new `own`, `own-stick`, `own-stick-off` (section 3) with a real
  squashfs in a static UBI volume read through `ubiblock0_0`, the copy root-only in it
  (`drwx------`, 3 × `-rw-------`, 1 × `-rwx------`), only `ubi1` (userdata) mounted by UBIFS,
  mtd6 and mtd7 byte for byte unchanged, no erase, a write to the ubiblock refused; no fake
  secret in any of the 14 console logs [V `kernel-boot/build/k612/install/nandsim/results.txt`].
- `rootfs-nand/nandsim-test.sh` on the real `rootfs.img`: attach read-only, 192 PEBs free, static
  volume 80,166,912 bytes, both module trees' `SHA256SUMS`, LIVI's manifest, the copy root:root
  0700/0600/0700 with `SHA256SUMS` ok, `ubiblock0_0` equal to the squashfs [V].
- `make-stick.sh` on a 300 MB FAT32 MBR disk image (test override only): 23 cases, 28 checks,
  all pass twice: `--allow-rootfs` required and refused elsewhere; non-NAND kernel, kernel with
  another id (module tree missing), damaged zImage, oversize zImage, data CRC error, image larger
  than mtd6, the vendor UBIFS image, `p2000-nand-root.off`, an update selecting `userdata`, a
  stray `userdata.img`, existing files without `--force`, another package for `recovery-root`
  all refused; `install-root` writes exactly `zImage`, `rootfs.img` and the 20-byte `update`;
  `recovery-root` writes the pinned stock `zImage`, r10 `rootfs.img`, `msn_factory_configs/`
  and the same `update`; `install` and `recovery` unchanged.

## 7. Not verified

- Everything on the unit [U]: a `filesystem` flash by this U-Boot from a cold start (only the
  vendor and custom full packages did it, `kernel` alone was run on 2026-12-06), its duration,
  the 102,367,232-byte r10 file (one PEB more than any image flashed so far, [I] fits), and the
  r10 `rootfs.img` itself (its USB package was never flashed).
- That the unit's root did not change after the 2026-11-25 dump [U]; that the stock UI offers
  and applies `msn_factory_configs/` after `recovery-root` [I].
- Our static volume written by U-Boot (BCH ECC of every page, 214 trailing PEBs erased) read by
  `ark_nand_ro` and attached read-only on the real chip [I; nandsim has software ECC and
  sub-page writes].
- Start-up time from the NAND root, and the cost of writing the boot logs while CarPlay starts
  [U]. The 1 s stick grace, the 0.25 s polling and the 3 s no-FAT limit on the real MUSB [I].
- The update rule's identity test compares headers and the squashfs super block, not every
  byte [I: it names the build]; step 5 checks the bytes.
- `nand scrub` also erases bad-block markers; mtd6 has 0 bad blocks today [V dump; I for the
  future].
- The trimmed root copied to a stick carries the template too (the same squashfs); keep such a
  stick private like the unit.

## 8. Addendum (2026-12-06, later): the MCU ready frame without a stick

Gap: after a cold start the MCU sends iDrive keys only after the SoC's ready frame (13/59), and
the install autostart sent it only when `p2000-mcu-ready.enable` was on the stick. With our root
in mtd6 and no stick the keys would be dead.

Change [V `install/autostart-test.sh`, `install/nand-test.sh`, nandsim]: the MCU ready step
(`install/p2000-autostart`, used by both the default and the NAND autostart) is enabled by the
stick's `p2000-mcu-ready.enable` **or** the root's `/etc/openp2000/mcu-ready.enable`; a stick file
`p2000-mcu-ready.off` overrides both. The status line names the source (`sent (enabled by ...)`,
failures end in `; enabled by ...`) or why it is off. The send itself is unchanged (transmit
gate, 9 bytes, exit codes 3/4). `rootfs-nand/build.sh MCU_READY=1` puts the empty flag
(root:root 0644) into the root image; the user approved sending the frame on this unit, so the
image for the unit is built with it, and the default build is checked to have none
(`install/ARTIFACTS.md` names both hashes). The `install-root` stick carries the
`MCU_READY=1` `rootfs.img`. Step 3 and 4 of section 5 additionally judge: status
`mcu-ready sent (enabled by /etc/openp2000/mcu-ready.enable in the root)` and working iDrive keys
with no stick. [U] on the unit until then.

Rebuilt and tested offline (two rounds, identical hashes for all 14 files; `install/ARTIFACTS.md`):
all four install zImages changed (their initramfs carries the install autostart), kernel ids
`0e61b9b2…`/`f5577820…`, the module images and the kmod tar did not; `zImage-install-nand-mcutx`
`0c3e49cc…` (3,766,269 bytes); `rootfs.img` `a854ba16…` (MCU_READY=1, for the unit) and the
default `451ada62…` (no flag, checked); the stick image `d6c4ed38…` unchanged. verify: install
287, NAND 436 checks, VERIFIED; `autostart-test.sh` the five flag cases (neither, stick, root,
both, `.off` over stick and root) plus the three failure strings; `nand-test.sh` the NAND
wrapper with the root flag, `.off` and neither; nandsim `own` and `own-stick`: `sent (enabled by
/etc/openp2000/mcu-ready.enable in the root)` (1 stubbed send), `own-stick-off`: off; 248 RESULT
lines, no fake secret; `make-stick.sh install-root` with the new pair: 23 cases, 28 checks pass.
