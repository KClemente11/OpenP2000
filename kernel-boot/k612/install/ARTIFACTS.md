# Install artifacts (current build, 2026-12-06, NAND state partition off by default; OpenP2000 boot splash; Wi-Fi recovery, RAM diagnostic record, stock L2 set-up)

> **Changed 2026-12-08.** The artifacts listed below are local build outputs made before two
> changes; nothing has been rebuilt yet, so the hashes are those of the earlier build.
> (1) The root image no longer carries any vendor file: `rootfs-nand/build.sh` needs no vendor
> archive, `/usr/share/p2000-stock/` (name kept for installed kernels) holds the project's own
> Dropbear (`ssh/owner/build`) and the access point files `rootfs-nand/ap/hostapd.conf` and
> `udhcpd.conf` without a passphrase, and the passphrase is per unit (`/r/state/wifi/passphrase`
> in the flash state, else 16 characters from the kernel RNG, never printed; optional private
> input `AP_PASSPHRASE_FILE`). The "Root image" item under "What changed in this build" below
> describes the retired design, in which those files were copied from the r10 package.
> (2) **Naming:** the artifacts were built before the rename OpenMMI -> OpenP2000
> and hold the old names (`/etc/openmmi`, `/opt/openmmi/mrlivi-ui`, `openmmi-*`, the "OpenMMI"
> splash); the text below already uses the new names. The sources now use the new names. The next install
> kernel build embeds the new `branding/splash.oms` (OpenP2000, 9,255 bytes, `1b753c97…`); the
> new `branding/bootlogo.jpg` is 10,611 bytes (`3b721bee…`); the next NAND root moves a flash
> state's `var/lib/openmmi/*.conf` to `var/lib/openp2000/` once (`install/nand-root.sh` state_migrate).

Built offline by `MCU_TX=1 NAND=1 rtk proxy sh kernel-boot/k612/install/build.sh` (all four kernels,
both module images), then `MCU_READY=1 rtk proxy sh kernel-boot/k612/rootfs-nand/build.sh` (the
root image for this unit) and, for comparison, the default root image with
`OUT=…/build/k612/rootfs-nand-default`. Output is in the ignored `kernel-boot/build/k612/`. Two
consecutive full rounds gave identical hashes for every file below (and for the four DTBs); verify:
install 313 checks, NAND 499 checks, both VERIFIED.

**NAND state partition, writing OFF by default** (latest, 2026-12-06, `research/persistent-state.md`;
NOT run on the unit). **Only the two NAND zImages changed** (`MCU_TX=1 NAND=1 … build.sh` twice,
identical; NAND verify 515 checks): kernel id `f5577820…`, both module images, the kmod tar, the
default kernels and so `rootfs.img` `a854ba16…` are byte-identical. The driver gains a write path for
`p2000-state` (mtd12, 0x7c60000, 25 blocks; the tail's last 4 blocks are mtd13 `stock-bbt`) that is
**closed at every boot**: all 14 partitions are registered read-only and the guard is shut; only
root, at run time, through `/sys/module/ark_nand_ro/parameters/state_write` (0600, a command-line
value is refused, every change logged) makes mtd12 writeable. Init does that, then runs the new
`/bin/p2000-statefs` (10.7 KB), only with an opt-in: `p2000-state-flash.on` on a stick (first line
`switch-only`: switch only, for `p2000-statefs blocktest`) or `/etc/openp2000/state-flash.enable` in
the root (`rootfs-nand/build.sh STATE_FLASH=1`, default 0; the images above do not have it);
`p2000-state-flash.off` overrides both. Without an opt-in nothing changes: state in RAM, the log
says "no opt-in … NAND writing stays off".

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `install/nand/zImage-install-nand` | 3,802,323 | `d9c9789e783469e71e8889a3602cff2c915585cebebee8e67810511ce17d442e` |
| `install/nand/zImage-install-nand-mcutx` | 3,802,361 | `7700620324448653751cc8ace53f7f762fb1804d12a8deedc451a91ead97ac85` (**the kernel for the unit** once approved; kernel-only flash) |

The table further down keeps the previous NAND zImages (`4329990d…`, `94d6cd1d…`): the recovery kernels
if this one is not wanted.

**OpenP2000 boot splash** (latest, `research/boot-branding.md`, `branding/`). **All four zImages
changed; nothing else did** (kernel ids `0e61b9b2…`/`f5577820…`, both module images, the kmod
tar and so `rootfs.img` `a854ba16…` are byte-identical; the spike and perf outputs too). For the
unit this is again a **kernel-only flash**: `zImage-install-nand-mcutx` `94d6cd1d…` with
`update` = `kernel`; mtd6 stays.

- Device trees (all four): `/coldboot` draws `branding/splash.oms` (OMS1, 9,404 bytes, SHA-256
  `ffc16e37…`, the `ring` proposal until the user chooses) into 0x0B400000 before the blocks
  switch to OSD1, so it replaces U-Boot's logo; the console (simplefb) moves to 0x0B658000 and
  stays hidden until init asks (`p2000-diag.on`, autostart off, no root at ~18 s), a panic (red
  band if the console has not drawn yet), the LCD driver failing, or 60 s without the LCD
  driver; the green stripe is gone. Device tree 18,775 / 19,059 bytes (+9.4 KiB).
- Kernel: `src/ark1668-coldboot.c` splash, flip, panic notifier, platform-bus notifier, timer,
  `/sys/module/coldboot/parameters/splash` (`console`, `redraw`); W=1 clean.
- Initramfs: `install/init.patch` (`splash_console`), `install/p2000-autostart` (the LCD start
  under the splash: console quiet, start, fbcon unbound, `redraw`, `prep` without its clear;
  `ui failed`/`lcd failed` bring the console back), the NAND autostart's `mark()` hook.
- Command line, `loglevel`, `fbcon=` unchanged: with `p2000-diag.on` the console looks as before.
- The U-Boot logo is separate: `make-stick.sh logo VOL` (`branding/bootlogo.jpg`, 9,921 bytes,
  `c037df81…`, `update` = `bootlogo`), `logo-stock VOL <mtd8 dump>` to go back. Not written yet.

**Wi-Fi self-recovery, diagnostic record, L2** (the build before, `research/wifi-recovery-and-diag.md`,
`research/l2-cache-cold-boot.md`). **All four zImages changed; nothing else did** (kernel ids,
module images, kmod tar, `rootfs.img` `a854ba16…` and the default `451ada62…` are byte-identical
to the previous build). For the unit this is a **kernel-only flash**: `zImage-install-nand-mcutx`
`f8b3611e…` with `update` = `kernel`; mtd6 stays. `make-stick.sh install VOL
zImage-install-nand-mcutx` with `p2000-modules-nand.sqsh` (`1e29b4dc…`, unchanged) copied as a
runtime file named `p2000-modules.sqsh` (gate 4 wants the image named in the zImage's device tree;
the NAND root's own modules are used anyway).

- NAND kernels' initramfs: the access point's watcher (`wifi-watch.sh`: deadline 30 s, steps
  hostapd → network step → rtw88 rebind → usb1 musb-hdrc rebind (VBUS cycle by the glue), at
  most 6 steps and 2 usb1 resets per boot, a check every 10 s afterwards, LIVI started late if
  the autostart had skipped it); the RAM record (`diag.sh`) saved, masked, to any FAT stick
  plugged in while the unit runs (`p2000-diag/runN/`, then the stick is read-only); init quiet
  as soon as the network has a status when a root is in use (was ~135 s without a stick); the
  flash carry waits 150 s for wlan0 (was 60 s) and records why it failed;
  `p2000-autostart livi-late`.
- All four device trees (`ark1668-p2000-install.dts`): the PL310 as stock 3.4 sets it
  (instruction prefetch, offset 0, tag/data latency 1 cycle, clock gating and standby).
  Expected on a cold start: `L2C-310 I prefetch enabled, offset 1 lines`, `AUX_CTRL 0x26020000`.
  The default install kernels change only by this.

**MCU ready frame without a stick** (later on 2026-12-06, `research/stick-free-install.md`
section 8): the install autostart (default and NAND) now sends the MCU ready frame when the
stick has `p2000-mcu-ready.enable` **or** the root has `/etc/openp2000/mcu-ready.enable`; a stick
`p2000-mcu-ready.off` vetoes both; the status names the source. This is in the initramfs of all
four install kernels, so **all four zImages changed** (kernel ids, modules images and kmod tar
did not). `MCU_READY=1` puts the empty flag (root:root 0644) into the root image; the user
approved the frame for this unit, so **`rootfs.img` `a854ba16…` (MCU_READY=1) is the one for the
unit**; the default build `451ada62…` has no flag.
Nothing here has run on the unit. Plan for the unit: `research/stick-free-install.md`.

Every install kernel carries the MCU transmit gate (`patches/install-mcu-tx-gate.patch`,
`research/mcu-ready-and-restart.md` section 8). Only the `-mcutx` device trees give the MCU port
a gate (`p2000,tx-gate`). Every device tree keeps `p2000,rx-only`.

**What changed in this build** (`research/stick-free-install.md`):

- **Root image** (retired 2026-12-08, see the note at the top): `rootfs-nand/build.sh` copied, at build time, the non-identity files the
  cold-start carry needs from the root the unit runs today (the 2026-11-19 r10 package
  `P2000-SSH2-USB-Free.zip` `d733cb00…`, no longer in the repository, its `rootfs.img`
  `54ba3d1c…`, both pinned) into `/usr/share/p2000-stock/` at the stock paths, root-only
  (directories 0700, files 0600, Dropbear 0700) with a `SHA256SUMS`: `etc/hostapd/hostapd.conf`
  (the access point template with the vendor-default passphrase; 640 bytes, hash in
  `build-info.txt` only), `etc/udhcpd.conf` (2,927 bytes, `710b5889…`), `usr/sbin/dropbear`
  (248,016 bytes, `f254f80c…`, static ARM, needs nothing else). The image has no
  `etc/p2000-ssh/authorized_keys`, so none is copied. The trimmed squashfs therefore changes
  (`p2000-root-nand.sqsh`, `rootfs.img`); the stick image `rootfs/p2000-root.sqsh` does not.
- **NAND kernels** (initramfs only; kernel id, modules and kmod tar unchanged):
  `flash-carry.sh` takes Dropbear, the template and the DHCP settings from the stock root in
  mtd6 if it is one and usable, else from the root in use's `/usr/share/p2000-stock/` (checked
  against its `SHA256SUMS`); the init mounts the root at the stick mount **before** anything
  else and writes the boot logs to the stick only with `p2000-diag.on` or once the autostart is
  done; the stick wait polls every 0.25 s and gives up after 3 s on a USB disk without FAT; the
  update rule also renames `kernel`+`filesystem` once the NAND volume is the stick's
  `rootfs.img`.
- `make-stick.sh`: `install-root` and `recovery-root` (both need `--allow-rootfs`).
- `zImage-install`, `-mcutx`, `p2000-modules.sqsh`, `p2000-modules-nand.sqsh`,
  `p2000-kmod-nand.tar` are byte-identical to the previous build.

| File (`kernel-boot/build/k612/…`) | Bytes | SHA-256 | Kernel id / note |
| --- | ---: | --- | --- |
| `install/zImage-install` | 3,607,079 | `5a2971e9b3ecdbcde012b3dd7618aee668476bdcc81a4422d7f0d96b9b7bcbaf` | `0e61b9b29021d78d5761b8265017dc558b32ba8994b37cee3780e12e4920c7d2`; root from the stick; MCU port receive-only, no gate |
| `install/zImage-install-mcutx` | 3,607,117 | `0d2c9a3255e49da51c2529df99d2ddd9f1fad8d970d624b957f7b72d5bcd4677` | same kernel and id; MCU port gated |
| `install/p2000-modules.sqsh` | 2,072,576 | `094d546d732d8238d8daf10c7603669a95cb2f9243f093b6e8a2b41183936971` | modules for id `0e61b9b2…` (unchanged) |
| `install/nand/zImage-install-nand` | 3,788,203 | `4329990dbe132a634819a369ec09d8a623ad6e24880c52239bf4e8bdc6f8ed3c` | `f5577820cf3030788a080c09a176ef78547c75049b9df1c51ff2e9a3d9fbb707`; root from NAND, stick fallback; carry from userdata + stock root or our root's copy; Wi-Fi watcher, RAM record; receive-only, no gate; 275,029 bytes under 0x3E0000; boot splash |
| `install/nand/zImage-install-nand-mcutx` | 3,788,241 | `94d6cd1db7632684604296af785888c197562bf8c1fe1ce04ed9109a7becd6bf` | same kernel and id; MCU port gated: **the kernel for the unit** (kernel-only flash now; `install-root` for a fresh unit) |
| `install/nand/p2000-modules-nand.sqsh` | 2,072,576 | `1e29b4dc9e03e21f0c5c22b9f34cf79d8303b42e6e8187da95bf5357bff6bd15` | modules for id `f5577820…`; stick fallback only (unchanged) |
| `install/nand/p2000-kmod-nand.tar` | 3,522,560 | `5250f917bb48fa6118fcf603b8a205c28e74e180559a9bf031ed063ed6e426f5` | the same tree for the root image (unchanged) |
| `rootfs-nand/rootfs.img` (**MCU_READY=1, for the unit**) | 83,099,648 (634 PEBs) | `a854ba16ff9bdd8094a8241ed39146412a04aaf8b08df14c719384b35b9c8c36` | UBI image for mtd6 (static volume `rootfs`, 632 LEBs, skip-check; 192 PEBs spare with the 20-PEB reserve); module trees for **both** ids; `/usr/share/p2000-stock/`; `/etc/openp2000/mcu-ready.enable` |
| `rootfs-nand/p2000-root-nand.sqsh` (MCU_READY=1) | 80,166,912 | `91adc6077317126de2073770f605068a9ebe95bd7148e5cb4174605246493664` | the squashfs inside that `rootfs.img` |
| `rootfs-nand-default/rootfs.img` (default) | 83,099,648 | `451ada62a2959c7b9577221651c77a0d78026a4f5a63dc56b365ed2a1503b457` | the same without the MCU flag (not for this unit's stick-free boot: no keys without a stick file) |
| `rootfs-nand-default/p2000-root-nand.sqsh` (default) | 80,166,912 | `edaf5d48b804f9322d55d479c5e41fc46f199fabd60fc26ef402a634d5ab94a9` | its squashfs |
| `rootfs/p2000-root.sqsh` (stick root, unchanged) | 135,065,600 | `d6c4ed38726943ad0cf26fa0d84ef30c4ca0151a97f9d6d2f87be2fe001cb0ea` | for `zImage-install*`, and the NAND kernels' fallback; has no `/usr/share/p2000-stock` and no MCU flag |

Installed on the unit today (`docs/KERNEL_612.md`, the L2 flash; not checked here): `zImage-install-nand-mcutx` `f8b3611e…`
(the build before the splash, same kernel id `f5577820…`) in mtd5 and `rootfs.img` `a854ba16…` in mtd6.
Superseded files of these ids: `zImage-install` `1f83c5b2…`, `435eadd8…`, `9ca5df1b…` and `3cae2f7d…`, `-mcutx`
`fd844d64…`, `21b9227e…`, `59ef7cfc…` and `436b4ee7…`, `zImage-install-nand` `08851700…`, `2571dca1…`, `bf02e12c…`, `8c8aaf48…` and `f78fc994…`,
`-nand-mcutx` `59d65691…` (an intermediate splash build, named in `research/knob-fix-build.md`), `f8b3611e…` (installed), `0c3e49cc…`, `b1c395ac…` and `dc21568e…`, `rootfs.img` `da80772f…` and `2a6832cd…`,
`p2000-root-nand.sqsh` `5637618e…` and `9a04df08…` (the trimmed root tested from the stick on
2026-12-06). They differ from the new ones only in the points above.

## What goes on the stick

- **`install-root`** (our root into mtd6, the stick-free step;
  `make-stick.sh --allow-rootfs install-root VOL zImage-install-nand-mcutx rootfs.img`):
  `zImage` = `zImage-install-nand-mcutx` (`94d6cd1d…`), `rootfs.img` (`a854ba16…`, MCU_READY=1), `update` =
  `kernel\r\nfilesystem\r\n` (20 bytes, written by the script), optionally an empty
  `p2000-diag.on` for the first boot. Nothing else is needed: the modules, the settings and the
  stock files come from the root image. No `p2000-carry.cpio`, no `p2000-nand-root.off`.
- **`recovery-root`** (back to today's system): stock `zImage` `04dc369f…`, the r10 `rootfs.img`
  `54ba3d1c…` (102,367,232 bytes), `msn_factory_configs/` (3 files), the same 20-byte `update`.
- **Boot logo** (`logo`, `research/boot-branding.md`): `bootlogo` (`branding/bootlogo.jpg`,
  9,921 bytes, `c037df81…`) + `update` = `bootlogo\r\n` (10 bytes); `logo-stock` writes the
  vendor's JPEG cut from an mtd8 dump (15,155 bytes, `3220d3cc…`). Independent of the kernel.
- **Kernel only** (`install`): `zImage` + `update` = `kernel`. With the stock root still in mtd6
  the modules come from the stick (`p2000-modules-nand.sqsh` `1e29b4dc…`, under that name or as
  `p2000-modules.sqsh`) and the root from `p2000-root.sqsh` or the trimmed
  `p2000-root-nand.sqsh` copied as `p2000-root.sqsh`. `recovery`: the stock kernel only.

What goes with what:

- `zImage-install` or `-mcutx`: the stick needs `p2000-root.sqsh` and this build's
  `p2000-modules.sqsh` (`094d546d…`). `make-stick.sh` gate 4 checks this through the DTB's
  `p2000,modules-sha256`.
- `zImage-install-nand` or `-nand-mcutx`: our `rootfs.img` in mtd6 (`install-root`), or the
  stick fallback (`p2000-root.sqsh` plus `p2000-modules-nand.sqsh`, or the trimmed root, which
  carries the modules). The cold-start carry reads the stock root while mtd6 holds it and our
  root's `/usr/share/p2000-stock/` otherwise (so with the old full stick root and our root in
  mtd6 forced off with `p2000-nand-root.off`, there is no Wi-Fi or SSH unless
  `p2000-carry.cpio` is on the stick).
- A kernel only loads modules whose directory name, `p2000-kernel-id` and four `SHA256SUMS` match
  its own. Any rebuild that changes the id needs a new modules image and a new `rootfs.img`;
  `make-stick.sh install-root` refuses a `rootfs.img` without the zImage's id.

## The stage 1 kernel rehearsed on the unit

The kernel rehearsed on the unit on 2026-12-06 by kboot (`REHEARSAL.md`, commit f0b2287) was
`zImage-install` **`eeb5286a45198d534e508e9e9810a5b1e95060c7a7c75d343571f251d13610b3`**, with
`p2000-modules.sqsh` `a75c05a8…` and `-mcutx` `b780debd…`. All three are kept in
`kernel-boot/build/k612/install-stage1/` (not touched).

What differs between it and the new default `zImage-install` `3cae2f7d…`. Checked by unpacking
both zImages (xz → Image, initramfs cpio, appended DTB) and both module images:

1. **Kernel code**: only the transmit gate patch in `drivers/tty/serial/amba-pl011.c`. The
   configuration inputs are unchanged since commit 0629ccc: `config.fragment`, `src/`, the
   install and spike DTS, `initramfs/`. The NAND symbols are invisible without MTD. On this
   kernel's default device tree the MCU port has `p2000,rx-only` and no `p2000,tx-gate`, so
   `pl011_tx_room()` is 0 and transmit data is discarded exactly as patch 0002 did. There is no
   gate attribute, and the boot log line is the same "receive-only" one.
2. **Initramfs**: exactly two files differ.
   - `/bin/p2000-autostart`: the exit-3 message now reads "port cannot transmit: receive-only or
     no transmit gate in the device tree"; exit 4 is new ("gate reports a wrong byte count"); the
     header comment is updated.
   - `/etc/p2000-kernel-id`, which follows from item 3.
3. **Module image**: only `bin/p2000-mcu-ready` (the gate-aware tool) and `p2000-kernel-id`
   differ. All `.ko` files, the firmware and hostapd are byte-identical. On a port without a
   gate the tool still refuses with exit 3, as stage 1 did.
4. **Device tree**: only `p2000,zimage-sha256` and `p2000,modules-sha256` differ (the hashes of
   the new files).

So on the default kernel nothing changes at the MCU wire, and the only behaviour change is the
autostart's wording.
