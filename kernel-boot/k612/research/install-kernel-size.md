# The install kernel: under 0x3E0000 bytes

Date 2026-12-06. Built and checked offline; **nothing here has run on the unit.** Labels: **[V]**
verified in a file or build, **[I]** inference, **[U]** unknown until the unit shows it.

## 1. Result

Current state (after the integration in section 9; the first build, 3,591,609 bytes
`37b71bb6…` with the spike's DTB, is superseded):

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `zImage-install` (zImage + install DTB) | 3,592,435 (limit 4,063,232 = 0x3E0000; 470,797 to spare) | `eeb5286a45198d534e508e9e9810a5b1e95060c7a7c75d343571f251d13610b3` |
| `zImage-install-mcutx` (`MCU_TX=1`; same zImage, transmit DTB) | 3,592,421 | `b780debdce6cf6848d83eafc7d0359a7948f81dbc9a5e8f9dd97b917d4990b66` |
| `p2000-modules.sqsh` (goes on the stick) | 2,072,576 | `a75c05a855234e4025570f7feeb43ebc9fb10b410f4f5b7a58356d86b4ac5d6b` |

[V] `install/verify.sh`: VERIFIED (271 checks) with `MCU_TX=1`; four builds (one `MCU_TX=0`,
three `MCU_TX=1`) gave the same three hashes. The spike (`b3d597c3…`) and perf outputs are
unchanged; no shared file was edited.

Correction to the brief: the kernel is **xz** (`CONFIG_KERNEL_XZ`) and the built-in initramfs
**gzip**; LZ4 is only the stick root's squashfs. Neither compressor was changed (section 4).

## 2. Where the bytes go [V]

Measured on the spike tree (`p2000-k612-src`) and the install tree
(`p2000-k612-install-scratch`). "kernel alone" = the Image with the initramfs blob cut out,
compressed with the kernel's own xz options (`--arm --lzma2=lp=2,lc=2,dict=128MiB`). The gzip
blob passes through xz as stored (uncompressed LZMA2 chunks), so zImage ≈ kernel + initramfs gzip.

| Part | Spike `zImage-spike` | Install | Change |
| --- | ---: | ---: | ---: |
| zImage total | 5,009,069 | 3,591,609 | −1,417,460 |
| decompressor + DTB | 26,536 + 7,709 | 26,532 + 7,809 | +100 (id property) |
| kernel alone (xz) | 2,389,016 | 2,244,984 | −144,032 (media core to modules + trims) |
| initramfs (gzip, in the Image) | 2,587,408 | 1,312,649 | −1,274,759 |

Initramfs contents (raw / gzip -9 each):

| Item | Spike raw | gzip | Install |
| --- | ---: | ---: | --- |
| busybox (static, Debian armel) | 1,853,924 | 994,769 | kept |
| hostapd (static) | 1,033,980 | 631,462 | **moved to `p2000-modules.sqsh`** (997-byte wait script left) |
| p2000-mculisten (static glibc) | 387,448 | 234,328 | kept (init starts it at boot) |
| rtw88 firmware | 139,472 | 56,993 | kept (rtw88 is built in, loads it at USB probe) |
| rtl_bt firmware | 45,469 | 31,494 | **moved** |
| regulatory.db + .p7s | 7,433 | 3,614 | kept (cfg80211 built in) |
| module groups bt / i2c / audio / media | 732,674 / 41,508 / 523,132 / 293,378 | 298,480 / 15,245 / 197,460 / 110,410 | **moved** (manifests kept, 4 KB) |
| scripts, /etc | 35,675 | 13,351 | 42,031 (+ install autostart, kernel id) |
| extra group (`ark-restart.ko`) | — | — | 6,744, embedded |

## 3. What moved where

**The stick's top directory must hold, besides `zImage` and `update`:** `p2000-root.sqsh`
(unchanged image, nothing new needed inside it), **`p2000-modules.sqsh` built together with
this zImage**, and optionally `p2000-openmmi.conf`. Pass it to `make-stick.sh install` as a
runtime file (`README-stick.md`, owned elsewhere, does not list it yet).

`p2000-modules.sqsh` (LZ4, 64 KiB blocks, fixed times) [V]:
`p2000-kernel-id`, `bt/ i2c/ audio/ media/` (each `load-order.txt`, `SHA256SUMS`, `*.ko`),
`firmware/rtl_bt/rtl8761b_{fw,config}.bin`, `bin/hostapd`. The media group now starts with
`mc.ko videodev.ko` (the media core is a module, 12 modules). The id is the SHA-256 over the
config, every group's SHA256SUMS, the BT firmware and hostapd; the initramfs has the same
file at `/etc/p2000-kernel-id` and every group's `load-order.txt` + `SHA256SUMS`.

`LOCALVERSION="-install"`: vermagic `6.12.118-install mod_unload ARMv7 p2v8`, so spike/perf
modules are refused by this kernel and vice versa [V vermagic; refusal is the kernel's rule].

## 4. Config changes [V in `config.diff`]

Moves: `MEDIA_SUPPORT=m` (V4L2/media core into the media group; `DMA_SHARED_BUFFER` stays
built in for the LCD driver). Dropped as unused on this unit [I for "unused"]:
`RD_BZIP2 RD_LZMA RD_LZO` (no initrd from U-Boot; built-in initramfs is gzip), the XZ BCJ
filters for other CPUs, `IO_URING`, `AIO`, `COREDUMP`, `ETHTOOL_NETLINK`, `INET_DIAG`
(needs `EXPERT=y`, which changes no other value). Kept on purpose (diagnostics without a
console): `KALLSYMS`, `SLUB_DEBUG`, `DEBUG_BUGVERBOSE`, pstore/ramoops, `DEBUG_FS`, netconsole.
The split of the 144 KB between the media core and the trims was not measured [U].

**Compressor, considered and rejected.** `INITRAMFS_COMPRESSION_NONE` (outer xz compresses
the cpio) would save a further ~628 KB [V: piggy 4,170,444 → 3,542,232 on the first install
tree], but on the build host (arm64, liblzma, 10-run means) decompression went from
102 ms xz + 21 ms gunzip = 123 ms to 140 ms (+14 %) [V], because LZMA2 stores the gzip blob
uncompressed and gunzip is cheap. Scaled to the Cortex-A5 that is a few hundred ms per boot
[I]. Not needed with the moves; the zstd option is unavailable (no `zstd` in `p2000-k419:0.3`).

Boot-time effect of what was done [I]: U-Boot reads ~1.4 MB less from NAND; populate_rootfs
gunzips 2.45 MB instead of 5.1 MB; the 1.87 MB of modules are read through LZ4 squashfs from
the stick when each group loads (~13–17 s), instead of from RAM. Net expected neutral to
faster; unmeasured [U]. RAM: 1.6 MB of module files no longer pass through the initramfs.

## 5. Autostart changes (install only)

`install/p2000-autostart` is `/bin/p2000-autostart` in this initramfs; it loads the shared
`initramfs/p2000-autostart` (embedded as `/lib/p2000/p2000-autostart.sh`) as a library and
hooks `mark start` to run two steps first:

- **update** (stick hygiene): if `/mnt/update` is exactly `kernel` (≤ 64 bytes, blanks/CR/LF
  aside) **and** the stick's `zImage` ends in a device tree naming this kernel's id
  (`/proc/device-tree/p2000,zimage-sha256` = SHA-256 of the zImage proper, added by `fdtput`),
  rename it to `update.done`. A stick zImage of another build (a pending flash) keeps `update`.
  Read-only stick: remounted rw for the one rename and back to ro, unless dmesg shows FAT
  errors or the remount fails (write-protected): kept. Every case is one status line in
  `/run/p2000-autostart.status` (`update renamed to update.done`, `update kept (...)`).
- **modules**: mount `/mnt/p2000-modules.sqsh` read-only at `/run/p2000-modules`, refuse it
  (unmount, `modules failed (... another kernel: id|<group>)`) unless the id and all four
  SHA256SUMS match; set `/sys/module/firmware_class/parameters/path` to its `firmware/`.
  `insmod_ko` reads `.ko` files from there; nothing on the stick is deleted.

`/bin/hostapd` is `install/hostapd-wait`: waits up to 120 s for the image's hostapd, then
execs it with the same arguments.

## 6. Hooks for other owners

- `install/config.fragment`: Kconfig lines (`CONFIG_X=y`, `CONFIG_X="s"`,
  `# CONFIG_X is not set`, merged with `merge_config.sh`) and/or `scripts/config` argument
  lines (`--enable X`, `--set-str X 'a b'`). Applied after the install config; every line
  must hold after `olddefconfig` or the build stops; verify re-checks.
- `install/extra-modules.txt`: one worktree-relative directory per line; built with W=1,
  `.ko` embedded under `/lib/modules/p2000/extra/` (+ load order, SHA256SUMS). **Nothing
  loads them** (a watchdog loaded without a feeder would reset the unit).

## 7. Not verifiable offline [U]

- U-Boot booting this zImage cold; `/proc/device-tree/p2000,zimage-sha256` surviving the
  ATAG-to-DTB merge; the command line U-Boot passes (fragment owner).
- **No carry archive on a U-Boot boot**: no Wi-Fi access point, so the autostart writes no
  LIVI config and does not start LIVI (status `config skipped`, `livi not started`). UI,
  Bluetooth modules and services still start. Whoever provides the access point config
  must also note that hostapd is only available once the image is mounted.
- The hygiene runs only when the autostart runs (stick root present, autostart not off).
- Race with init's read-only remount (handled by the remount path, not observed).
- Loop-mounting the image from the FAT stick at ~10 s, firmware path for btrtl, insmod from
  squashfs; the boot-time estimates in section 4.

## 8. Commands

```
rtk proxy sh kernel-boot/k612/install/build.sh        # builds and runs install/verify.sh
sh kernel-boot/k612/install/autostart-test.sh kernel-boot/k612   # offline harness alone
```

## 9. Integration of the cold-boot work (2026-12-06, later)

Inputs: `research/cold-boot-contract.md`, `research/mcu-ready-and-restart.md`,
`install/config.fragment`, `ark1668-p2000-install.dts`, `src/ark1668-coldboot.c`,
`src/ark-restart/`, `tools/p2000-mcu-ready.c`. All confined to the install target.

**What the build now does** [V]:
- `config.fragment` applied (21 settings, all hold): `ARM_ATAG_DTB_COMPAT` off, `CMDLINE_FORCE`
  with the contract's exact line, `DEVMEM`. verify checks each, plus `p2000_coldboot_init` in
  `System.map`.
- `src/ark1668-coldboot.c` built in as `arch/arm/mach-arkmicro/coldboot.c` (postcore
  initcall), W=1 log empty.
- `ark1668-p2000-install.dtb` (built from the DTS with the kernel's cpp) is the appended DTB, with
  `p2000,zimage-sha256` and a new `p2000,modules-sha256` (the SHA-256 of the
  `p2000-modules.sqsh` of the same build; `make-stick.sh install` refuses another copy).
  verify: `/coldboot` with `sys uart2 lcdc gpio`, one simple-framebuffer at 0x0B400000
  (0x258000), `watchdog@e4b00000`, memory `<0 0x0b400000>`, `/chosen/bootargs` = the forced
  line, and every `sys`/`lcdc` fixup with a recorded stock value a no-op on it (no stock value
  is recorded for LCDC 0x78, 0x7C, 0x80, 0x160, 0x170).
- `MCU_TX=1` adds `zImage-install-mcutx`: the same zImage with
  `install/ark1668-p2000-install-mcutx.dts` (no `p2000,rx-only` on `serial@e8000000`, uart2
  control 0x301). verify checks that the two DTBs differ in exactly those lines and the model.
- `/init` = `initramfs/init` + `install/init.patch` (applied at build time; the shared file is
  untouched): loads `ark-restart.ko`; at every stick mount: `p2000-diag.on` → diagnostics,
  `p2000-diag/runN/coldboot.txt`, the `update` hygiene (`install/stick-hygiene.sh`, shared with
  the autostart, result in `/run/p2000-update.status`, independent of `p2000-autostart.off`),
  and `p2000-carry.cpio` from the stick when kboot passed none (names only under `carry/`, at
  most 4 MiB, refused with a `seed` or incomplete; unpacked to RAM 0700/0600, contents never
  printed); a banner while no stick root exists (first heartbeat, every fifth, at quiet, then
  every minute); the `cold:` lines in the heartbeat.
- `tools/p2000-mcu-ready`: static ARM in `p2000-modules.sqsh` `bin/` (not the initramfs: size);
  its host test runs in the build (17 checks). Autostart step `mcu-ready` only with
  `p2000-mcu-ready.enable` in the stick's top directory; exit 3 (receive-only port) is reported.
- Harnesses: `install/init-test.sh` (16 checks, new), `install/autostart-test.sh` (36).

**Fixes to other owners' files** [V]:
- `make-stick.sh`: runtime file paths with blanks were word-split (the checkout path has a blank in
  it, so absolute paths failed with "runtime file not found"); now refused with a
  message. New gate 4 (modules image of the same build), `p2000-carry.cpio` refused as a runtime
  file. Tested on a FAT32 MBR disk image with the test switch: match, mismatch, missing, already
  on the stick (match and mismatch), carry refused, recovery unchanged.
- `src/ark1668-coldboot.c` and the DTS: not a compile bug (W=1 clean as given) but the risk the
  contract ranks 6th: `p2000,require = <phys mask value ...>` added; a block is not read at all
  unless those registers hold. uart2 requires all four gate registers = FFFFFFFF and the resets
  0x74/0x78 released (which gate is uart2's is unknown); lcdc requires the LCD gate (0x50 bit 4,
  which U-Boot sets). In a dry run on a cold start uart2 is therefore skipped instead of read.
- `config.fragment`, `src/ark-restart`, `tools/p2000-mcu-ready.c`: no change needed.
- Build glue: a single-object `make -j14 … coldboot.o` compiled the file twice at once and
  interleaved its `.cmd` file (deterministic here: "missing separator" in the next build); it is
  now built with `-j1` (W=1, then normal flags) before the parallel build. A lock directory in
  the scratch volume stops two install builds at once.

**What the fixup code touches before any clock is confirmed** [V by reading]: the sys block
(0xE4900000: dumps of 0x40-0x7C, 0x140-0x158, 0x170-0x17C, 0x190-0x198, 0x1C0-0x1F0, then its
writes) and the GPIO block (0xE4600000, reads only; no gate bit known; U-Boot drives GPIOs, so
it is clocked [I]); the stripe writes DRAM at 0x0B400000. uart2 and lcdc are now gated. Not
covered: releasing every soft reset in 0x74/0x78 at once (the contract's choice) and whether
any sys register in the dumped ranges has read side effects [U].

**Rehearsal**: `install/REHEARSAL.md` (existing `unit.sh dry-run-612`/`jump-612` with
`K612_OUT=kernel-boot/build/k612/install K612_IMAGE=zImage-install`, or
`install/unit-jump-install.patch` for a jump without carry/initrd). Do not flash unless every
block reports "as after stock" except `lcdc +080` and uart2 "already set up".

## 10. Module groups built into the NAND kernel (2026-12-07, offline)

Built and checked offline only; **nothing here has run on the unit.** Only the NAND-root
kernel (`zImage-install-nand[-mcutx]`) changes: `install/nand-builtin.fragment`, applied by
`install/inner.sh` after `nand.fragment`. The install and spike kernels are unchanged.

### Inventory (what the NAND boot loads, in order) [V: build outputs]

| Group / step | Modules (load order), .ko bytes | Firmware | CarPlay path |
| --- | --- | --- | --- |
| init (extra) | `ark-restart` 6,652 (out-of-tree, embedded in the initramfs) | — | no (restart handler) |
| lcd | `ark1668_lcdfb` built in already (started by the autostart) | — | picture |
| bt | serial_mctrl_gpio 9,224, imx 31,632, (crc16: built in for UBIFS), ecc 26,396, ecdh_generic 9,000, drbg 13,200, af_alg 20,188, algif_hash 10,044, algif_skcipher 9,204, bluetooth 508,164, btrtl 22,736, hci_uart 30,992, rfcomm 36,920 | `rtl_bt/rtl8761b_fw.bin` 45,444 + `rtl8761b_config.bin` 25 | **yes** (7.24–10.48 s incl. 1.05 s firmware download) |
| i2c | i2c-designware-core 20,224, i2c-designware-platform 9,724, i2c-dev 11,276 | — | **yes** (MFi chip, helper at start) |
| audio | dw_dmac_core 23,744, dw_dmac 9,876, soundcore 5,056, snd 72,096, snd-timer 31,316, snd-pcm 109,088, snd-pcm-dmaengine 9,484, snd-soc-core 197,544, snd-soc-simple-card-utils 22,808, snd-soc-simple-card 13,884, snd-soc-ark1668-sddac 9,284, -sdadc 6,948, -i2s 10,852 | — | after LIVI's start (at SETUP) |
| media | mc 45,112, videodev 239,696, videobuf2-common/-v4l2/-memops/-dma-contig/-vmalloc 46,588/26,184/4,656/12,744/9,188, v4l2-mem2mem 30,244, v4l2-h264 6,556, v4l2-vp9 14,396, v4l2-jpeg 9,912, hantro-vpu 132,076 | — | first picture (after LIVI's start) |
| already built in | rtw88 8821cu (+ `rtw88/rtw8821c_fw.bin` in the initramfs), amba-pl011 with the MCU transmit gate, the LCD driver, NAND/UBI/UBIFS, cfg80211/mac80211 | | |
| not loaded | hx170dec, memalloc (out-of-tree vendor decoder, replaced by hantro), p2000_latency, revcam | | |

All group modules are in-tree (with the spike's patches 0003/0004/0005/0009/0011/0012), so
any of them can be built in. Out-of-tree: ark-restart (would need copying into the tree as
coldboot.c is), hx170dec/memalloc (not loaded).

### Cost per group [V: zImage proper, NAND tree with the OTA add-on initramfs, 3,817,840 B]

| Built in | zImage change |
| --- | ---: |
| bt group as is (all 12, BT_DEBUGFS on) | +166,240 |
| bt group + RTL8761B firmware (EXTRA_FIRMWARE) | +193,512 |
| bt core: bluetooth, hci_uart (serdev, H5, RTL), btrtl, imx, mctrl_gpio, the crypto BT=y selects (ECDH, ECC, KPP, RNG, DRBG, HMAC, SHA-512, SHA-3, jitterentropy); BT_DEBUGFS off | +150,072 |
| bt core + firmware | +179,200 (firmware 29,128) |
| + rfcomm / + AF_ALG (af_alg, algif_hash, algif_skcipher) | +6,728 / +2,840 |
| i2c group | +3,008 alone, +4,900..10,200 on top of bt |
| audio group | +93,696 |
| media group (with the media core) | +116,512 |
| off: PTP_1588_CLOCK, SCHED_DEBUG, BLK_DEBUG_FS, BLK_DEV_BSG (no user on the unit) | −19,176 |
| LD_DEAD_CODE_DATA_ELIMINATION (EXPERIMENTAL; not applied) | −45,648 (−51,480 with the bt set) |

Single sizes move by about ±5 KB with neighbouring changes (xz block boundaries, kallsyms).
Compression: the kernel is already `-Os`; `xz` options do not help (preset 9e +1,132 B, no
BCJ +116 KB, other lc/lp worse) because the 1.38 MB gzip initramfs dominates; an xz initramfs
would save about 315 KB but costs decompression time (section 4). Embedding the firmware
in the initramfs instead would cost 31,494 B (gzip) against 29,128 (EXTRA_FIRMWARE).

### Chosen set and result [V]

`install/nand-builtin.fragment`: the bt core + RTL8761B firmware + the four unused options
off. rfcomm and the AF_ALG trio stay modules in the bt group (load order now `af_alg
algif_hash algif_skcipher rfcomm`); i2c, audio, media stay modules. `nand.fragment` adds
`driver_async_probe=hci_uart_h5` to the forced command line: the H5 probe holds the chip in
reset 0.6 s (`h5_btrtl_open`), asynchronous that runs beside the UBI attach; `kernel_init`
waits for it before `/init` (async_synchronize_full), the firmware download is hci0's work.

| | before (same tree) | after |
| --- | ---: | ---: |
| zImage-install-nand-mcutx | 3,834,529 | 4,005,489 (+170,960) |
| spare to 0x3E0000 | 228,703 | **57,743 (56.4 KiB)** |

The margin is **below the ~64 KB target by about 7.8 KB**. Ways back over it, not applied:
LD_DEAD_CODE_DATA_ELIMINATION (−~50 KB, needs a unit boot: every object rebuilt with
function sections and the linker's garbage collection); a nolibc `p2000-mculisten` like
`p2000-statefs` (234,374 B gzip today, static glibc; an estimated −200 KB, the source needs
`P2000_NOLIBC` guards); a trimmed BusyBox (994 KB gzip).

`install/inner.sh`: `nand-builtin.fragment` merged after `nand.fragment` (every line must
hold); `EXTRA_FIRMWARE_DIR` set by inner.sh to `$O/p2000-fw` holding only the pinned,
hash-checked files; a group whose modules are all built in gets an empty `load-order.txt`
and an empty `SHA256SUMS` (before, `sha256sum` without names would have hashed stdin). The
modules image and the root's `usr/lib/p2000-kmod/<id>/` keep `firmware/rtl_bt/` (unused by
this kernel, kept so the image layout and the checks stay the same).

Autostart (`initramfs/p2000-autostart`, module-load helper only): a module with
`/sys/module/<name>` but no `initstate` (built in) is not insmodded; an empty load order is a
built-in group: only its device is waited for, status `bt built in` (`built in (device after
a wait)`, `failed (built in, no device)`). Kernels with the modules work as before.

`install/verify.sh` (NAND variant with the fragment): fragment applied as checked in;
BT/BT_RTL/BT_HCIUART(+SERDEV, 3WIRE, RTL)/SERIAL_IMX/MCTRL_GPIO/ECDH/DRBG built in; bt_init,
hci_register_dev, hci_uart_init, h5_serdev_probe, btrtl_setup_realtek, imx_uart_probe,
__start_builtin_fw in System.map; EXTRA_FIRMWARE and its directory; both firmware files
(pinned hashes) found in the Image; BT_DEBUGFS off; exactly the nine modules left out of the
groups; bt load order; BT_RFCOMM, USER_API_HASH/SKCIPHER still modules; the command line.
Result on the build in `kernel-boot/build/k612/install-mods/nand/` (MCU_TX=1): 549 ok, 1 FAIL
(`ark_addon_decide missing`: the OTA add-on driver work in progress, not this change).
Without the fragment the old checks apply (checked: same FAIL only).

### Expected effect [I]

Before: the autostart's bt step took 3.2 s (7.24–10.48 s): 12 insmods (bluetooth.ko 508 KB),
the 0.6 s reset wait in the H5 probe, link sync and the 1.05 s firmware download, all on the
path to `services-bt`. After: hci0 is probed during the kernel's start (reset wait beside the
UBI attach) and the firmware goes down in hci0's work queue while init, the state mount, the
LCD and the UI start; the bt step loads four small modules (~76 KB) and finds hci0.
Estimate: **about 2–3 s earlier `services-bt`** (and so LIVI's start), minus ~40–60 ms for
U-Boot reading and xz unpacking 171 KB more. Unmeasured; check `bt built in` and the uptime of
`Bluetooth: hci0: RTL: fw version` in dmesg on the first boot.

### Risks [U]

- **BT UART receive** while the firmware goes down during the UBI scan and init (interrupt
  receive, no DMA: `imx.ark_rx_dma` stays 0; patch 0011 counts H5 errors). Watch dmesg for H5
  resync/CRC lines and `hci0: command ... tx timeout` on the first boots.
- **Probe order**: imx probes at device_initcall (dmas is an optional supplier, fw_devlink
  not strict: no wait for dw_dmac, which stays a module); enable-gpios needs the built-in
  GPIO driver (it is). No DTS change needed: the serdev node exists in the spike DTS.
- **Firmware before any root**: built in, so it is found without the root or the modules
  image; the later `firmware_class.path` change does not matter (built-in is searched first).
- **hci0 auto-off**: with nobody managing it, hci0 powers off 2 s after setup and bluetoothd
  powers it on later. RTL8761B via H5 uses no runtime PM (WAKEUP_DISABLE), and setup is not
  repeated (no NON_PERSISTENT_SETUP quirk), so no second download is expected.
- **Boot regressions**: jitterentropy's start-up self-test now runs at boot (built in);
  the bluetooth/crypto initcalls add a few ms. The 0.6 s reset wait would block the init
  thread without `driver_async_probe=hci_uart_h5`. Use `initcall_debug` once if the kernel's
  start looks slower.
- **Margin** 57,743 B: the OTA add-on's initramfs growth comes out of the same space.

## 11. Room made, every module group built in (2026-12-07, offline)

Built and checked offline only; **nothing here has run on the unit.** Only the NAND-root
kernel changes (`install/nand-builtin.fragment`, the NAND branch of `install/inner.sh`);
the spike image is untouched and the install kernel only picks up the shared autostart's
new `hantro_bound` check.

### Steps [V: each built in its own volume `p2000-k612-src-opt`, NAND variant, MCU_TX=1]

Every step on top of the previous one; `zImage-install-nand-mcutx`, limit 4,063,232 B.
The first row is HEAD rebuilt (byte-identical to `kernel-boot/build/k612/install/nand/`).

| Step | zImage | change | spare |
| --- | ---: | ---: | ---: |
| HEAD (f1b6447f…, id a9990dce…; bt group built in) | 4,012,529 | | 50,703 |
| a. `p2000-mculisten` with nolibc | 3,784,449 | −228,080 | 278,783 |
| + i2c group | 3,788,857 | +4,408 | 274,375 |
| + audio group | 3,882,497 | +93,640 | 180,735 |
| + media group | 4,000,505 | +118,008 | 62,727 |
| c. + LD_DEAD_CODE_DATA_ELIMINATION | 3,930,441 | −70,064 | 132,791 |
| final (autostart `hantro_bound`, checks) | **3,929,209** | −1,232 | **134,023 (130.9 KiB)** |

Final: `zImage-install-nand-mcutx` 477dec74b79909a79d4f233304b915df3636169c7a24d218329824bdbf10831e,
`zImage-install-nand` ecb8719ea674ebe121fcbd4fb184d9eca234951b26aab77991d7bf40d3054eed (3,929,171 B),
kernel id **6a067e601774cf74f5b5a7d167621c486e1e29004821e4d9cb766ff2d6cc5ec1** (the root image
needs `usr/lib/p2000-kmod/6a067e60…/` from this build's `p2000-kmod-nand.tar`: four empty
groups, hostapd, p2000-mcu-ready, the id). verify.sh: VERIFIED (586 ok). The image is
83 KB smaller than HEAD's although it carries every group.

### a. The initramfs by compressed size [V: gzip -9 of each file]

| File | bytes | gzip |
| --- | ---: | ---: |
| /bin/busybox (Debian 1.35.0 busybox-static armel, 269 applets) | 1,853,924 | 994,208 |
| /bin/p2000-mculisten, static glibc (before) | 387,456 | 234,374 |
| /lib/firmware/rtw88/rtw8821c_fw.bin | 139,472 | 56,977 |
| /bin/p2000-ota (nolibc) | 37,556 | 24,794 |
| /init | 28,813 | 10,548 |
| /bin/p2000-statefs (nolibc) | 10,816 | 7,373 |
| /bin/p2000-mculisten, nolibc (now) | 8,820 | 6,326 |
| scripts (nand-root, autostart, wifi-watch, flash-carry, diag, addon-root, …) | | 2.6–8.4 K each |

`p2000-mcu-ready` (static glibc) and hostapd are not in the initramfs: they sit in the
modules image / the root's `p2000-kmod/<id>/bin`, so they cost the zImage nothing.

`kernel-boot/k419/tools/mculisten.c` has a `P2000_NOLIBC` block replacing what nolibc 6.12
lacks; the glibc path is unchanged (the glibc ARM build of the new source is byte-identical
to the spike's binary, 52ae3d9d…). In that block: line-buffered stdout (one write per line
as `setvbuf(_IOLBF)`), a printf subset with `%02x`/`%9.3f`, `clock_gettime64`,
`rt_sigaction` with BSD semantics (SA_RESTART, signal masked in its handler), termios through
TCGETS/TCSETS as glibc does it (cfmakeraw, CBAUD), a decimal `atof`, and `mmap2` with an
unsigned page offset — nolibc's `mmap` shifts a signed `off_t`, so 0xE4600000 (the GPIO bank)
would have failed and the reverse input would silently not be watched. Known differences:
`perror`/`strerror` print `errno=N`; `%9.3f` rounds via `x*1000+0.5` (a tie a few ulp away can
differ in the last digit of a time stamp).

`install/inner.sh` (NAND only) builds it, runs `tools/p2000-mculisten-test.py` on the host
build and, where the container executes ARM code (Docker Desktop binfmt here), on the ARM
binary, plus the new `tools/p2000-mculisten-compare.py` against the spike's glibc binary:
the same byte stream (keys with a repeat, status, version, overlay, radar, steering,
profile, end of announcements, unknown frame, junk, bad checksum, 7-byte pieces) with and
without `map=`; stdout (time stamps and pty name masked), stderr, exit code (seconds=3) and
FIFO bytes identical; usage and argument errors identical; only the `perror` text after a
failed open differs (allowed). SIGTERM/SIGINT end both with the same `done` line (checked by
hand). Output: `mculisten-test.txt`; verify.sh requires it and the binary (static ARM,
≤ 32 KiB, no glibc) in the initramfs. Not testable offline: the `/dev/mem` GPIO mapping
(no `/dev/mem` in the container; both builds take the "not watched" path there).

### b. BusyBox [proposal only, not applied]

Applets named by init (+ both patches), the autostarts, nand-root, addon-root, flash-carry,
diag, wifi-watch, p2000-state, stick-hygiene, hostapd-wait, p2000-root and the outer
scripts (a word match, so an upper bound with some prose hits): `[ [[ cat chmod chroot
clear cmp cp cpio cut dd df dirname dmesg du dumpleases echo false find free grep halt head
hostname id ifconfig init insmod kill last ln login ls mkdir mkfifo mount mv nc netstat od
pidof printf ps readlink reboot rm rmdir sed sh sha256sum sleep sort stat sync sysctl tail tar
time touch tr true udhcpd umount uname uptime w wc who yes` (69 of 269). A recovery shell over
SSH also wants at least `vi less ip route ping kill top mknod hexdump xxd strings losetup
ubinfo? chvt fbset`, and verify.sh relies on `ubirename` being the only UBI applet.
The ~200 others (archivers, editors, network daemons, `httpd`, `telnetd`, …) are unused here.
A trimmed static build would probably save 0.5–0.7 MB of gzip, but it needs BusyBox built
from source (a new pinned download and config; today the Debian binary is used as is), its
behaviour differs from Debian's patched applets, and a missing applet only shows up in a
recovery situation. Not done: the margin is met without it.

### c. LD_DEAD_CODE_DATA_ELIMINATION [V size; U boot]

−70,064 B with all groups built in (−45 KB measured in section 10 with fewer). Every object
is rebuilt with function/data sections and linked with `--gc-sections`. Offline evidence it
keeps what matters: the same 302 initcalls, 251 `__setup`, 345 `__param`, 8 `__of_table_`,
2 console initcalls and 7,881 exported symbols as the build without it (System.map), and
verify.sh's symbol checks pass. Exported symbols keep their code alive, so module support
(MODULES=y, still needed for ark-restart and the out-of-tree modules) limits the gain;
TRIM_UNUSED_KSYMS or MODULES=n would go further but break out-of-tree modules. **Needs a boot
on the unit** (EXPERIMENTAL in Kconfig; ARM support since 6.10).

### d. Other options [V]

No further option with clear evidence of being unused on the unit and a worthwhile saving.
Largest built-in areas (text+data of built-in.a): kernel 898 K, net/ipv4 438 K, net/core
396 K, mac80211 385 K, mm 380 K, media 341 K, bluetooth 334 K, ipv6 283 K, … — IPv6 (CarPlay's
link-local), SCSI/sd and VFAT (the stick), UBIFS, pstore, debugfs and the rest are all used or
required by verify.sh. Candidates looked at and kept: SND_VERBOSE_PROCFS (the audio research
reads `/proc/asound/card0/*/hw_params`), SND_PROC_FS (the autostart reads
`/proc/asound/cards`), SND_SUPPORT_OLD_API and SND_JACK_INPUT_DEV (a few KB at most).

### Chosen set: everything [V]

`install/nand-builtin.fragment` now also builds in: i2c (`I2C_DESIGNWARE_CORE/_PLATFORM`,
`I2C_CHARDEV`), audio (`DW_DMAC_CORE/DW_DMAC`, `SOUND`, `SND`, `SND_TIMER`, `SND_PCM`,
`SND_DMAENGINE_PCM`, `SND_SOC`, `SND_SIMPLE_CARD(_UTILS)`, `SND_SOC_ARK1668_I2S/_DAC/_ADC`;
`REGMAP_I2C` and `SND_SOC_I2C_AND_SPI` follow), media (`MEDIA_SUPPORT`, `VIDEO_DEV`,
`V4L2_MEM2MEM_DEV`, `V4L2_H264/VP9/JPEG_HELPER`, `VIDEOBUF2_*`, `VIDEO_HANTRO(_ARKMICRO)`),
and `LD_DEAD_CODE_DATA_ELIMINATION`. All four groups have an empty load order and
SHA256SUMS; the only `=m` left are `I2C_GPIO`/`I2C_ALGOBIT` (the spike's i2c-gpio tree; the
node is disabled here). Margin 134,023 B, above the 64 KiB target by 68 KB.

Probe dependencies checked in the device tree and sources: dw_dmac and the DesignWare i2c
register at `subsys_initcall`, before the device_initcall drivers that use them (I2S DAIs ask
for DMA channels; fw_devlink orders imx after dw_dmac too, and imx keeps `ark_rx_dma=0`, so no
change in its receive path). Clocks are fixed-clocks (built in); no regulators or firmware.
Hantro's probe checks the decoder's clock gates (sys 0x44 bit 9, 0x4c bit 3, 0x50 bit 22),
which the cold-boot fixups open at postcore. i2c@e4300000 has alias i2c0 → `/dev/i2c-0` as
before; one sound card (simple-audio-card "ARK-SDDAC") → card 0 as before; hantro is the
only V4L2 device → `/dev/video0` and `/dev/media0`. No module parameter was ever passed (the
autostart's `insmod` has none); the runtime-writable ones (`snd_soc_ark1668_i2s.adcr0`,
`hantro_vpu.ark_*`) stay under `/sys/module/<name>/parameters/` for built-in code.

Autostart (`initramfs/p2000-autostart`): the media group's readiness was "hantro_vpu in
/proc/modules", which a built-in driver never is; it now also accepts the vdec device bound to
the built-in driver (`hantro_bound`: `/sys/bus/platform/drivers/hantro-vpu/*.vdec`).
Without it the media step would have waited 10 s and reported `failed (built in, no device)`.
i2c (`/dev/i2c-0`), audio (`SDDAC` in `/proc/asound/cards`) and bt (`hci0`) checks work
unchanged. The harnesses replace `group_ready`, so `hantro_bound` itself is only checked on
the unit (status line `media built in`).

verify.sh (NAND with the fragment): every group's modules in `builtin-dropped.txt` (42),
all four groups empty, the configs above `=y`, their probe/init symbols in System.map, the
media core allowed in, LD_DEAD_CODE_DATA_ELIMINATION on, the nolibc listener and its tests.
The install variant (rebuilt in the same volume) is still VERIFIED with the old checks.

Tests (container `p2000-k419:0.3`, worktree): initramfs/autostart-test.sh 37 ok / 0 failed,
install/autostart-test.sh 48 / 0, init-test.sh 22 / 0, nand-test.sh 103 / 0, wifi-test.sh
29 / 0. The shared test's "audio cap" case failed once in 4 runs on HEAD's files as well
(timing-dependent, not from this change).

### Expected boot effect [I]

- No insmod at all after `/init`: the audio step (~0.8 s of module loading on the single
  CPU) and the media step (~2.6 s, hantro and the V4L2 stack) disappear from the time LIVI
  starts and the phone connects; `services-audio` can start PipeWire as soon as its other
  conditions hold, and the decoder is there before the phone's SETUP without the media-wait.
- Cost at boot: the extra initcalls and probes (ALSA/ASoC core, card bind, dw_dmac, i2c,
  V4L2/media core, hantro's register check) — a few ms each, inside the kernel's start before
  `/init`; `initcall_debug` once would show them.
- The zImage is 83 KB smaller than HEAD's (U-Boot reads less) and the initramfs cpio 381 KB
  smaller (2,618,368 → 2,236,928; gzip in the Image 1,382,532 → 1,152,335), but the
  decompressed Image grows by 1.05 MB (11,014,864 → 12,065,616: the group code that the
  modules used to bring) — the xz decompressor writes ~10% more, estimated a few tens of ms;
  the same RAM the loaded modules used before, now from the start.
- Unmeasured: compare `p2000-boot-times` and the autostart status (`audio built in`,
  `media built in`) with the last measurement (research/carplay-startup.md).

### Risks / unit checks [U]

1. **DCE boot**: first boot of a `--gc-sections` kernel; if it hangs early, rebuild without
   the last fragment line (−70 KB still leaves 62.7 KB, just under the target).
2. **Audio at boot**: the card binds before user space; check `/proc/asound/cards`, a CarPlay
   call (capture) and music, `adcr0` still applied at capture start.
3. **Hantro at boot**: check `media built in`, `/dev/video0` name, first picture; the gates
   check fails with `-ENODEV` if a boot path ever skips the cold-boot fixups.
4. **mculisten**: keys, reverse/steering/radar lines and `/var/log/mcu.log` as before; the
   GPIO 5 reverse input "watched" (the mmap2 path).
5. **Root image**: must carry `usr/lib/p2000-kmod/6a067e60…/` (the new kernel id), or the
   autostart refuses the modules dir (hostapd, p2000-mcu-ready, firmware path).
