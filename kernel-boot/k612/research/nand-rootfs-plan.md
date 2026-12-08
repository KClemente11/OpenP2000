# Plan: the 6.12 root file system in NAND instead of on the USB stick

> **Changed 2026-12-08.** This note records the design as built on its date. Since then the root image carries no vendor file and no vendor archive is a build input. `/usr/share/p2000-stock/` (the name is kept because installed kernels read it) holds the project's own files: Dropbear from `ssh/owner/build` and the access point files `rootfs-nand/ap/hostapd.conf` and `udhcpd.conf`, written for this hardware, with no passphrase. The access point passphrase is per unit: `/r/state/wifi/passphrase` in the flash state, else 16 characters from the kernel RNG saved there, never printed (optional private build input `AP_PASSPHRASE_FILE`). The UBI geometry is checked against constants recorded in `check-ubi.py` (`STOCK_GEOMETRY`); `STOCK_ZIP` is only an optional cross-check. Vendor packages come only from the user (`P2000_STOCK_ZIP`, `P2000_UNIT_ROOT_ZIP`), to restore or cross-check the user's own unit. Paths under `firmware/` below were removed from the repository. Current description: the headers of `rootfs-nand/build.sh`, `install/flash-carry.sh` and `install/make-stick.sh`.

Date: 2026-12-06. Offline desk work: nothing was sent to or written on the unit, no kernel or
rootfs build was run. Labels: **[V]** verified in a file (path:line), **[M]** measured in this
session (scratch only, details below), **[I]** inference, **[U]** unknown.

## 0. Short answer

- The stick root is a 135,065,600-byte squashfs (lz4, 64 KiB blocks); the NAND volume holds at
  most 836 LEBs x 126,976 B = **106.15 MB (101.2 MiB)**. It does not fit as built [V][M].
- With a trimmed tree and zstd or xz the same content is **about 70-82 MB (66-78 MiB)**: it fits
  with 20-30 MiB to spare for a persistent-state volume [M, trims untested on the unit].
- Recommended form: **squashfs (zstd level 19, 128 KiB blocks) in a static UBI volume read
  through `ubiblock`**, under the existing RAM overlay. UBIFS is proven to mount read-only, but
  needs 25-30 % more space for this content [M].
- NAND root means **destroying the stock root file system** (same partition). That step needs
  its own full recovery stick (stock `rootfs.img`, `filesystem` token) before it is taken.

## 1. What is in the 129 MiB

Source: `kernel-boot/build/k612/rootfs/p2000-root.sqsh` (built 2026-11-24, sha256
`d6c4ed38...cb0ea` per `p2000-root.sqsh.sha256`), listed with `unsquashfs -ll` in a throwaway
container of the local image `p2000-k419:0.3`, input mounted read-only, scratch in
`/private/tmp/claude-501/p2000-nandplan` (deleted at the end). Sizes are **uncompressed**.

- Image: 135,065,600 B = 128.81 MiB, lz4 `-Xhc`, block 65,536, 10,655 inodes, 8,773 files; the
  uncompressed filesystem is 304.6 MiB, so lz4 keeps 42.3 % [V: `build/k612/rootfs/mksquashfs.log`;
  the build settings are `kernel-boot/k612/rootfs/build.sh:83-84`].
- Build time packages are Debian 13 armhf, trimmed by `trim.sh`; the GStreamer allow-list is in
  `build.sh:44-60` [V].

| Group (uncompressed) | MiB | What |
| --- | --- | --- |
| `/usr/lib` total | 176.5 | libraries and data, below |
| &nbsp;&nbsp;`/usr/lib/arm-linux-gnueabihf/perl` + `perl-base` + `libperl` | 19.7 + 3.4 + 2.9 | Perl runtime (from `perl-base`/dpkg/apt dependencies) |
| &nbsp;&nbsp;`gconv` | 18.4 | glibc charset converters |
| &nbsp;&nbsp;`/usr/lib/udev` | 22.5 | `hwdb.bin` 12.9 + `hwdb.d` text sources 8.9 |
| &nbsp;&nbsp;`gstreamer-1.0` | 6.2 | the kept plugins |
| &nbsp;&nbsp;`libgtk-3.so` | 5.9 | kept because one remaining plugin/tool still needs it [I] |
| &nbsp;&nbsp;`systemd`, `pipewire-0.3`, `spa-0.2`, `security` | 4.6, 3.9, 3.9, 3.3 | |
| &nbsp;&nbsp;`libopus`, `libcrypto`, `libvpx` (twice), `libffado`, `libunistring` | 3.2, 3.1, ~2.4, 1.7, 1.8 | |
| `/usr/bin` total | 43.2 | `perl`, `perl5.40.1` 2.9 each, `sqv` 2.5, `strace` 1.1, `bash` 0.8, `btmon` 0.8 |
| `/opt/openp2000` | 34.7 | `openp2000-ui` 18.7 (static), `livi-core` 8.9, `livi-helperd` 5.6, `livi-gst-host` 0.9, `openp2000-keys` 0.6 |
| `/usr/share` | 31.9 | `perl` 18.6, `mime` 6.4, `zoneinfo` 2.0, `iso-codes` 1.5, `xml` 1.5, `libmysofa` 1.1 |
| `/var/lib` | 9.3 | `dpkg/info` 8.2 |
| `/usr/sbin` | 7.5 | |
| other | ~4 | `/var/cache` 1.7, `/usr/libexec` 1.3, `/etc` |

Largest single files: `openp2000-ui` 18.7, `hwdb.bin` 12.9, `livi-core` 8.9, `libgtk-3` 5.9, `livi-helperd`
5.6, perl `charclass_invlists.h` 4.3, `20-pci-vendor-model.hwdb` 3.9, `libopus` 3.2, `libcrypto` 3.1,
`libsystemd-shared` 3.0, `20-OUI.hwdb` 2.9, `libperl` 2.9, `perl`/`perl5.40.1` 2.9, `sqv` 2.5, `libvpx` 2.4,
`freedesktop.org.xml` 2.4 [M]. Perl alone (files with "perl" in the path) is **51 MiB uncompressed**.

## 2. What could be cut or compressed harder

Experiment [M]: the extracted tree was re-compressed with `mksquashfs` 4.5 (image
`p2000-k419:0.3`) after cumulative deletions. This measures sizes only; nothing was started from
a trimmed tree, so every cut below is [I] until a boot passes.

| Tree | Deleted | Uncompressed | lz4hc 64K | zstd-19 128K | xz 256K |
| --- | --- | --- | --- | --- | --- |
| T0 as shipped | nothing | 323.1 MB | 136.3 MB | 103.3 MB | 89.4 MB |
| T1 | Perl (bin, libs, `/usr/share/perl*`), `dpkg/info`, apt tools and libs, `sqv`, `/var/cache`, `udev/hwdb.d` | 243.9 MB | 111.2 MB | 86.9 MB | 75.4 MB |
| T2 | T1 + `gconv` except UTF-16/32, ISO8859-1, UNICODE; `/usr/share/{mime,iso-codes,xml,bash-completion,common-licenses,libthai,libmysofa}` | 214.1 MB | 104.1 MB | 81.4 MB | 71.0 MB |
| T3 | T2 + `libgtk-3`, `libgdk-3`, `libvpx`, `libffado`, `udev/hwdb.bin` | 188.3 MB | 94.0 MB | 73.8 MB | 64.4 MB |

(The lz4 row for T0 is 0.9 % above the real image, 136,306,688 vs 135,065,600 B: ordering and
xattrs.) UBI payload limit: 106.15 MB.

Notes on the cuts [I]: Perl, apt/dpkg and the hwdb text sources are build-time/package-manager
files with no runtime user in this image, but dpkg metadata is what `packages.txt` was taken
from, so keep that list outside the image. `gconv` is needed only for non-UTF-8 charsets; the
shared-library trim in `trim.sh` already removed libraries nothing needs, so a second pass
(library users after each cut) belongs in the same script. `hwdb.bin` feeds udev's device
property database (only matters for udev rules that look up vendor names); a short custom one
could replace it. `openp2000-ui` (18.7 MiB) is the biggest single file: stripping or compressing it
was not measured [U].

Compression choice: lz4 was picked because refaults from the stick decompress a whole block and
xz cost 18 % of the CPU in a Siri capture (`research/squashfs-refault-cpu.md:9-14`) [V]. The
kernel already has `SQUASHFS_LZ4`, `ZSTD`, `XZ`, `ZLIB` (`inner.sh:299-302`) [V]. **Expected size**
for NAND: zstd-19/128K on T2 about **81 MB (77.6 MiB)**, on T3 about **74 MB (70.4 MiB)**, xz on
T3 about 64 MB (61 MiB); at a 64 KiB block zstd is about 3 % larger (the T0 measurement: 106.5 vs
103.3 MB) [M]. Zstd decompression speed on the Cortex-A5 is **not measured** [U]; it is the middle
choice recorded in `build.sh:81-82`.

Order of the budget for 836 LEBs (106.15 MB): T2/zstd uses about 641 LEBs (81.4 MB / 126,976),
T3/zstd about 582, leaving 195-254 LEBs (24-31 MB) for a state volume and slack [M, I].

## 3. UBIFS or squashfs on a static UBI volume

Both sit on UBI on mtd6. Kernel today: `CONFIG_MTD` is **off** in the spike and `verify.sh:26`
checks that; the read-only NAND driver and the UBI/UBIFS pieces are built as modules in a scratch
copy (`kernel-boot/k612/nand/README.md:26-37`) [V]. Proven on the unit: read-only MTD, UBI attach
("MTD device 6 is write-protected"), `mount -t ubifs -o ro` of the stock rootfs, 1,041 files
hashed (`docs/KERNEL_612.md:802-812`) [V]. Not yet run: any squashfs on `ubiblock` [U].

| | UBIFS (read-only) | squashfs on a static UBI volume via `ubiblock` |
| --- | --- | --- |
| Size for the T3 tree [M] | lzo 103.9 MB, zlib 93.8 MB, zstd 96.1 MB (`mkfs.ubifs` 2.1.4, `-m 2048 -e 126976 -c 836`) | zstd 73.8 MB, xz 64.4 MB |
| Fits the 106.15 MB limit | only after T3, with ~10 MB left; not T0-T2 | yes from T1 on, T0 only with xz (89.4 MB) |
| Compression unit | one 4 KiB page per node | 64-256 KiB block: better ratio, but a refault decompresses a whole block (the measured 18 % CPU problem) |
| Kernel needs | built-in `MTD`, `MTD_RAW_NAND`, `MTD_CMDLINE_PARTS` or DT partitions, `ark_nand` driver, `MTD_UBI`, `UBIFS_FS`, **crypto LZO or ZSTD built in** (first mount failed "cannot initialize compressor lzo" until the modules were added, `KERNEL_612.md:805-807`) | the same MTD/UBI pieces, plus `MTD_UBI_BLOCK` (needs `BLOCK`, on in the spike) and the squashfs decompressors already there; no UBIFS, no crypto compressors |
| Mount | `ubi.mtd=6` on the command line, then `mount -t ubifs -o ro ubi0:rootfs` (proven in module form) | `ubi.mtd=6 ubi.block=0,<volume>`, then `mount -t squashfs -o ro /dev/ubiblock0_0` in place of the loop mount at `initramfs/init:152-155` |
| Read-only quirks | a UBIFS that needs journal replay may not mount on a read-only UBI [U] (`nand-driver-port.md:348-349, 391`); an image from `mkfs.ubifs` is clean | static volume has no filesystem state; `ubiblock` on a write-protected UBI: [U] |
| Writable layer | RAM overlay as today (`init:156-158`) | same |
| Fit with existing tooling | stock-compat repack scripts exist but target the 3.4 format | new image path; verification must be written |

Recommendation: **squashfs-on-UBI**. Reason: size (a 25-30 % smaller image for the same files)
and the whole root already runs as squashfs under the overlay, so the only change in `init` is
the block device. UBIFS keeps one advantage worth testing if the zstd block refault cost turns
out high: it decompresses per page. If so, the middle option is smaller squashfs blocks
(64 KiB, +3 %).

## 4. Building a UBI image that matches the stock geometry

What the stock geometry is [V]:

- NAND 2048-byte pages, 64-byte OOB, 128 KiB blocks; mtd6 `rootfs` is 106 MiB at 0x05a0000
  (`nand-driver-port.md:108-131`).
- UBI on mtd6: 848 PEBs, LEB 126,976, min I/O 2048, VID header offset 2048, data offset 4096,
  8 PEBs reserved for bad blocks (UBI would like 20 and warns), one volume, 836 usable PEBs
  (848 - 2 layout - 1 wear-levelling - 1 atomic-update - 8) (`nand-driver-port.md:130, 175-177,
  524-526`).
- Stock `rootfs.img` is 100,925,440 B = 770 PEBs, volume table record 0 `rootfs`, dynamic, autoresize
  flag set (`nand-driver-port.md:175-177`).
- The stock repack rules (`docs/vendor-system/FIRMWARE.md:385-395`): free-space-fixup flag 0x04, raw root-inode
  owner 1000:1000 / mode 040777, volume-table CRCs, volume type and autoresize flag, source
  page/erase geometry, LEB count from payload size within the partition, re-extraction check.
  They were enforced for UBIFS by the retired stock-firmware tools
  (`scripts/rootfs_media.py`, `ssh/persistent/build_rootfs.py`; removed from the repository).

What carries over to a squashfs static volume [I]:

- **Keep**: PEB 131,072, min I/O 2048, sub-page 2048, **VID header offset 2048**, so data offset
  4096 and LEB 126,976 (UBI reads these from the EC headers, a mismatch would not attach); image
  size a multiple of 131,072 and at most 848 PEBs (the check at `build_rootfs.py:258`); both
  volume-table copies with valid CRCs (`ubinize` writes them; verify with `rootfs_media.py`'s
  CRC code or a UBI attach in 6.12, which already attaches this partition read-only).
- **Does not apply**: free-space fixup, root-inode metadata, UBIFS superblock fields; those
  belong to a UBIFS the 3.4 kernel mounts. A `static` volume has no autoresize flag; set
  `vol_size` to the squashfs size rounded up in LEBs, `vol_type=static`, `vol_id=0`, a new name
  (it is never looked up by the stock kernel).
- Tooling: `ubinize` and `mkfs.ubifs` 2.1.4 exist in the local image `p2000-rootfs-tools:0.1`
  [V: `mkfs.ubifs --version`, run this session]. Derive the exact `-p -m -s -O` numbers from
  `ubireader_utils_info` on the stock `rootfs.img` as `build_rootfs.py:226-238` does, and check
  them against the line above. A new checker must: parse both volume tables, extract the
  volume with `ubireader`, confirm the squashfs hash, and refuse any geometry difference.
- **Writing**: the `filesystem` token loads `rootfs.img` with `fatload` to 0x4000000, runs
  `nand scrub` over the whole partition and `nand write` of the file size, with no size check
  against the partition (`uboot-recovery.md:61, 68-72`) [V]. So the 6.12 image can be delivered by
  the existing updater, but the rest of mtd6 ends up blank (0xFF): an image smaller than 848 PEBs
  is fine (stock's is 770), the remaining PEBs are "free" without EC headers. Whether a **read-only**
  UBI attach copes with those empty PEBs is [U] (stock's own image has the same layout and
  attached read-only, with all 848 EC headers, because stock had already filled them in,
  `nand-driver-port.md:517-519`).
- RAM: 0x4000000 + file size must fit in RAM; the 96 MiB stock image does [I]. A 75-80 MB image is
  smaller.

## 5. Persistent state while the NAND driver is read-only

Today nothing persists: the 6.12 system writes nothing to the stick or NAND (`autostart.md:74`) and
a Bluetooth bond is not persisted (`autostart.md:281`) [V]. The carry archive that provides the
access point and SSH key is built on the unit under stock before the kboot jump (`autostart.md:76,
161`) [V]; a cold start straight from NAND has no such step [I].

| Option | Works with a read-only NAND driver | Notes |
| --- | --- | --- |
| A. directory on the stick (`p2000-state/`, bind-mounted over `/var/lib/bluetooth`, LIVI config) | yes | stick must stay in; FAT has no unix modes (use mount options); power-cut risk; a **private SSH host key must not live on a removable stick** (rule in `AGENTS.md`) |
| B. read the SSH identity from stock's `userdata` (mtd7, `ubi1`) mounted read-only | yes, UBIFS read-only | removes the carry-archive step [I]; a UBIFS needing journal replay may not mount read-only [U] (`nand-driver-port.md:391`) |
| C. keep the settings file `p2000-openmmi.conf` on the stick | yes (it is today) | no secrets, per `autostart.md:73` |
| D. after writes work: a `state` UBIFS volume | needs the write driver (stage (d), `nand-driver-port.md:351-366`) | **in mtd6** it dies with every `filesystem` update (`scrub` of the whole partition); **in mtd7 (userdata, 6 MiB)** it survives a `filesystem` update but is erased by the `userdata` token, and stock's `rcS` re-creates userdata when it fails to mount (`nand-driver-port.md:187`), which matters only if stock root is restored |
| E. state inside the image | no | private seeds and keys must not be in generic images (`AGENTS.md`) |

Recommendation: A for non-secret state (Bluetooth bonds, LIVI config) and B for the SSH
identity until writes exist; then D in mtd7 (own volume name) for everything. Bond persistence in
RAM-only is the present state and is unaffected by this plan.

## 6. Staged path and risks

1. **Now**: stick root, kernel in NAND by the `kernel` token (`install/make-stick.sh`). No
   change to rootfs.
2. **Built-in MTD, UBI and the read-only NAND driver in the 6.12 kernel** (new `verify.sh` gate:
   `MTD` and `MTD_UBI` on), partitions from the stock `mtdparts`, `ubi.mtd=6`. Check on the unit
   with the stock rootfs still in mtd6: probe at boot, read-only attach, and **measure raw read
   throughput** and a cold-cache start of the root. The speed of NAND vs the stick is
   [U]; startup time is a priority, so this decides whether the project is worthwhile.
3. **Build** the trimmed squashfs-in-UBI image offline (new script, not
   `kernel-boot/k612/rootfs/build.sh`), check it with a host UBI extractor and a loop mount of
   the extracted squashfs; test boot from the stick as `p2000-root.sqsh` first (trimmed tree on
   the existing path) so trim damage shows before NAND.
4. **Prepare the full stock recovery stick**: `update` = `filesystem` + `kernel` (two tokens, a
   separate stick from the kernel-only one), `rootfs.img` = the vendor image
   (100,925,440 B) and the stock `zImage`; practise it with the stock content first, as was done
   for the kernel (`uboot-recovery.md`, "Recovery stick"). This is the **point of no return**
   for stock: writing mtd6 erases the stock UBIFS. It stays recoverable from a cold start as long as
   U-Boot and S-Loader are intact, which this plan never touches.
5. **Write** the 6.12 image with the updater (`filesystem` token), cold start, boot with the stick
   root absent. Keep init's rule "stick `p2000-root.sqsh` overrides NAND" as a development
   fallback.
6. **Write support** in the NAND driver, then the state volume (D), then retire options A and B
   for state.

Risks, ranked:

- Writing mtd6 erases stock: recovery depends on step 4 having been rehearsed [I]. A power cut
  during the `filesystem` write leaves no root at all, though the updater repeats on the next cold
  start with the stick present [V logic, `uboot-recovery.md:68-72`]; time for a 75-100 MB write
  is [U].
- Read-only UBI cannot scrub or refresh blocks: bit flips accumulate over years until write
  support exists (BCH corrects 7 bits per 1024 B, `docs/KERNEL_612.md:613, 789`) [I]; keep a recovery stick.
- NAND throughput may be slower than the stick: PIO FIFO with a polled controller
  (`nand-driver-port.md:105` (the driver polls)); not measured [U].
- Trims remove something a rarely-used path needs (a charset, udev data): caught only by running
  the UI, CarPlay, call and Bluetooth paths on the trimmed image [I].
- `ubiblock` and read-only UBI untested together [U]; `MTD_UBI_BLOCK` is one config line but the
  kernel's `verify.sh` gates change with it.
- Bad-block reserve: 8 PEBs on a 848-PEB device with UBI wanting 20, no bad blocks seen today [V],
  so the margin only matters later.
- Today's `kernel-boot/k612/rootfs/` is unchanged and is the source of the packaging; the trims
  belong in `trim.sh` and a new image script, so the stick image keeps working in parallel.
