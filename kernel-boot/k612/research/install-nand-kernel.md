# The install kernel with its root in NAND: zImage-install-nand

Date 2026-12-06. Built and checked offline; **nothing here has run on the unit, and nothing was
written to any NAND.** Labels: **[V]** verified in a file, build or test (path:line or command),
**[I]** inference, **[U]** unknown until the unit shows it. Kernel source lines are 6.12.118
(`p2000-k612-src`, `linux-6.12.118/`).

Stage 2 of the install (`research/nand-rootfs-plan.md`): a variant of `zImage-install`
(`research/install-kernel-size.md`) that boots with no stick, its root file system a squashfs in
a static UBI volume in mtd6, read through `ubiblock`, everything read-only. The root image is
the sibling's work (`research/nand-root-image.md`, `kernel-boot/k612/rootfs-nand/`); both sides
use the same names (section 5).

## 1. Result

**Superseded hashes:** the current artifacts, which include the MCU transmit gate, are listed in
`install/ARTIFACTS.md` (`zImage-install-nand` `a5fab5fb…`, kernel id `ca60fc59…`). The tables below
record the builds of this stage.

`NAND=1 MCU_TX=1 rtk proxy sh kernel-boot/k612/install/build.sh` (output
`kernel-boot/build/k612/install/nand/`, ignored). Two sets, because another session edited
`tools/p2000-mcu-ready.c` and its test (uncommitted, 15:56) while this work ran; the tool's binary
is in the modules image and in the kernel id, so every install image changes with it:

| File | with committed `tools/` (build 3) | with the edited `tools/` (builds 4 and 5, current output) |
| --- | --- | --- |
| `zImage-install-nand` | 3,676,383 B, `19f284b93589e27e30ea598bd95b4148fa06b6dcc735350ab421779ecb145d3f` | **3,676,471 B** (limit 4,063,232 = 0x3E0000, **386,761 to spare**), **`e8c53971b7cb018b95d5efccfa62a32dd87597c4a6ed07c40bceaace47c5f6c3`** |
| `zImage-install-nand-mcutx` | 3,676,369 B, `438764ec…48f78` | 3,676,457 B, `1567614dd85bf4d746e787de0beb1fe95481b5315ef6ffec5ff9e8b5dc8b7862` |
| `p2000-modules-nand.sqsh` (stick fallback) | 2,072,576 B, `02e63c3a…8b5d` | `7d9070a833a89fcd73adf993a386c4d0b8245d21f4a46fd0a6c5ca12652402f8` |
| `p2000-kmod-nand.tar` (for the root image) | 3,522,560 B, `85cd5b99…76526` | `7f8ecd5557e2584b6e50c5427a60a976080e79edfe7ae0b8859db2b6c06ffa54` |
| kernel id | `f820f4c0…c9ff` | `ca60fc59c094a45fcc41b5dd1e65ab352f7f52d6a20902f5b47cfbc39efbbe7f` |

- `nand/verify.txt`: **VERIFIED, 359 checks, 0 failed** [V]. Default `verify.txt` VERIFIED, 271.
- **The other artifacts are unchanged by this work** [V, builds 1-3 of 2026-12-06 with all of
  this variant's changes, 2 and 3 after the NAND run had added the driver, its Kconfig symbol
  and Makefile line to the shared scratch tree, `tools/` as committed]:
  `zImage-install eeb5286a…`, `zImage-install-mcutx b780debd…`, `p2000-modules.sqsh a75c05a8…`,
  `zImage-spike b3d597c3…` (build.sh prints it), perf `zImage-spike-perf 98cd42c7…`,
  `-i2cgpio2 f83fbdcf…`, `-pmu 9f7e6138…` (not rebuilt; their source volumes are only read).
  Without `NAND=1` `build.sh` does exactly what it did before. With the other session's edited
  `tools/p2000-mcu-ready.c` the default outputs become `zImage-install 18169b2d…` (3,592,491 B),
  `-mcutx 9c885ff5…`, `p2000-modules.sqsh 094d546d…`: that change is theirs (none of the files
  of this work is read by the default path differently; diff of `inner.sh` and `verify.sh` is
  the variable substitution and the `VARIANT=nand` blocks only).
- Reproducibility of the NAND outputs: section 6.
- Size (build 3): +83,948 bytes over `zImage-install`. Kernel part (piggy_data 3,558,040 → 3,641,724,
  +83,684) = MTD core, raw NAND core with its ID tables and software Hamming ECC, the driver,
  UBI with ubiblock; initramfs +6,382 bytes gzip (nand-root.sh, the NAND autostart,
  p2000-state); DTB +260 (node, longer bootargs, id) [V `nand/verify.txt` "sizes"].

## 2. Design

### 2.1 Built in, not initramfs modules [V config, I for timing]

| | built in (chosen) | modules in the initramfs |
| --- | --- | --- |
| zImage bytes | +83,684 kernel | about the same compressed code, plus module metadata and symbol tables (larger) [I] |
| when UBI attaches | `late_initcall` (`ubi/build.c:1330`), before init; init finds `/dev/ubiblock0_0` ready | init would have to insmod 4-6 modules first, then attach (no `ubiattach` in our BusyBox [V `busybox --list`]) |
| parameters | forced command line (`nand.fragment`) | insmod arguments |
| failure | UBI built in: a failed attach does not stop the boot (`ubi/build.c:1295-1315`, the `ubi_is_module()` comment) | same, by init |

Modules on the NAND root are impossible (chicken and egg) and modules on a stick defeat the
purpose. Squashfs zstd, lz4, xz, zlib were already built in (install config) [V].

### 2.2 What is new in the variant

- `install/nand.fragment`: `LOCALVERSION -install-nand` (vermagic `6.12.118-install-nand`, so
  no module of another kernel loads), `MTD=y`, `MTD_RAW_NAND=y`, `MTD_NAND_ARK_RO=y`,
  `MTD_UBI=y`, `MTD_UBI_BLOCK=y`; off: `MTD_UBI_FASTMAP`, `GLUEBI`, `UBIFS_FS`, `MTD_BLOCK`,
  `MTD_CMDLINE_PARTS`, `MTD_OF_PARTS`, `MTD_PARTITIONED_MASTER`, `MTD_OOPS`, `MTD_PSTORE`,
  `NANDSIM`. **Parameters** (one place; init reads the volume name back from `/proc/cmdline`):
  the install command line plus `ark_nand_ro.register_mtd=1 ubi.mtd=rootfs ubi.block=0,rootfs`.
  The config diff against `zImage-install` is exactly these lines plus `INITRAMFS_SOURCE` and
  the MTD helper symbols they select [V `diff config nand/config`].
- `kernel-boot/k612/nand/ark_nand_ro.c` copied unchanged into `drivers/mtd/nand/raw/`, a new
  symbol `MTD_NAND_ARK_RO` (depends on `MTD_RAW_NAND`, so invisible in every build without
  MTD), `-Werror`, W=1 log empty; verify compares the built file with `nand/` byte for byte [V].
  Defaults as proven on the unit (`rb_poll=0`, `init_regs=0`, 65 µs). Bound through the device
  tree node of `nand/ark-nand-ro.dtsi` (no `nodt`).
- `install/ark1668-p2000-install-nand.dts` (and `-nand-mcutx.dts`): the install trees plus the
  node; `/chosen/bootargs` is set from the configuration at build time.
- `install/inner.sh` `VARIANT=nand`: own tree `/src/out-nand` (copied once from the spike's
  build tree), output `/out/nand`, `INITRAMFS_SOURCE` pointed at its own list (the spike's
  configuration names `/src/out-spike/initramfs.list`: the first NAND build silently got the
  install initramfs; verify now checks it) [V].
- init: `initramfs/init` + `install/init.patch` + `install/init-nand.patch` (renames the install
  `root_up` to `stick_root_up` without touching its body, sources `/lib/p2000/nand-root.sh`,
  calls `nand_boot` before the main loop and `nand_tick` in it).
- `/bin/p2000-autostart` = `install/p2000-autostart-nand` on top of the install autostart
  (`/lib/p2000/p2000-autostart-install.sh`); `/bin/p2000-state`.

### 2.3 Boot sequence [V source and harness; timing U]

1. Kernel: `ark_nand_ro` probes (device_initcall), scans the chip, registers the 13 read-only
   partitions (mtd6 = `rootfs`); UBI attaches mtd6 at late_initcall, read-only because the
   partition is not writeable; `ubi.block=0,rootfs` makes `/dev/ubiblock0_N` when the volume
   appears (`ubi/block.c:604-611`, the 6.5+ notifier, so it also works for the late attach).
2. init (`nand-root.sh`): if a USB mass-storage interface (class 08) is visible within 1 s, it
   waits up to 15 s for init's own stick mount, so that `p2000-nand-root.off`,
   `p2000-autostart.off`, `p2000-openmmi.conf`, `p2000-state.tar` and the carry archive apply
   from the start; otherwise (the normal no-stick case) it goes on at once.
3. `root_up`: (1) a root already in use: nothing; (2) `p2000-nand-root.off` on a mounted stick:
   stick root (development); (3) **NAND root**, tried once per boot; (4) **the stick root
   exactly as the install kernel** (`stick_root_up`, body unchanged, verified by text compare).
4. NAND checks before anything is mounted, each with its own reason on the screen: MTD
   `rootfs` exists and its sysfs `flags` lack `MTD_WRITEABLE` (0x400); `ubi0` is on that MTD;
   `ubi0/ro_mode` = 1; a volume with the command line's name; `type` static; `upd_marker` 0;
   `corrupted` 0; the ubiblock node exists; the first 4 bytes are `hsqs`; `corrupted` still 0
   after that first open (the CRC check of a volume without skip-check runs there,
   `kapi.c:193-206`). Then `mount -t squashfs -o ro` at `/r/ro`, `/etc/p2000-root` must exist
   (else unmounted again), and the same 48 MiB tmpfs overlay, `/dev`, `/dev/pts`, `/proc`, `/sys`,
   `/run`, `/tmp`, `/dev/shm` as the stick root.
5. Banner: `==== OpenP2000 root: NAND (UBI volume rootfs on mtd6, read-only) ====` or
   `==== OpenP2000 root: USB stick p2000-root.sqsh (NAND root not used: <reason>) ====`, also in
   `/run/p2000-root.src` and the autostart status (`root ...`). With neither root, the install
   banner names the NAND reason too and asks for the stick.
6. The stick, whenever it comes: diagnostics (`p2000-diag/runN/`), `update` hygiene, carry archive,
   exactly as stage 1. A stick that arrives after the NAND root is in use changes nothing else
   (no second autostart).

### 2.4 Modules and the build-id check

The NAND autostart attaches the first source that has **this kernel's id and all four groups'
SHA256SUMS** (same rule as stage 1), bind-mounted at `/run/p2000-modules` (so `hostapd-wait`
and the firmware path work unchanged):

1. `usr/lib/p2000-kmod/<id>/` in the mounted root (`/r/ro`, NAND or stick image);
2. the stick's `p2000-modules-nand.sqsh`, then `p2000-modules.sqsh`.

A source of another build is unmounted and reported (`modules failed (root: …; … built for
another kernel: id bt …)`); nothing of it is loaded [V harness]. The root image can carry the
trees of several kernels side by side (one directory per id).

### 2.5 Writable state; persistence; settings

- Everything writable is RAM, as on the stick root: tmpfs upper of the overlay (BlueZ,
  WirePlumber, LIVI's `config.json`, written at each boot from settings + carry), `/run`, `/tmp`,
  `/dev/shm` [V same commands, harness].
- **Persistence, optional, stick only**: `p2000-state.tar` in the stick's top directory is
  restored into the overlay before the autostart when the stick is mounted by then. Refused whole
  if over 4 MiB, unreadable, any entry not a directory/regular file, any name outside
  `var/lib/bluetooth`, `root/.local/state/wireplumber`, or with `..` [V harness]. Written only on
  request with `p2000-state save` (read-only stick opened for the write and closed again, as the
  `update` hygiene does). It holds Bluetooth link keys: removable-media sensitivity is the user's
  choice; never carry material, SSH keys or LIVI's config (it holds the AP passphrase).
- Settings: the stick's `p2000-openmmi.conf`, else the root image's `/etc/p2000-openmmi.conf`,
  else defaults [V harness]. The UI's `CP_UI`/`CP_INPUT` are read when the autostart starts.

## 3. The read-only guarantee

Three independent layers; each alone stops every write [V by reading the cited lines]:

1. **Driver** (`nand/ark_nand_ro.c`): no program/erase/mark-bad code; the command latch sends only
   READ0/READSTART/RNDOUT/RNDOUTSTART/READID/STATUS/PARAM/GET FEATURES/RESET (`:158-174`,
   refusals counted `:206-208`); data-out hooks are stubs (`:295-303`, `:537-547`, wired at
   `:607-610`, `:814-815`); `_erase` replaced by a stub returning EROFS (`:775-778`, `:835`),
   `_write_oob`, `_panic_write`, `_block_markbad`, `_lock`, `_unlock` removed (`:836-840`);
   `MTD_WRITEABLE` cleared on the master (`:834`) and masked on all 13 partitions (`:755-772`),
   the probe fails if any partition is writeable (`:783-801`, `:847-851`); RAM-only bad-block table
   (`:591-594`).
2. **MTD core**: a partition's flags are the parent's minus `mask_flags` (`mtdpart.c:68`);
   `mtd_erase`, `mtd_panic_write`, `mtd_write_oob` (and so `mtd_write`), `mtd_block_markbad`,
   `mtd_writev` return EROFS without `MTD_WRITEABLE` (`mtdcore.c:1405`, `:1573`, `:1765`,
   `:2357`, `:2426`). `/dev/mtdN` (always in the core, `drivers/mtd/Makefile:8`) goes through these.
3. **UBI**: `io_init` sets `ro_mode` when the MTD is not writeable (`ubi/build.c:754-757`), before
   the scan (`io_init` `:989`, `ubi_attach` `:1004`). In `ro_mode`: every write, erase and
   mark-bad primitive returns EROFS (`ubi/io.c:248`, `:327`, `:547`, `:623`); EBA writes, unmaps
   and atomic changes (layout-volume/vtbl updates, renames) return EROFS (`ubi/eba.c:452`,
   `:1020`, `:1124`, `:1202`); volume create/remove/resize (`ubi/vmt.c:172`, `:371`, `:455`) and
   updates (`ubi/upd.c:273`, `:388`); auto-resize is skipped (`ubi/build.c:786`).
   **Wear-levelling, scrubbing, erasing blank PEBs**: the attach and bit-flip paths only *queue*
   work (`ubi/wl.c:556-567` `__schedule_ubi_work`, `erase_aeb(…, false)` `:1832`, scrub
   `:1374-1435` → `ensure_wear_leveling`), and the background thread never runs work while
   `ro_mode` is set (`ubi/wl.c:1689`). A synchronous flush (`ubi_wl_flush`, only from volume
   ioctls/fsync nobody issues here) would still end in the io.c guards. Fastmap is compiled out
   (it would write on attach/detach); `fastmap.c:1497` also refuses in `ro_mode`.
   `ubiblock` refuses write opens (`ubi/block.c:249-251`), opens volumes `UBI_READONLY`
   (`:253`) and serves only `REQ_OP_READ` (`:306-311`).

**UBI does try to write in one case**: a partition with no UBI at all (erased, e.g. after an
interrupted `filesystem` flash). Attach then wants to format it and calls `ubi_io_sync_erase`, which
refuses in `ro_mode` (`io.c:547`); attach fails, init falls back to the stick [V nandsim, 1,696
refused erases, 0 performed]. Blank PEBs next to a valid image are only queued for erasure (0
refused attempts in every other nandsim boot).

Belt and braces: init refuses the NAND root unless sysfs shows the MTD not writeable and
`ro_mode=1`; the initramfs BusyBox has no MTD/UBI writing applet (only `ubirename`, which ends in
`eba.c:1202`) [V verify]. Nothing in the install changes needs a write: there is no case where
UBI "could try to write" and succeed, so nothing extra had to be blocked.

## 4. Remaining risks of reading only [I]

- Blank PEBs after the image (U-Boot writes only the image; the rest is blank) are put on the
  erase list at attach and stay there: harmless while read-only (queued, never run).
- Bit flips accumulate; UBI cannot scrub them away until write support (`nand-rootfs-plan.md` §6).
  BCH corrects 7 bits per 1024 bytes; a scrub request is only logged ("schedule PEB … for
  scrubbing"). Init does not count them; `ark_nand_ro` status in debugfs does.
- U-Boot's `NAND_CR` after a cold start may differ from stock Linux's (`cold-boot-contract.md` §2
  row "NAND controller"); the driver keeps it (`init_regs=0`) and warns if it differs. If reads
  then fail, the NAND root is refused and the stick root is used [U].

## 5. Requirements for the root image (for `rootfs-nand/`)

Agreed with `research/nand-root-image.md` §6 (read 2026-12-06: same names, skip-check, zstd).

```
Partition     mtd6 "rootfs", 848 PEBs; ubinize -p 131072 -m 2048 -s 2048 -O 2048 (LEB 126976)
UBI           one volume: vol_id 0, vol_name rootfs (= ubi.block=0,rootfs in install/nand.fragment;
              change both together), vol_type=static, vol_flags=skip-check, NO autoresize,
              no fastmap. Without skip-check every boot reads and CRCs the whole volume at the
              first open (kapi.c:193-206): about 75 MB at an unmeasured NAND speed (8-50 s) [I].
squashfs      zstd (default) or lz4/xz/gzip (all built in); block size <= 1 MiB; first bytes "hsqs"
Must contain  /etc/p2000-root (one line; init and the autostart require it)
              /dev /proc /sys /run /tmp (mount points; /dev/shm is created in the overlay)
              usr/lib/p2000-kmod/<kernel id>/ for EVERY kernel meant to run on this root:
                 = install/build.sh NAND=1 output nand/p2000-kmod-nand.tar, extracted at /
                 (contents = p2000-modules-nand.sqsh: p2000-kernel-id, bt/ i2c/ audio/ media/
                 with load-order.txt + SHA256SUMS + .ko, firmware/rtl_bt/, bin/hostapd,
                 bin/p2000-mcu-ready). The directory name, the p2000-kernel-id inside and the
                 four SHA256SUMS must equal the kernel's; otherwise its modules are refused.
                 The id is per build: nand/p2000-kernel-id (now ca60fc59…, section 1). The
                 root image built before this kernel carries only the install kernel's id
                 44cd6ac9…: rerun rootfs-nand/build.sh now that p2000-kmod-nand.tar exists,
                 and again after every kernel rebuild that changes the id.
Optional      /etc/p2000-openmmi.conf (defaults, no secrets)
Never         carry material, SSH keys/credentials, seeds, LIVI config.json, Bluetooth bonds
```

Any kernel rebuild that changes the configuration, a module, the BT firmware, hostapd or
`p2000-mcu-ready` changes the id: the root image needs the new tree (or the stick its
`p2000-modules-nand.sqsh`) [V id formula, `install/inner.sh`].

## 6. Tests

- `install/verify.sh` with `VARIANT=nand` (run by `build.sh NAND=1`): 359 checks [V]. NAND-only:
  config on/off lists, symbols (`ark_nfc_probe`, `ark_mtd_erase_refused`, `ubiblock_create`,
  `ubi_attach_mtd_dev`, `ubi_init_attach`; no `ubifs_fill_super`), driver source identity, W=1,
  DT node (compatible, 4 KiB, no child, no `nand-on-flash-bbt`), `p2000,kernel-id`, bootargs =
  forced line, initramfs files (init = three-way patch, autostart, nand-root, p2000-state), no
  writing BusyBox applet, the kmod tar = exactly the modules image under `usr/lib/p2000-kmod/<id>/`.
- `install/nand-test.sh` (offline harness, fake sysfs/ubiblock/stick, stubbed mounts): 37 checks
  [V], including every refusal reason with a clean fallback to the stick root (stock UBIFS
  dynamic volume, writeable MTD, UBI not read-only, missing LEBs, interrupted update, no UBI,
  UBI on another MTD, no driver, other volume name, not squashfs, no ubiblock node, mount
  failure, image without marker → unmounted), the banner without any root, the stick wait (with
  `p2000-nand-root.off`, with a normal stick, with storage that never mounts: NAND after 15 s),
  a late stick, state restore and its refusals, the autostart's module sources and id refusal,
  settings order, `p2000-state save` and the round trip. The stage-1 harnesses still pass
  (`init-test.sh` 16, `autostart-test.sh` 36).
- `install/nandsim-test.sh` (QEMU `virt`, Cortex-A15, a 6.12.118 test kernel with nandsim): see
  section 6.1.
- Reproducibility: section 6.2.

### 6.1 nandsim under QEMU

`rtk proxy sh kernel-boot/k612/install/nandsim-test.sh` (2026-12-06, about 15 min; results
`kernel-boot/build/k612/install/nandsim/results.txt`, logs `boot-*.log`) [V]. Test kernel: the same
6.12.118 sources, `allnoconfig` + qemu `virt` + MTD, cmdline partitions, nandsim, UBI (module),
ubiblock, squashfs zstd/lz4/xz, overlayfs; no fastmap. nandsim with ID `01 f1 80 1d` (128 MiB,
2048+64, 128 KiB), the driver's 13 partitions all `ro` (sysfs flags `0x0`) plus a writable alias of
the rootfs range through which the image is written with `dd` (U-Boot's role). Then `insmod ubi.ko
mtd=rootfs,2048 block=0,rootfs` and **the real `nand-root.sh` `nand_root_up`**. Payload: a 6 MiB
random file plus `/etc/p2000-root`, squashfs 128 KiB blocks, `ubinize` 2.1.4 with the unit's
geometry. Eight boots:

| Image | UBI attach | init's decision |
| --- | --- | --- |
| zstd, static, skip-check | read-only ("MTD device 7 is write-protected"), `ro_mode 1`, `ubiblock0_0` created | **NAND root**; file hash ok; `/dev/ubiblock0_0` = the squashfs byte for byte |
| lz4, static, skip-check | same | **NAND root**, same checks |
| zstd, static, no skip-check | same (CRC check at first open passes) | **NAND root** |
| stock-like: UBIFS in a dynamic volume `rootfs` | read-only | refused: `volume rootfs is dynamic, not static (stock UBIFS?)` |
| last PEB of the volume dropped | read-only | refused: `corrupted (missing LEBs)` |
| one data byte flipped, no skip-check | read-only | refused: `corrupted (CRC)` (the check at first open) |
| one data byte flipped, **skip-check** | read-only | NAND root mounted; the file hash and the block-device hash **differ** (not detected by UBI: the cost of skip-check) |
| erased partition (no UBI) | **UBI tries to write** (empty flash: it would format), refused 1,696 times with `ubi_io_sync_erase: read-only mode` (`io.c:547`); attach fails | refused: `UBI did not attach the rootfs partition` |

In every boot: all **848 PEBs of the rootfs partition hash the same before the attach and after
the detach**, nandsim reports **0 erases** in total, and writing the ubiblock device, writing
`/dev/mtd7` and `ubirename` all fail; the overlay on top is writable (RAM). The numbering is
mtd7/mtd14 there because the test kernel exposes the master MTD as mtd0 (needed for nandsim's
erase counters); the unit's driver registers no master, so rootfs is mtd6. Hashing the whole
partition took 4.2-4.5 s under QEMU, the attach 7 ms (nandsim is RAM; the unit's NAND is not).

Differences to the unit [I]: nandsim allows sub-page writes, so the test passes the VID offset
2048 (the ARK driver's `NAND_NO_SUBPAGE_WRITE` gives 2048 by itself, as the module run on the unit
showed); software Hamming ECC instead of the ARK BCH; UBI as a module (same attach and ubiblock
code and parameters, `ubi.mtd`/`ubi.block` as module arguments); the ARK driver is not exercised.
`rootfs-nand/nandsim-test.sh` (sibling) boots the real 82 MB root image the same way.

### 6.2 Reproducibility

Builds 4 and 5 (same tree, `tools/` hashed before and after build 5: unchanged) gave identical
hashes for all eight outputs (default and NAND) [V]. Builds 1-3 gave the default hashes of
section 1 each time.

## 7. Rehearsal on the unit without flashing anything

Possible now, with the stock root still in mtd6 (needs the user's go-ahead; nothing is written):
kboot jump of `zImage-install-nand` exactly as `install/REHEARSAL.md` does for `zImage-install`
(`K612_OUT=kernel-boot/build/k612/install/nand K612_IMAGE=zImage-install-nand`), the stick
prepared as for stage 1 (`p2000-root.sqsh`, `p2000-modules-nand.sqsh` — copy it under that name
or as `p2000-modules.sqsh`, both are tried —, optionally `p2000-diag.on`).

Expected [I from the source and the harness; the attach itself is proven by the hand-loaded
module run of 2026-11-25]:

1. `ark_nand_ro`: READID `01 f1 80 1d`, "read-only MTD ark1680-nand", 0 bad blocks, no
   `NAND_CR` warning (stock Linux left `0x006fffff`).
2. `UBI: MTD device 6 is write-protected, attach in read-only mode`, 848 PEBs, one volume
   `rootfs`; `ubiblock0_0` created on the **stock dynamic UBIFS volume** (ubiblock accepts
   dynamic volumes). The block device is never opened by init.
3. init: `NAND root not used: volume rootfs is dynamic, not static (stock UBIFS?)`, then the stick
   root exactly as stage 1; banner `USB stick p2000-root.sqsh (NAND root not used: …)`; modules
   from the stick (the stick root has no `usr/lib/p2000-kmod/<id>`); everything else as stage 1.
4. To read back (diag files on the stick, or SSH with a carry archive): `/run/p2000-root.src`,
   `/run/p2000-autostart.status` (`root …`, `modules from p2000-modules-nand.sqsh …`), `dmesg`
   timestamps from the driver probe to the end of the UBI attach (**the attach time, the first
   NAND boot-time number**), `/sys/kernel/debug/ark_nand_ro/status` (`blocked_cmds 0`,
   `timeouts 0`), `/sys/class/ubi/ubi0/ro_mode` = 1. A read-throughput measurement such as
   `time dd if=/dev/ubiblock0_0 of=/dev/null bs=128k count=400` would open the stock volume
   read-only through ubiblock (dynamic: no CRC check) and is also write-free [I].

A full NAND-root boot cannot be rehearsed without writing mtd6 (no other partition holds 80 MB).

## 8. Stick tool: the `filesystem` mode, described only (refused by default, NOT implemented)

`install/make-stick.sh` and `README-stick.md` are unchanged: the script still refuses
`filesystem` and every other token. What a separate mode would have to be, when the user decides:

- Name `rootfs` (`make-stick.sh rootfs /Volumes/STICK rootfs.img`), refused unless an explicit
  `--destroy-stock-root` flag is given *and* a rehearsed full recovery stick exists (the stock
  `rootfs.img`, 100,925,440 bytes, plus the stock `zImage`, tokens `filesystem` + `kernel`,
  practised from a cold start first, `nand-rootfs-plan.md` §6 step 4).
- Writes `update` = `filesystem` only (no `kernel` in the same run, so a bad root can be tested
  with the already-installed kernel and recovered by a second stick) and `rootfs.img` = the
  sibling's UBI image; checks: size ≤ 848 PEBs minus reserve, a UBI EC header in PEB 0, the
  `check-ubi.py` result, the image's squashfs hash against the build's SHA256SUMS.
- The kernel's `update` hygiene renames only a kernel-only `update`; a `filesystem` token would
  be re-flashed at every cold start until removed: the mode must say so, and the NAND kernel
  would need a matching rule (the root's `/etc/p2000-root-nand` hash vs the stick's image) before
  this is usable [I].
- `make-stick.sh install` with `zImage-install-nand` today still requires a `p2000-modules.sqsh`
  of the same build (gate 4): give it `p2000-modules-nand.sqsh` renamed; the NAND autostart
  accepts either name. A later change could drop gate 4 for the NAND kernel.

## 9. Not verified

- Anything on the unit [U]: the driver built in and probing from the device tree (proven only as
  a module with `nodt=1`), the cold U-Boot controller state, the attach and boot time, NAND read
  throughput, squashfs-over-ubiblock speed against the stick, page-cache behaviour with 174 MiB.
- A boot from a real NAND root image (needs the `filesystem` flash, section 8).
- The stick-wait timing (1 s grace, 15 s wait) against real USB enumeration [U].
- The MCU ready frame on a NAND-only boot: still only with `p2000-mcu-ready.enable` on a stick;
  without a stick no keys after a cold start (stage-1 limitation, user decision).
- No Wi-Fi/SSH on a NAND-only cold start: the carry archive still comes only from kboot or a
  stick (`install-kernel-size.md` §7).

## 10. Commands

```
NAND=1 MCU_TX=1 rtk proxy sh kernel-boot/k612/install/build.sh   # both variants + verify
rtk proxy sh kernel-boot/k612/install/nandsim-test.sh            # QEMU + nandsim, about 15 min
sh kernel-boot/k612/install/nand-test.sh kernel-boot/k612        # harness (Linux: run in the build image)
```
