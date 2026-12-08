# The NAND root image (install stage 2): trimmed squashfs in a static UBI volume

> **Changed 2026-12-08.** This note records the design as built on its date. Since then the root image carries no vendor file and no vendor archive is a build input. `/usr/share/p2000-stock/` (the name is kept because installed kernels read it) holds the project's own files: Dropbear from `ssh/owner/build` and the access point files `rootfs-nand/ap/hostapd.conf` and `udhcpd.conf`, written for this hardware, with no passphrase. The access point passphrase is per unit: `/r/state/wifi/passphrase` in the flash state, else 16 characters from the kernel RNG saved there, never printed (optional private build input `AP_PASSPHRASE_FILE`). The UBI geometry is checked against constants recorded in `check-ubi.py` (`STOCK_GEOMETRY`); `STOCK_ZIP` is only an optional cross-check. Vendor packages come only from the user (`P2000_STOCK_ZIP`, `P2000_UNIT_ROOT_ZIP`), to restore or cross-check the user's own unit. Paths under `firmware/` below were removed from the repository. Current description: the headers of `rootfs-nand/build.sh`, `install/flash-carry.sh` and `install/make-stick.sh`.

Date: 2026-12-06. Offline build work: nothing was sent to or written on the unit. Labels:
**[V]** verified by a build, a check or a file (path given), **[I]** inference, **[U]** unknown
until the unit shows it. Implements `research/nand-rootfs-plan.md` (sections 2-5).

## 1. Result

| File (`kernel-boot/build/k612/rootfs-nand/`) | Bytes | SHA-256 |
| --- | ---: | --- |
| `p2000-root-nand.sqsh` (zstd 19, 64 KiB blocks) | 79,323,136 | `f479e49e8f41db91bf0b3b7e8a3175e351b740a937f40f2efc86a73c91496fac` |
| `rootfs.img` (UBI, for mtd6) | 82,182,144 = 627 PEBs | `24b81c4917bbbc913e8b3d146bb814866cf8d414eab9a9fdf55480f0de9eaf4b` |

Inputs: stick root `p2000-root.sqsh` `d6c4ed38…cb0ea` (pinned; unchanged, still
135,065,600 bytes, `rootfs/build.sh` not edited), install-kernel module image
`p2000-modules.sqsh` `a75c05a8…d6b` (kernel id `44cd6ac9…11ab`). The NAND kernel's own
`p2000-kmod-nand.tar` did not exist yet; the build adds it automatically once
`NAND=1 install/build.sh` has produced it (section 6). [V]

- Two consecutive builds gave identical hashes (fixed `-mkfs-time`/`-all-time`, root-owned, no
  xattrs, ldconfig's `aux-cache` dropped, `image_seq` derived from the squashfs hash). [V]
- Budget on mtd6 (848 PEBs, LEB 126,976): the volume uses **625 LEBs**. UBI keeps 4 PEBs
  (layout 2, wear-levelling 1, EBA 1) plus a bad-block reserve: with the 6.12 default
  (`MTD_UBI_BEB_LIMIT=20` → 20 PEBs) **824 PEBs are available, 199 spare
  (25.3 MB)**; with the stock reserve of 8, 836 available, 211 spare. The hard limit
  (no bad-block reserve) is 844. U-Boot writes 627 of 848 PEBs, the rest stays blank. [V
  `build-info.txt`, `check-ubi.txt`]
- `rootfs/check-inside.sh` (the stick image's own check, unchanged) on the trimmed root:
  **221 ok, 0 FAILED** on the final image (`check-inside.txt`, under qemu, `CHECK_INSIDE=1`). [V]
- `check-ubi.py` against the vendor `rootfs.img`: **0 failed** (section 5). Independent
  extraction with `ubireader_extract_images` equals the squashfs. [V]
- nandsim under qemu (same 6.12.118 sources): `rootfs-nand/nandsim-test.sh` [V, 2026-12-06]: a simulated
  128 MiB chip with the unit's page/OOB/block sizes and partitions (45 + 848 blocks); the image
  written with `dd` to the erased 848-PEB partition, the MTD then made read-only; `insmod ubi.ko
  mtd=1,2048 block=0,rootfs` → "MTD device 1 is write-protected, attach in read-only mode",
  848 good PEBs, 0 bad, 199 available, 20 reserved for bad PEBs, VID offset 2048, data offset
  4096, `ro_mode=1`; `ubiblock0_0: created from ubi0:0(rootfs)`; volume static, `data_bytes`
  79,323,136, `corrupted=0`; `mount -t squashfs -o ro /dev/ubiblock0_0` succeeds; module
  SHA256SUMS of all four groups and the LIVI `MANIFEST.sha256` pass inside; the block device's
  first 79,323,136 bytes have the squashfs's SHA-256. No UBI error from the 221 blank PEBs.
  Console in `nandsim-console.txt`.

## 2. What was left out (`kernel-boot/k612/rootfs-nand/trim-nand.list`)

The list is explicit (paths and globs per group, with the reason), and the expanded result is
committed as `rootfs-nand/removed-files.txt` (423 lines); a build whose trim differs from it
stops (`UPDATE_REMOVED=1` after review). Bytes are uncompressed, measured by `trim-nand.py`. [V]

| Group | Files | Bytes | Why it is safe |
| --- | ---: | ---: | --- |
| perl | 2,501 | 54,110,230 | Perl interpreter, `libperl`, modules, and every script whose `#!` names perl (debconf, `deb-systemd-*`, `adduser`, `c_rehash`, `decode-dimms`, `cpan`, `shasum`, …). Nothing the unit runs is Perl: init, autostart, `openp2000-services`/`-carplay`/`-call-aec` and the outer scripts are sh; LIVI and the UI are native. [V grep of the repo scripts; I for "never used"] |
| package-manager | 2,046 | 17,078,591 | apt, `libapt-*`, `sqv`, `var/lib/dpkg/info` (file lists, maintainer scripts), `status-old`, `available`, debconf cache. Read-only appliance image (`rootfs/trim.sh` already says never run apt/dpkg on it); `var/lib/dpkg/status` stays, so `dpkg-query -W` still works. |
| udev-hwdb-sources | 34 | 9,344,101 | `usr/lib/udev/hwdb.d/*.hwdb`: text sources, read only by `systemd-hwdb update`. The compiled `hwdb.bin` (12.9 MiB) is **kept** (unsure who looks names up). |
| gconv | 246 | 18,745,256 | glibc charset modules, loaded only by `iconv_open()` of that charset. Kept: UTF-16/32/7, UNICODE, ISO8859-1, ISO8859-15, CP1252 (GStreamer ID3 fallbacks) and the configuration; `gconv-modules.cache` rebuilt with the image's `iconvconfig`. |
| gtk-stack | 69 | 15,109,368 | GTK 3, GDK, Cairo, Pango, HarfBuzz, graphite2, fribidi, libthai/datrie, ATK/AT-SPI, libepoxy, GLVND GL/GLX/EGL, wayland-egl/-cursor, xkbcommon, Xcomposite/Xdamage/Xinerama/Xrandr/Xi/Xext, xcb-render/-shm, cloudproviders. The only remaining user was `gtk-query-immodules-3.0`. `libXrender` stays (libX11 opens libXcursor by name, which needs it). |
| ffado | 15 | 2,715,993 | FireWire audio: `libffado`, the PipeWire `module-ffado-driver`, and its private C++ deps (libiec61883, libraw1394, libxml++, glibmm, sigc++, libconfig++). No FireWire; no PipeWire config loads the module. `axfer` names libffado for an optional backend (allow-listed in the list). |
| vpx | 5 | 3,542,189 | libvpx and its NEON copy in `vfp/neon/`: no NEEDED user, no name reference. |
| **total** | **4,916** | **120,645,728** | |

Kept on purpose (when unsure, kept): `hwdb.bin`, `/usr/share/mime`, `iso-codes`, `xml`,
`zoneinfo`, `common-licenses`, `bash-completion`, `libmysofa` data, every GStreamer plugin of
the allow-list, every PipeWire/SPA/WirePlumber module except ffado, BlueZ, avahi, D-Bus,
`strace`, udev/systemd libraries, the LIVI binaries and the UI (unmodified; `MANIFEST.sha256`
passes), the echo canceller files.

**Guards** (`trim-nand.py`, every build) [V]: (1) every NEEDED library of every remaining ELF
file resolves inside the image (RPATH/RUNPATH with `$ORIGIN`, ld.so.conf.d) — no new unresolved
entry (the one pre-existing, `libsystemd-core` → `libsystemd-shared` via RUNPATH, is the same
the stick check already excludes); (2) no remaining ELF or PipeWire/WirePlumber/ALSA/`/etc`
configuration contains the name of any of the 91 removed libraries/modules (dlopen guard; one
allow-ref: axfer/libffado); (3) no remaining script lost its interpreter; (4) a glob that
matches nothing is an error. The first version of the list was caught by guards 1 and 2
(libXcursor needs libXrender; libvpx had a second copy) and fixed. Not guarded: a name built
at run time (e.g. a GStreamer plugin by element name — none removed) [I].

Added to the root: `usr/lib/p2000-kmod/<kernel id>/` (the content of `p2000-modules.sqsh`:
`p2000-kernel-id`, `bt/ i2c/ audio/ media/` each with `load-order.txt` + `SHA256SUMS`,
`firmware/rtl_bt/`, `bin/hostapd`, `bin/p2000-mcu-ready`; the build checks each SHA256SUMS),
`etc/p2000-openmmi.conf` (the default settings, no secrets: CP_HAND=rhd etc.; the NAND
autostart's fallback when no stick holds one), `etc/p2000-root` text "p2000 NAND root: …" and
`etc/p2000-root-nand` (input hashes, kernel ids). [V]

## 3. Sizes by compressor (measured)

Trimmed tree before the modules were added (201.4 MB as an uncompressed squashfs), mksquashfs
4.5.1, `-all-root -no-xattrs` [V, scratch]:

| Compression | Image | LEBs | Spare of 824 |
| --- | ---: | ---: | ---: |
| stick image as built (untrimmed, lz4hc 64K) | 135,065,600 | 1,064 | does not fit |
| lz4hc, 64 KiB | 96,710,656 | 762 | 62 |
| zstd 15, 64 KiB | 78,364,672 | 618 | 206 |
| **zstd 19, 64 KiB (default)** | 77,721,600 | 613 | 211 |
| zstd 22, 64 KiB | 77,713,408 | 613 | 211 |
| zstd 19, 128 KiB | 75,841,536 | 598 | 226 |
| xz, 256 KiB | 66,199,552 | 522 | 302 |

The final image (with the module tree and settings) is 79,323,136 bytes.

## 4. Compression choice

Decompression, measured on the build host (arm64, `unsquashfs -p 1` of the whole image into
tmpfs, best of 3; an uncompressed squashfs of the same tree takes 108 ms, the file-writing
baseline) [V]:

| | total | minus baseline | throughput (output) |
| --- | ---: | ---: | ---: |
| uncompressed | 108 ms | — | — |
| lz4hc 64K | 104 ms | ≈ 0 | not separable from the copy |
| zstd 15 / 19 / 22, 64K | 224 / 226 / 226 ms | ≈ 117 ms | ≈ 1.7 GB/s |
| zstd 19, 128K | 239 ms | 131 ms | ≈ 1.5 GB/s |
| xz 256K | 2,479 ms | 2,371 ms | ≈ 85 MB/s |

So zstd is about 20x faster to decompress than xz and several times slower than lz4; its speed
does not depend on the level. Not measured on the Cortex-A5 [U]; the ratios should carry over
roughly [I].

Default **zstd level 19, 64 KiB blocks**, because [I]:
- Start-up reads the root from NAND through a polled PIO controller whose throughput is not
  yet measured (`nand-rootfs-plan.md` step 2). zstd reads ~20 % fewer bytes than lz4 for the
  same files, and xz's refault cost (18 % CPU in the Siri capture,
  `squashfs-refault-cpu.md`) is about 20x higher per byte than zstd's (and 4x larger per fault
  with 256 KiB blocks).
- 64 KiB blocks: the same per-refault work bound, `read_page` buffer (64 KiB) and fragment
  cache (3 × 64 KiB) as the stick image; 128 KiB would save 2.4 % for twice the buffers and
  work per fault.
- Level 19 vs 22: identical size and speed; 15 is 0.8 % larger.
- If NAND turns out fast and CPU is the bottleneck: `SQSH_COMP="-comp lz4 -Xhc"` builds a
  ~97 MB image that still fits (762 LEBs, 62 spare with the full reserve). Decide with the
  step-2 measurement (raw NAND MB/s and a cold start of both images). Kernel needs nothing new
  for either (`SQUASHFS_LZ4` and `SQUASHFS_ZSTD` are built in, `install/config`).

## 5. UBI image and its proof

`ubinize` (mtd-utils 2.1.4) `-p 131072 -m 2048 -s 2048 -O 2048 -e 0 -x 1 -Q <seq>`, one section
(`ubinize.ini` in the output): `vol_id=0`, `vol_type=static`, `vol_name=rootfs`,
`vol_alignment=1`, `vol_flags=skip-check`, no `vol_size` (minimum to fit). [V]

`kernel-boot/k612/rootfs-nand/check-ubi.py` (pure Python, committed) parses every PEB [V]:
EC header magic/CRC/version, `vid_hdr_offset` 2048 and `data_offset` 4096 everywhere, one
`image_seq`, 0xFF padding; VID header magic/CRC, every (volume, LEB) mapped once; both
volume-table copies identical, 128 records each with valid CRCs, empty records zero; the record
(static, alignment 1, `data_pad` 0, no autoresize, skip-check flag 0x02, no update marker,
reserved = used_ebs); every LEB's `data_size` (full except the last), `data_crc`, 0xFF after
the data; the reassembled volume equals the squashfs byte for byte. Compared with the vendor
`rootfs.img` (extracted from `vendor-update-v20221121.zip` to a temporary directory, deleted at
the end of the build) field by field, all equal: EC version 1, VID offset 2048, data offset
4096, PEB 131,072, LEB 126,976, layout volume in PEBs 0-1, LEB 0-1, dynamic, compat 5
(REJECT), 128 records, VID version 1, one image_seq. Intended differences: type static vs dynamic, 625 vs 768 reserved PEBs, no autoresize but
skip-check (flags 0x02 vs 0x01); the name is `rootfs` in both; EC values are 0 in both. The checker was first validated on the stock image (all structure checks
pass there). [V]

**skip-check** (default, `UBI_SKIP_CHECK=0` turns it off): on the first open of a static
volume, UBI otherwise reads every LEB and checks its data CRC (`drivers/mtd/ubi/kapi.c:193-206`
in 6.12.118); ubiblock opens the volume when the block device is opened
(`block.c:253`), so the whole ~80 MB would be read from NAND before the root mounts. At an
unmeasured NAND speed of, say, 5-10 MB/s that is 8-16 s [I]. With skip-check, reads are
protected by the NAND ECC (BCH, 7 bits per 1024 B) only; UBI's data CRC is not checked on
ubiblock reads anyway (`ubi_read_sg` passes check=0) [V source]. A one-time integrity check
after flashing can be done from userspace at idle priority: read `/dev/ubiblock0_0` for the
squashfs length (`/sys/class/ubi/ubi0/ubi0_0/data_bytes`) and compare with
`p2000-root-nand.sqsh` in the build's `SHA256SUMS` (the image cannot carry its own hash)
[I, not implemented].

Blank PEBs after the image (221): a read-only UBI attach puts them on the erase list; the erase
work is queued but the background thread sleeps in read-only mode (`wl.c:1689`), so nothing is
written [V source]; observed in nandsim (section 1) [V: no UBI error or write attempt in the console].

Writing (not done): the vendor updater writes `rootfs.img` raw after a `nand scrub` of mtd6
(`uboot-recovery.md`). This destroys the stock root; the full stock recovery stick of
`nand-rootfs-plan.md` step 4 must be rehearsed first. U-Boot programs the 0xFF pages inside the
image too (ECC of an all-0xFF page); harmless while UBI is read-only, matters only when write
support reuses those PEBs (UBI erases before writing) [I].

## 6. Requirements for the kernel/init owner

```
UBI volume       ubi0, volume id 0, name "rootfs", STATIC, skip-check flag set, alignment 1
                 (one volume only; reserved PEBs = used LEBs; image_seq fixed per build)
Partition        mtd6 "rootfs" (stock offset 0x5a0000, 106 MiB = 848 PEBs), read-only MTD
UBI geometry     PEB 131072, min I/O 2048, VID header offset 2048, data offset 4096, LEB 126976
                 (= what ark_nand_ro reports with NAND_NO_SUBPAGE_WRITE; no ubi.mtd vid offset needed)
Command line     ubi.mtd=rootfs ubi.block=0,rootfs        (ubi.mtd=6 equivalent)
Block device     /dev/ubiblock0_0
Mount            mount -t squashfs -o ro /dev/ubiblock0_0 /r/ro   (no root= : init mounts it, under
                 the same tmpfs overlay as the stick root)
squashfs         zstd (level 19), 64 KiB blocks, no xattrs  -> CONFIG_SQUASHFS_ZSTD=y (already y);
                 CONFIG_SQUASHFS_LZ4=y only if built with SQSH_COMP="-comp lz4 -Xhc"
Kconfig          MTD=y, MTD_RAW_NAND=y, the read-only ark NAND driver =y, MTD_UBI=y,
                 MTD_UBI_BLOCK=y, BLOCK=y, SQUASHFS=y, SQUASHFS_ZSTD=y; not needed: UBIFS_FS,
                 MTD_UBI_FASTMAP (must stay off: it writes), MTD_BLOCK, crypto compressors
UBI bad-block    MTD_UBI_BEB_LIMIT default 20: 824 PEBs for volumes, image needs 625
Modules          usr/lib/p2000-kmod/<kernel id>/ in the root (bind-mount at /run/p2000-modules);
                 this build has the install kernel's id 44cd6ac9…; the NAND kernel's tree is added
                 when install/nand/p2000-kmod-nand.tar exists (rerun rootfs-nand/build.sh)
Marker           /etc/p2000-root exists (content "p2000 NAND root: ..."), /etc/p2000-root-nand
Settings         /etc/p2000-openmmi.conf (defaults of rootfs/p2000-openmmi.conf, no secrets)
```

`install/nand.fragment` and `install/nand-root.sh` (written concurrently by the kernel owner,
read, not edited here) already use `ubi.mtd=rootfs ubi.block=0,rootfs`, check `ro_mode=1`,
type `static`, `corrupted=0` and the `hsqs` magic, and look for `usr/lib/p2000-kmod/<id>/`:
this image was aligned to those names (volume first called `p2000root`, renamed). [V by reading
those files]

## 7. Persistent state while NAND is read-only (nothing implemented here)

Nothing in the image is per-unit or secret (`AGENTS.md`): no host keys, no seeds, no LIVI
`config.json`, no Bluetooth bonds. In this stage [I, matches the plan's options A-C]:

| State | Where it lives at run time | Persistence (owner: kernel/init) |
| --- | --- | --- |
| Bluetooth pairings `/var/lib/bluetooth` | tmpfs overlay upper (lost at power-off) | optional stick file restored into the overlay; `install/nand-root.sh` already does this with `p2000-state.tar` (allow-listed `var/lib/bluetooth`, `root/.local/state/wireplumber`, ≤ 4 MiB) |
| LIVI config `/root/.config/LIVI/config.json` | overlay, written by the autostart at each boot from settings + the access-point passphrase | regenerated, never saved (holds the AP passphrase) |
| OpenP2000 settings | stick `p2000-openmmi.conf`, else the image's `/etc/p2000-openmmi.conf` | file on the stick (no secrets) |
| SSH host key, authorized_keys, AP config | initramfs `/carry` (carry archive), not in the root | today only from the stock-side kboot step; on a U-Boot cold start there is none (`install-kernel-size.md` §7). Options: read them from stock `userdata` (mtd7) read-only, or the prepared per-unit procedure — never a generic image or a plain stick file |

What init must mount for this: `/r/ro` from `/dev/ubiblock0_0`, a tmpfs upper (as today,
48 MiB) — every write of BlueZ, WirePlumber and LIVI lands there; `/run`, `/tmp`, `/dev/shm`
tmpfs as for the stick root. Later (write driver): a separate UBIFS state volume, preferably in
mtd7, because every `filesystem` update scrubs all of mtd6 (`nand-rootfs-plan.md` §5 D).

## 8. Commands

```
rtk proxy sh kernel-boot/k612/rootfs-nand/build.sh                  # ~2 min; checks included
CHECK_INSIDE=1 rtk proxy sh kernel-boot/k612/rootfs-nand/build.sh   # + rootfs/check-inside.sh (qemu)
rtk proxy sh kernel-boot/k612/rootfs-nand/nandsim-test.sh           # qemu + nandsim boot test
python3 -I kernel-boot/k612/rootfs-nand/check-ubi.py rootfs.img --payload p2000-root-nand.sqsh   # optional: --stock <your vendor rootfs.img>
```
Overrides: `SQSH_COMP`, `SQSH_BLOCK`, `VOL_NAME`, `UBI_SKIP_CHECK=0`, `KMOD_SQSH`, `KMOD_TAR`
(`none` to leave out), `SETTINGS`, `SRC_SQSH` + `SRC_SHA256` (a new stick image: review the
list first), `UPDATE_REMOVED=1`, `STOCK_ZIP` (optional cross-check only). Docker: `p2000-k419:0.3`, `p2000-rootfs-tools:0.1`,
`debian:trixie-slim` (armhf, ldconfig/iconvconfig), `p2000-emulation:0.1` (qemu); private
volume per build, `p2000-rootfs-nand-ksim` keeps the qemu kernel build.

## 9. Not verified

- Anything on the unit [U]: the trimmed root running the UI, CarPlay, a call with the echo
  canceller, Bluetooth pairing and media (only the stick check's container tests ran); the
  read-only ark NAND driver + UBI + ubiblock + this image; read speed and cold-start time from
  NAND vs the stick; zstd vs lz4 on the Cortex-A5.
- nandsim differs from the unit: software Hamming ECC, sub-page writes allowed (UBI given the
  VID offset 2048 explicitly), qemu Cortex-A15, a test-only `make_ro` parameter to make the MTD
  read-only after writing; U-Boot's own write path is not emulated (dd through mtdblock).
- The NAND kernel's module tree (`p2000-kmod-nand.tar`) is not in this image yet.
- That removed items are unused at run time is an inference from links, names and the
  repository's scripts (guards above); a path that builds a library or charset name at run time
  would not be caught.
- U-Boot writing an ~82 MB file (time, RAM at 0x4000000), and the stock recovery rehearsal.
