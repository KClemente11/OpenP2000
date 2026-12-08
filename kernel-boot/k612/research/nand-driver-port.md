# NAND controller driver for Linux 6.12: port research

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Recorded 2026-11-23. Offline research only: nothing was run on the unit, nothing
was built. "Verified" below means read from a file or a command output on the
workstation; "inferred" means a conclusion not yet checked on hardware.

Sources used:

- Limcet 4.19 tree, commit `fee2b89efd2a` (Docker volume `p2000-k419-src`,
  `/src419/repo/linux`).
- ArkMicro SDK clone with U-Boot (`.local/research/linux-arkmicro` in the main
  checkout, origin `Wh1terat/linux-arkmicro`), local and ignored.
- Stock kernel `kernel-boot/build/vendor/Image` (decompressed 3.4.0 #396,
  load address 0x80008000) with the symbol list in
  `validation/mcu-soc-protocol-20261119/kernel/kallsyms.txt` (main checkout).
- Stock survey of the unit, `validation/hw-survey-20261116/` in the worktree
  `limcet-p305-kernel-upgrade-52107e` (`survey.txt`, `U-boot-Env.bin`).
- The vendor update package and the root filesystem extracted from it (local
  copies; not in this repository).
- Linux 6.12.118 source (Docker volume `p2000-k612-src`).

## 1. The Limcet 4.19 driver

### Verified

| Item | Value | Where |
| --- | --- | --- |
| File | `drivers/mtd/nand/raw/ark_nand.c`, 1027 lines, 29 kB | Limcet tree |
| Kconfig | `MTD_NAND_ARKMICRO`, tristate, depends on `ARCH_ARKMICRO` | `drivers/mtd/nand/raw/Kconfig:564` |
| Makefile | `ark_nand.o` | `drivers/mtd/nand/raw/Makefile:60` |
| DT binding document | none (`Documentation/devicetree/bindings/mtd` has no ARK file) | Limcet tree |
| DT node | `nfc: nand@ec000000`, `compatible = "arkmicro,ark-nand"`, `reg = <0xec000000 0x1000>`, `interrupt-parent = <&vicl>`, `interrupts = <16>`, `max-chips = <1>`, `nand-bus-width = <8>`, `nand-ecc-mode = "hw_syndrome"`, `nand-on-flash-bbt` | `arch/arm/boot/dts/ark1668.dtsi:441` |
| Board override | P305 deletes `nand-on-flash-bbt` | `ark1668_limcet_p305.dts:442` |
| Clocks, DMA, reset, pinctrl in the node | none. `pinctrl_nand` exists (bank 1 pins 7..20: data, CLE, ALE, REn, WEn, RB0, CEn0) but no ARK board references it | `ark1668-pinctrl.dtsi:89` |
| Partitions in DT | none; `mtd_device_register(mtd, NULL, 0)` | `ark_nand.c:869` |

What the driver implements (all from `ark_nand.c`):

- **Legacy style.** `select_chip`, `dev_ready`, `cmd_ctrl`, `read_buf`,
  `write_buf` on the chip (lines 855-859), the framework's default `cmdfunc`,
  and `ecc.hwctl` / `ecc.calculate` / `ecc.correct` with own `read_page`,
  `write_page`, `read_oob` (lines 530-535). No `exec_op`. It already has
  `nand_controller_ops.attach_chip` (line 944) and `mtd_ooblayout_ops`.
- **Registers.** Command to `rNAND_CLE_WR` (0x04), address to `rNAND_ALE_WR`
  (0x08), both with `writeb`. Single bytes (ID, status) are read with the
  default `read_byte` from `IO_ADDR_R = rNAND_STATUS_RD` (0x10). Bulk data are
  32-bit words on `rNAND_DATA` (0x14) for raw access and on `rNAND_RX_FIFO`
  (0x1c) / `rNAND_TX_FIFO` (0x18) when `len >= ecc.size`, after a start pulse
  on `rNAND_RDBLK_START` / `rNAND_WRBLK_START`. Ready is bit 6 of
  `rBCH_NAND_STATUS` (0x280).
- **ECC.** Hardware BCH, selected in `rBCH_CR` (0x27c) bits 4..6. For 64-byte
  OOB: 1024-byte step, 13 ECC bytes per step, "7-bit" (line 537). For OOB of
  128 or more: 512-byte step, 42 bytes, 24-bit. Data are not interleaved: the
  page is read step by step with `NAND_CMD_RNDOUT` jumps to the ECC bytes in
  OOB after each step (lines 350-376).
- **OOB layout (64-byte OOB).** ECC at offset 3, 13 bytes per step (3..28);
  free 32..63 (lines 493-517). Bytes 0..1 are the bad-block marker.
- **Bad-block table.** Flash BBT only with `nand-on-flash-bbt`; then the
  descriptors are "no OOB" (pattern in the data area) and have no
  `NAND_BBT_WRITE` (lines 903-931). P305 removes the property, so the table is
  a RAM scan of the factory markers at every boot.
- **DMA.** None. `rNAND_DMA_CTRL` is defined and never used. All I/O is
  programmed, 32 bits at a time.
- **Interrupt.** Requested, handler empty (line 115). All waits are busy loops
  on status registers without a timeout (lines 168, 196, 204-207, 278).
- **Randomizer, boot area.** No randomizer. No special handling of the boot
  area in the kernel driver.
- **Controller set-up.** None: `rNAND_CR` (timing, chip enable) is never
  written and no clock is requested. The driver relies on the bootloader.
- **Error reporting.** `read_page` ignores the result of `ecc.correct` and
  returns 0; `mtd->ecc_stats` is never updated (lines 365, 392). An
  uncorrectable page gives a `pr_err` and nothing else.
- **Encoder read-out.** `calculate` copies 4 words (16 bytes) for a 13-byte
  code (lines 210-234), so each step writes 3 bytes past its ECC area. With two
  steps the last spill lands in OOB 29..31, which the layout leaves unused.

Limcet's changes against the ArkMicro SDK driver (901 lines, diffed): ECC for
64-byte OOB changed from 23 bytes / 13-bit to 13 bytes / 7-bit with ECC at
offset 3; own `read_oob` (the generic syndrome one read the wrong column and
produced 417 false bad blocks); BBT descriptors without write. Their state per
`docs/KERNEL_419.md:40`: a correct bad-block scan, no page reads or UBI attach
shown.

### Vendor U-Boot (SDK source), verified in `u-boot/drivers/mtd/nand/ark_nand.c`

- Same register sequence as the kernel driver.
- `ark_nand_hw_init` writes `rNAND_CR` with timing fields (line 968).
- Normal ECC for 64-byte OOB in this SDK version: 1024 / 13-bit / 23 bytes, ECC
  at OOB 18..63, free 2..17 (lines 71-78, 1020). An older layout, 7-bit with
  ECC at 3..28 and free 32..63, is present under `#if 0` (line 52).
- **Bootstrap ECC**: command `switchecc 1` selects 512-byte steps, 7-bit,
  13 bytes x 4 at OOB 3..54, free 56..63 (lines 61-68, 1115-1135). This is the
  format the boot ROM reads; it differs from the normal format.

Inferred: on our unit at least S-Loader is stored in the bootstrap format, so
it will not decode with the normal ECC under any kernel. Which of mtd0..mtd2
use it is not verified. It does not matter for the port: those partitions are
never written and are compared raw (data + OOB) only.

## 2. What stock 3.4 uses on this unit

### Verified from the unit survey (`survey.txt`, 2026-11-16)

- Driver name `ark1680-nand`, registers `ec000000-ec0002ff`, IRQ 16 on the VIC
  as `ark_nfc`, interrupt count 0 (the driver polls).
- Partitions come from the kernel command line, which U-Boot builds from its
  environment (`setbootargs` uses `${mtdparts}`; decoded from `U-boot-Env.bin`):
  `mtdparts=ark1680-nand:128k(S-Loader),512k(U-boot),512k(U-boot_back),256K(U-boot-Env),256K(arkdata),4m(kernel),106m(rootfs),6m(userdata),512K(bootlogo),3m(bootanimation),3m(reversingtrack),256K(Unicode)`
  with `ubi.mtd=6 root=ubi0:rootfs rootfstype=ubifs rootwait ro`.

| mtd | Name | Offset | Size |
| --- | --- | --- | --- |
| 0 | S-Loader | 0x0000000 | 0x0020000 |
| 1 | U-boot | 0x0020000 | 0x0080000 |
| 2 | U-boot_back | 0x00a0000 | 0x0080000 |
| 3 | U-boot-Env | 0x0120000 | 0x0040000 |
| 4 | arkdata | 0x0160000 | 0x0040000 |
| 5 | kernel | 0x01a0000 | 0x0400000 |
| 6 | rootfs | 0x05a0000 | 0x6a00000 |
| 7 | userdata | 0x6fa0000 | 0x0600000 |
| 8 | bootlogo | 0x75a0000 | 0x0080000 |
| 9 | bootanimation | 0x7620000 | 0x0300000 |
| 10 | reversingtrack | 0x7920000 | 0x0300000 |
| 11 | Unicode | 0x7c20000 | 0x0040000 |

  Sizes are from `/proc/mtd`; offsets are the running sum. End of the last
  partition: 0x7c60000 (124.375 MiB). Erase size 0x20000 everywhere.
- U-Boot environment: `nand_writesize=800`, `nand_oobsize=40`,
  `nand_erasesize=20000` (2048 / 64 / 128 KiB).
- UBI: `ubi0` on mtd6, 848 PEBs, LEB 126976, min I/O 2048, 0 bad PEBs, 8
  reserved, max erase count 3, one volume. `ubi1` on mtd7, volume `userdata`,
  mounted on `/data` read-write with `sync`. Root is mounted read-only.
- `/dev/mtd0..11` and `/dev/mtd0ro..11ro` exist. There is no device for the
  whole chip.

### Verified from the stock kernel binary

Disassembly of `ark1680_nand_probe` (0x80322584) and its data:

- `ecc.mode = 3` (hardware syndrome in 3.4), `ecc.size = 1024`. For 64-byte
  OOB: `ecc.bytes = 13`, `rBCH_CR = 0x181` (sector mode, sector length, BCH
  select 0 = 7-bit, enable). For OOB of 128 or more: 42 bytes, `rBCH_CR = 0x1a1`.
- ECC layout for 64-byte OOB at 0x80617a48: `eccbytes 13`, positions 3..28,
  `oobfree {32, 32}`.
- `ark_nand_init` (0x80322350) writes `rNAND_CR = 0x006fffff`. The probe does
  not touch a clock or the pin mux.
- `bbt_options |= 0x20000` (flash BBT) and `options |= 0x300` (no sub-page
  write). BBT descriptors at 0x80618250 / 0x80618294: options 0x2392
  (last block, create, write, 2 bits, version, per chip), pattern `Bbt0` /
  `1tbB` in OOB at offset 55, version at 59, `maxblocks 4`.
- `ark_nand_read_page_syndrome` (0x80321fdc) has the same sequence as Limcet's
  and also returns 0 whatever `correct` returned. `ark_nand_correct_data`
  (0x80322424) matches Limcet's bit for bit in logic (status bit 1 = clean,
  bit 2 = uncorrectable, else up to 4 result words with two 14-bit positions).
- Partition registration: `mtd_device_parse_register` with the platform data's
  table as fallback, so the command line wins.
- A chip table `NandFlashArray` (0x80471660) lists 14 supported parts, all
  2048-byte page: Samsung K9F1G08U0C/E/F, ESMT F59L1G81LA, Hynix HY27UF081G2A,
  Toshiba TC58NVG0S3E/H, TC58BVG0S3H, TC58NVG1S3H, Winbond W29N01GV/HV, FMND1G,
  Macronix MX30LF1G18AC, SCN01SA1T1AI7A.

Consequences (inferred from the above):

- Limcet's format (1024 / 13 bytes / 7-bit, ECC at 3, free 32..63) is the stock
  3.4 format. The SDK's 13-bit variant is not what this unit has.
- Stock keeps a flash BBT with the pattern in OOB, in the last 4 blocks of the
  chip, and may write it. Limcet's comment that stock always rescans does not
  hold for this kernel. Limcet's "no OOB" descriptors would not find the stock
  table.
- A read under stock that is uncorrectable still returns data and success.
  A stock `dd` dump therefore cannot flag an ECC failure by its exit code.

### Verified from the stock images

- `rootfs.img`: 100925440 bytes = 770 PEBs of 131072; EC header
  `vid_hdr_offset 2048`, `data_offset 4096`; volume table record 0: `rootfs`,
  dynamic, 768 reserved PEBs, autoresize flag set (cleared on the unit at first
  attach, inferred from `avail_eraseblocks 0`).
- Vendor package holds `Nboot.bin`, `Stepldr.bin`, `uboot.bin`,
  `uboot-env.bin` (4096 bytes), `zImage`, `rootfs.img`, `userdata.img`,
  `ARKSDLDR.bin`. It has no image for bootlogo, bootanimation, reversingtrack,
  Unicode or arkdata, so those cannot be restored from the package.
- Stock userspace has `dd`, `hexdump`, `devmem`, `flashcp`, `flash_eraseall`,
  `ubiattach`, `ubidetach`, `ubimkvol`, `ubirmvol`, `ubirsvol`, `ubirename`,
  `ubiupdatevol`, `fw_printenv`. It has **no `nanddump`**, `nandwrite`,
  `mtdinfo` or `ubinfo`.
- `etc/rc.d/rcS:25-58`: stock erases and re-creates userdata (mtd7) when
  `factory_reset=1` or when `/data` fails to mount twice.
- `etc/fw_env.config` points to `/dev/mtd3` at offset 0x120000, which is
  outside the 0x40000 partition. Not relied on here.

### Missing evidence and the read-only command that would give it

Do not run these without the user's go-ahead; none writes.

| Missing | Command on stock |
| --- | --- |
| Chip ID and name | `dmesg \| grep -i -E "nand\|bbt\|bad"` right after boot (the survey's ring buffer had already wrapped) |
| Chip size, OOB size, ECC strength as the kernel sees them | `cat /sys/class/mtd/mtd0/{size,erasesize,writesize,oobsize,subpagesize,type,flags}`; `ecc_strength` if the file exists |
| Bad blocks | same `dmesg` lines; `cat /sys/class/ubi/ubi*/bad_peb_count` |
| Live controller state | `devmem 0xec000000` (`rNAND_CR`), `devmem 0xec00027c` (`rBCH_CR`), `devmem 0xec00028c` (interrupt mask). Only these three; the data and FIFO registers must not be read |
| OOB contents, BBT blocks, bootstrap format | needs a static ARMv7 `nanddump` (mtd-utils) run from `/tmp`: `nanddump -o -n -f - /dev/mtdNro` |
| The tail beyond 0x7c60000 (BBT lives there if the chip is 128 MiB) | not reachable from stock: no whole-chip device. Only the 6.12 driver can read it |

## 3. Raw NAND API, 4.19 to 6.12

Verified in the 6.12.118 source (`include/linux/mtd/rawnand.h`,
`drivers/mtd/nand/raw/nand_base.c`):

- Legacy hooks were not deleted; they moved to `struct nand_legacy`
  (`chip->legacy`, `rawnand.h:1163`): `IO_ADDR_R/W`, `select_chip`,
  `read_byte`, `read_buf`, `write_buf`, `cmd_ctrl`, `cmdfunc`, `dev_ready`,
  `waitfunc`, `chip_delay`. The core still calls `legacy.cmdfunc` when
  `exec_op` is absent (`nand_base.c:1369`). New drivers are expected to
  implement `nand_controller_ops.exec_op`.
- All hooks take `struct nand_chip *`, not `struct mtd_info *`.
- `ecc.mode` is gone. ECC is described by `ecc.engine_type`
  (`NAND_ECC_ENGINE_TYPE_ON_HOST`) and `ecc.placement`
  (`NAND_ECC_PLACEMENT_OOB` / `_INTERLEAVED`). The DT property is
  `nand-ecc-engine` / `nand-ecc-placement`; `nand-ecc-mode = "hw_syndrome"` is
  the old spelling.
- Core helpers replace open-coded commands: `nand_read_page_op`,
  `nand_change_read_column_op`, `nand_read_data_op`, `nand_prog_page_*_op`,
  and `nand_check_erased_ecc_chunk` for erased pages.
- `nand_scan(chip, n)`; `nand_release` is replaced by
  `mtd_device_unregister` + `nand_cleanup`; platform `remove` returns void.
- `attach_chip` and `setup_interface` live in `nand_controller_ops`.
  `setup_interface` is optional; without it the chip stays in timing mode 0
  from the core's point of view and the controller keeps whatever `rNAND_CR`
  holds.
- `mtd_ooblayout_ops` is unchanged from 4.19.
- Chip nodes are expected as a child `nand@0` of the controller node; flash
  node on the controller itself still works through `nand_set_flash_node`.

### Port estimate

Two routes. Both are small; the risk is in the on-flash format and the
hardware details, not in the amount of code.

**A. Legacy hooks kept (`chip->legacy`).** Mechanical: change signatures,
move the five hooks under `legacy`, set `engine_type`, `nand_scan`,
`nand_cleanup`. About one day. Result about 500 lines if the four copies of
the aligned/unaligned word loops (350 lines today) are folded into one.
Reproduces exactly the sequences already shown to work for the bad-block scan.
Not acceptable upstream, fine for us.

**B. `exec_op`.** Rewrite of the command path, the rest carries over.

| Part | Fate | Rough size |
| --- | --- | --- |
| Register map, BCH constants | carry over | 60 |
| `enable_hwecc`, `calculate_ecc`, `correct_data` | carry over as private helpers; add timeouts; count ECC bytes | 150 |
| `read_buf` / `write_buf` | rewrite as one word-FIFO helper each | 60 |
| `select_chip`, `cmd_ctrl`, `dev_ready` | replaced by `exec_op` (CMD to 0x04, ADDR to 0x08, DATA, WAITRDY poll with timeout) | 120 new |
| `read_page`, `read_oob`, `read_page_raw` | rewrite with `nand_read_page_op` + `nand_change_read_column_op`; report `max_bitflips`, update `ecc_stats`, handle erased pages | 130 |
| `write_page`, `write_oob`, erase | rewrite; absent in the read-only stage | 80 |
| OOB layout, BBT choice, `attach_chip` | carry over, adjust | 60 |
| Probe, remove, DT | rewrite (devm, child node, partitions, read-only flag) | 100 |

Total about 600-750 lines, 2-4 days including the comparison tooling.

Detail that route B must keep: single bytes (READID, STATUS, parameter page)
come from register 0x10 one byte per read, bulk data from 0x14 one 32-bit word
per read. A short `DATA_IN` served from 0x14 would consume whole words.
Whether 0x10 and 0x14 are interchangeable is not known.

Recommendation: route A for the read-only proof (fewest unknowns), then
route B once the format is proven against the dump.

Additions needed on either route, absent from Limcet's driver:

1. Timeouts on every busy loop (`readl_poll_timeout`). One Cortex-A5 and no
   console: an endless loop is a dead unit until power cycle.
2. Real ECC accounting: `-EBADMSG` counted in `ecc_stats.failed`, corrected
   bits counted, `max_bitflips` returned. UBI depends on it.
3. Erased pages: check with `nand_check_erased_ecc_chunk` before reporting a
   failure. What the BCH decoder reports for an all-0xff step is unknown.
4. `NAND_NO_SUBPAGE_WRITE`, so UBI computes VID header offset 2048 and LEB
   126976 as stock does.
5. `rNAND_CR = 0x006fffff` at probe (the stock value), so a cold boot does not
   depend on what U-Boot left.
6. MTD name `ark1680-nand` and `CONFIG_MTD_CMDLINE_PARTS`, so U-Boot's
   unchanged `mtdparts=` and `ubi.mtd=6` work at a cold boot. Master device
   not exposed as a partition, to keep mtd0..11 numbering.

## 4. Staged bring-up

Standing rule, enforced in the DT/partition flags and never lifted:
mtd0..mtd3 (S-Loader, U-boot, U-boot_back, U-boot-Env) are read-only. arkdata
and kernel stay read-only until the install step proper.

Every stage runs from RAM through kboot; a power cycle returns to stock.
Results go to the screen and the USB stick, since there is no console.

### (0) Reference dump from stock

- Stream, do not store on the unit: for N in 0..11,
  `ssh unit 'dd if=/dev/mtdNro bs=131072' > mtdN.bin` on the workstation.
  124.375 MiB in total. Take each twice and compare hashes on the workstation.
  mtd7 is mounted read-write and may differ between passes; for a stable copy
  stop the stock UI and unmount `/data` first, or accept mtd7 at file level
  only.
- After the dump, `dmesg` for ECC messages: stock returns success on an
  uncorrectable page (section 2), so the exit code proves nothing.
- With a static `nanddump` in `/tmp`: `nanddump -o -n -f - /dev/mtdNro` for a
  raw data+OOB copy (2112 bytes per page). This is the only copy that shows
  the ECC bytes, the bootstrap format of mtd0 and the bad-block markers.
- Record chip ID, sysfs geometry and the three controller registers
  (section 2 table).
- Keep the dump private and off the repository (it contains per-unit data).

### (a) Read-only driver

- No program or erase path compiled in: `write_page` / `write_oob` return
  `-EROFS`, erase and `SEQIN` / `PAGEPROG` / `ERASE1` are rejected in the
  command path, `MTD_WRITEABLE` cleared on the master, every partition
  `read-only`.
- No flash BBT (`nand-on-flash-bbt` absent): RAM scan only, nothing persisted.
  `block_markbad` is blocked by the same guard.
- First run stops after `READID` and geometry and reports them. Compare with
  the stock record. Only then let the scan and page reads run.

### (b) Geometry and ECC proof against the dump

- Per-block SHA-256 of every `/dev/mtdNro` against a manifest made from the
  stock dump (about 995 blocks). Expect mtd3..6 and 8..11 identical; mtd7
  identical if it was unmounted on both sides; mtd0..2 judged raw only if they
  use the bootstrap format.
- Raw data+OOB compare for a sample of blocks per partition: proves the OOB
  offset, the marker position and that no column is shifted.
- ECC statistics: zero uncorrectable; corrected count plausible and stable
  over two passes.
- Erased pages: read known free PEBs; they must return 0xff and no error.
- Negative test in RAM: flip bits in a copy of a raw page and feed the
  software check, or read with a deliberately wrong layout, to show that a
  wrong format is detected and not silently accepted.
- Read the tail 0x7c60000..end and locate the stock BBT (`Bbt0` at OOB 55).

### (c) UBI and UBIFS read-only

- `ubiattach -m 6`: UBI goes read-only on a read-only MTD. Check PEB count
  848, LEB 126976, VID offset 2048, volume `rootfs`, no new bad PEBs, erase
  counters equal to stock.
- `mount -t ubifs -o ro ubi0:rootfs`, then a file-by-file manifest
  (path, mode, size, SHA-256, link target) against the same manifest made
  under stock, and against the image extracted from the vendor package.
- Userdata: unmount `/data` and `ubidetach -d 1` under stock before the kboot
  jump, so the volume is clean. Whether a UBIFS that needs recovery mounts on
  a read-only UBI is not verified.

### (d) Writes, scratch area only

- Candidate scratch area: the unpartitioned blocks from 0x7c60000 up to the
  last 4 blocks (stock BBT), about 25 blocks if the chip is 128 MiB. No stock
  partition covers them. To confirm in stage (b): they are erased and unused.
- Second choice: userdata (mtd7). Stock and the updater can both re-create it,
  but SSH provisioning is lost and must be redone.
- Not suitable: bootlogo, bootanimation, reversingtrack, Unicode, arkdata.
  The vendor package cannot restore them.
- Enable erase and program for that range only (separate partition, everything
  else still read-only). Erase one block, write a pattern, read back raw and
  corrected. Then boot stock and read the same block with `nanddump`: stock
  must decode it without error, and the ECC bytes must sit where stock puts
  them, including what lands in OOB 29..31.
- Then UBI: format the scratch range, create a volume, UBIFS mount, write,
  power cycle, verify. Only after that consider userdata, then the install.

## 5. Risks and unknowns, ranked

1. **Hang without a console.** Unbounded polling loops in the inherited code.
   Fix before the first run.
2. **Silent bad reads.** Stock and Limcet both ignore the ECC result. If the
   port keeps that, a wrong format still "works". Fix before the first run;
   the dump comparison is the check.
3. **Erased-page behaviour of the BCH decoder** is unknown. It decides whether
   UBI attaches cleanly. Read-only test in stage (b).
4. **Flash BBT.** Stock may write it; ours must never write one in a different
   format. RAM scan only until the stock table has been read and understood.
5. **Write format identity** (encoder byte order, the 16-byte read-out for a
   13-byte code, OOB 29..31). Not checkable until stage (d); the stock
   `calculate_ecc` (0x80321ea4) has not been disassembled yet.
6. **Chip identity.** ID, real size and required ECC are not recorded. The
   tail region and the scratch plan depend on 128 MiB.
7. **Controller state at cold boot.** Through kboot the stock kernel's
   `rNAND_CR`, pin mux and clock are inherited. At a cold boot only U-Boot's
   remain. Pin mux and clock for NAND are not in any ARK DT node.
8. **Bootstrap-format partitions.** Normal ECC reads of mtd0 (possibly
   mtd1..2) may report errors. Harmless while they are read-only, but the
   driver must not react (no mark-bad, no scrub).
9. **Byte versus word data register** on the `exec_op` route.
10. **UBIFS read-only mount of an unclean userdata**: not verified.

## First three steps

1. With the user's go-ahead, take the stock reference: boot log lines for
   NAND, sysfs geometry, the three register reads, `dd` of mtd0..11 streamed to
   the workstation twice, and a file manifest of `/` and `/data`. Build a
   static `nanddump` for the raw+OOB copy.
2. Write the read-only route-A driver for 6.12 with the six additions of
   section 3, the stock partition table and every partition read-only. Offline
   check first: a small host program that decodes the raw+OOB dump with the
   layout of section 2 (page, OOB offsets, marker) to confirm the layout
   before any run on the unit. Disassemble stock `calculate_ecc` and
   `enable_hwecc` and diff against Limcet's.
3. First kboot run, read-only: READID and geometry report only; second run the
   per-block hash compare of stage (b). No UBI attach before that passes.

## Not verified

- Chip manufacturer, ID and total size on this unit.
- Any page read through Limcet's driver on real hardware.
- Which partitions use the bootstrap ECC format.
- Erased-page decoder behaviour; write-path equality with stock.
- Location and state of the stock flash BBT on this unit.
- NAND clock gate and pin mux ownership at cold boot.
- That the vendor updater runs without a working kernel in flash
  (see `docs/KERNEL_612.md`, "Installing on the unit").
- BBT flag names for 0x2392 and option bits 0x300 / 0x20000 were decoded from
  memory of the 3.4 headers, not from a 3.4 source tree.

## 6. Read-only driver, checkers and stock dump tool (2026-11-23, offline)

Added 2026-11-23, later the same day as sections 1-5. Still offline: nothing
ran on the unit. New here: code was written and built
(`kernel-boot/k612/nand/`, see its `README.md`), the stock driver was
disassembled further, and the reference partition images taken from stock
that day were checked. Sections 1-5 are unchanged; where this section
corrects them it says so.

### 6.1 Stock 3.4 driver: further disassembly

Verified in `kernel-boot/build/vendor/Image` (sha256 `5cb0f674...9eb627`,
VA = file offset + 0x80008000), symbols from the `kallsyms.txt` named at the
top of this note:

| Function | Address | What it does |
| --- | --- | --- |
| `ark_nand_read_buf` | 0x80321798 | Every word comes from register 0x14 (`NAND_DATA`): loads at 0x80321840, 0x80321860, 0x803218a0, 0x803218c0, 0x803218f8, 0x80321938. Register 0x1c (`RX_FIFO`) is never read. A length that is not a multiple of 4 costs one more word. |
| `ark_nand_enable_hwecc` | 0x80321cfc | Mode 0 (read): `BCH_CR \|= 0x100`, `\|= 4`, `&= ~4`, `\|= 3`. Mode 1 (write): the same with bit 3. Any other mode (2 = READSYN) returns at once (0x80321d14). No write to 0x24 (`RDBLK_START`) or 0x20. |
| `ark_nand_read_page_syndrome` | 0x80321fdc | Per step: `hwctl(0)`, `read_buf(1024)`, `hwctl(2)`, `cmdfunc(RNDOUT, writesize + ecc.prepad + i*13)`, `read_buf(13)`, `correct()`, `cmdfunc(RNDOUT, next step)`. Then `BCH_INT = 1`, `BCH_CR &= ~1`; if `ecc.prepad != 0`, `RNDOUT` to `writesize` and `read_buf(oob_poi, 64)`. Returns 0. The ECC offset in OOB is `ecc.prepad` (chip + 0x1bc). |
| `ark_nand_read_page_raw_syndrome` | 0x80321fa4 | `read_buf(buf, writesize)`, `read_buf(oob_poi, oobsize)`, return 0. |
| `ark_nand_read_oob_syndrome` | 0x803221c8 | If `sndcmd`: `cmdfunc(0x50 READOOB, 0, page)`; `read_buf(oob_poi, oobsize)`. |
| `ark_nand_select_chip` | 0x803216a4 | `-1`: `cmd_ctrl(NONE, 0x80)`. `0..3`: `NAND_CR` bits 23-24. |
| `ark_nand_hwcontrol` | 0x8032170c | ctrl 0x83: latch = regs+4; 0x85: regs+8; 0x80: regs+0x14; then one `strb`. |
| `ark1680_nand_probe` | 0x80322584 | `IO_ADDR_R = regs+0x10`, `IO_ADDR_W = regs+0x14`, `chip_delay = 65` (0x803226d0), hooks for `cmd_ctrl`, `select_chip`, `read_buf`, `write_buf`, `verify_buf`; **no `dev_ready`** (no store to chip+0x30); `nand_scan_ident(mtd, 4)`; `BCH_INT_MASK = 0xf` (0x803228d4). |

Consequences:

- **Correction to sections 1 and 2.** Stock does not run the sequence Limcet's
  driver is built with. Stock is the variant Limcet's source keeps under
  `#ifdef USE_DATA_INTERFACE` (`ark_nand.c:94`, commented out): data through
  `NAND_DATA`, no block start, no wait for `NAND_INT_DECODE_END`. Limcet's
  build reads through `RX_FIFO` after `RDBLK_START`. The new driver follows
  stock.
- Stock never looks at the ready bit: after a read command it waits a fixed
  65 us (3.4 `nand_command_lp` without `dev_ready`). Whether bit 6 of
  `BCH_NAND_STATUS` is a usable ready flag is known only from Limcet's code.
- After any page read stock leaves `BCH_CR = 0x182`; raw and OOB reads run in
  that state (inferred from the writes above; the register has not been read).

Linux 3.4 `mtdchar` (mainline 3.4 source in the Docker volume
`p2000-kmod34-tree`, `drivers/mtd/mtdchar.c`; the vendor binary has the same
function names but was not compared line by line):

- line 93: a read-only node (odd minor) cannot be opened for writing;
- `MEMREADOOB` (line 768, `mtdchar_readoob`) has no write-permission test and
  reads through `ecc.read_oob`, i.e. `ark_nand_read_oob_syndrome`;
- `MTDFILEMODE` (line 977) only sets `mfi->mode` of that open file; in raw
  mode `read()` goes through `ecc.read_page_raw`;
- an aligned whole-page read is not served from the page cache unless the
  same page was the last unaligned read (`nand_do_read_ops`), so at most one
  page of a raw dump can be the corrected copy.

### 6.2 Reference images checked (`check_dump.py`)

Input: `.local/nand-ref-20261123/mtdN.a.bin`, read 2026-11-23 from stock
through `/dev/mtdNro` (corrected data, no OOB). Command:

```
python3 kernel-boot/k612/nand/check_dump.py .local/nand-ref-20261123 \
  --vendor-zip /path/to/vendor-update-v20221121.zip \
  --manifest .local/nand-ref-20261123/manifest.json
```

Result: all checks passed. Verified output (hashes and counts only):

| mtd | Name | Bytes | sha256 | All-0xff pages | All-0xff blocks |
| --- | --- | --- | --- | --- | --- |
| 0 | S-Loader | 131072 | `11853e1e26cb3f38a0ab694b4bb8b0d4aebe238bff365c3c1d02bd2d761fdc41` | 50 / 64 | 0 / 1 |
| 1 | U-boot | 524288 | `8993adb1cca4bcfef987dbb5ae4345ca5a7919c7b1ab3bf1f1cfebc436cd45f6` | 72 / 256 | 1 / 4 |
| 2 | U-boot_back | 524288 | `8993adb1cca4bcfef987dbb5ae4345ca5a7919c7b1ab3bf1f1cfebc436cd45f6` | 72 / 256 | 1 / 4 |
| 3 | U-boot-Env | 262144 | `d14721296a3fd30e82a3fa6b86ff7e13693fa5964c3b4d2e4a89dd226d6d4942` | 126 / 128 | 1 / 2 |
| 4 | arkdata | 262144 | `6c611c9821626ef10254ede46c6f5e28ffc10a7dd15027864db7bd617e39d437` | 127 / 128 | 1 / 2 |
| 5 | kernel | 4194304 | `4a4ea03859dd3042b11bf99e4afd0bfd320fc3342a8a890ed8fae813a78d8cef` | 458 / 2048 | 7 / 32 |
| 6 | rootfs | 111149056 | `3a2f43cccccea5f20eeb3a5701dd9b2e1db6f0d9c10352218ea005f7d61be05b` | 4160 / 54272 | 0 / 848 |
| 7 | userdata | not copied | | | |
| 8 | bootlogo | 524288 | `7e417a7329fecc44f156bdff57201c2298d8cbb36903119ddfed833c55560ba4` | 248 / 256 | 3 / 4 |
| 9 | bootanimation | 3145728 | `908b6cfc9aef496dd5ab5c5540d80c6383ed6e92f86044574c996315381bc064` | 1536 / 1536 | 24 / 24 |
| 10 | reversingtrack | 3145728 | `179c6706e72a35704f297758acd10cfe42844de74c209508408199d2369d0c2f` | 1234 / 1536 | 19 / 24 |
| 11 | Unicode | 262144 | `3b874d3ba46c638fc3094f8e92fb744ca974893873f8885f54e23760f9b6311b` | 128 / 128 | 2 / 2 |

- Sizes equal `/proc/mtd` for all eleven images.
- **U-boot equals U-boot_back** (same hash). Both start with the vendor
  package's `uboot.bin` (376552 bytes, sha256 `4096889a...6601f8`).
- **kernel**: zImage magic at 0x24, length 3255848 from its header, sha256
  `04dc369f6fa30443a5c4353467cb5f8994af3a95798824e3f2815d360a46f9fc`, equal to
  `VENDOR_ZIMAGE_SHA256` in `kernel-boot/build.sh:15`. The 938456 bytes after
  it are all 0xff.
- **U-boot-Env**: CRC32 valid over a 0x1000-byte environment; the second
  block is erased (no redundant copy). It is not the package's
  `uboot-env.bin` (the unit's environment has been changed since).
- **S-Loader**: `Stepldr.bin` (24068 bytes, sha256 `e5e19fda...f9af8d`) is at
  offset 0x4000, byte for byte. Pages 0-1 hold a 2844-byte first stage that
  is a different build from the package's `Nboot.bin` (2848 bytes): long runs
  match at a 4-byte shift, 1983 of 2848 bytes differ at equal offsets. So the
  data area of mtd0 reads as plain data through the normal path. Its ECC and
  OOB format (normal or bootstrap) is still not known.
- **UBI on mtd6**: 848 PEBs (unit: 848); 848 valid EC headers (magic and
  CRC), 0 invalid; 792 valid VID headers, 0 invalid, 56 PEBs without one
  (free); `vid_hdr_offset` 2048, `data_offset` 4096 everywhere (LEB 126976);
  erase counters 0..4, mean 0.52 (unit `max_ec` 4); one `image_seq`; UBI
  version 1.
- **Volume table**: both copies identical, all 128 record CRCs valid, sha256
  `7ebeac49de046e20a5f9e98e37122d9caf0eff4021f82acbb7aca92a87cc9224`; one
  volume, `rootfs`, dynamic, 836 reserved PEBs, alignment 1, flags 0
  (autoresize already consumed), no update marker. 848 - 2 layout - 1
  wear-levelling - 1 atomic - 8 reserved = 836, as the unit reports.
- **UBIFS in volume 0**: 790 mapped LEBs, highest 835. Superblock node valid
  (CRC): min I/O 2048, LEB size 126976, 836 LEBs (max 848), 5 log LEBs, 2 LPT
  LEBs, 1 orphan LEB, format 4, default compressor 1 (LZO). Master nodes in
  LEB 1 and 2 valid. Node scan of every mapped LEB outside the LPT area
  (LEB 8-9, whose packed nodes have no node header): **56290 nodes, every CRC
  valid**, 72 bytes of short padding (0xce), nothing else. By type: 2943
  inode, 41387 data, 2604 directory entry, 8038 index, 1198 padding, 114
  master, 2 reference, 1 each of truncation, superblock, commit start,
  orphan.
- No squashfs anywhere. bootlogo starts with a JPEG marker; bootanimation and
  Unicode are completely erased; reversingtrack and arkdata hold small
  payloads of unknown format.

Inference: stock returns success on uncorrectable pages (section 2), so the
two identical read passes alone proved little. The UBI/UBIFS CRCs do: for
mtd6 every header and node in use is intact, hence the reference is a sound
target for the block-by-block comparison of stage 3 below. For the other
partitions only the hashes against the vendor package (kernel, U-Boot,
Stepldr) give that assurance; arkdata, bootlogo, reversingtrack and the first
stage in mtd0 have no independent check.

`check_dump.py REF --compare DIR` compares a second dump per 128 KiB block and
reports differing pages and bits; tested with a copy that has one flipped bit.

### 6.3 The read-only driver (`kernel-boot/k612/nand/ark_nand_ro.c`)

Route A of section 3 (legacy hooks under `chip->legacy`), 972 lines.

Built, verified:

- `rtk proxy sh kernel-boot/k612/nand/build-scratch.sh`. The script mounts
  `p2000-k612-src` read-only, copies `linux-6.12.118` and `out-spike` once
  into the volume `p2000-k612-nand-scratch`, and runs there, with the spike's
  environment (`ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-`, image
  `p2000-k419:0.3`):

  ```
  scripts/config --file $O/.config --module MTD --module MTD_RAW_NAND \
      --module MTD_UBI --module UBIFS_FS --module MTD_BLOCK --module MTD_CMDLINE_PARTS
  make -s -C $S O=$O olddefconfig
  make -s -C $S O=$O -j$(nproc) zImage modules
  make -s -C $S O=$O M=$O/arknand W=1 modules      # Kbuild: ccflags-y := -Werror
  ```

- The `W=1` build of the module is silent (`w1-ark_nand_ro.log` is empty) and
  `-Werror` is on. `ark_nand_ro.ko`: 19820 bytes, sha256
  `6b7c646638226c271cc36f98df1d23f6de4692d719557268817df3b8fdbbe2c6`,
  vermagic `6.12.118 mod_unload ARMv7 p2v8`, depends `mtd,nand`.
- The spike config has `CONFIG_MTD` off, so the module needs `mtd.ko`,
  `nandcore.ko` and `nand.ko` as well. Switching the six options above to
  `=m` leaves the built-in kernel bit-identical: `arch/arm/boot/Image`
  `56efa06a...3be561` and `zImage` `6e57b6b3...ee0255` before and after, and
  that zImage is the first 4373704 bytes of
  `kernel-boot/build/k612/zImage-spike` (sha256 `cc78ade4...75d38c`) as
  present on the workstation. `mtd.ko` has no undefined symbol outside
  `System.map`; the other modules only need each other.
- The device tree fragment `ark-nand-ro.dtsi` compiles inside a copy of
  `ark1668-p2000-spike.dts` (dtc, no new warning).

Inferred from that: the modules can be loaded into the spike kernel of that
build without rebuilding or re-jumping. Not verified: that the unit's stick
carries exactly that build.

Origin of each part:

| Part | From Limcet 4.19 `ark_nand.c` | Status |
| --- | --- | --- |
| Register offsets, `BCH_CR` bits, 13 bytes / 7-bit / 1024-byte step | lines 36-87, 537-543 | carried unchanged |
| OOB layout: ECC at 3 + 13*n, free 32..63 | lines 493-522 | carried unchanged |
| Decoder start sequence (`BCH_CR` writes) | lines 130-137, the `USE_DATA_INTERFACE` branch (no `RDBLK_START`) | carried unchanged; equals stock |
| Decoder result decode (status bits 1 and 2, four words, two 14-bit positions) | lines 280-310 | carried; positions are now collected, counted and bounded before being applied |
| `cmd_ctrl`: byte to `CLE_WR` / `ALE_WR` | lines 603-644 | carried; the latch address is private state instead of `IO_ADDR_W`; opcode allow-list added |
| `select_chip` | lines 577-601 | carried, chip 0 only, `NAND_CR` written only if the field changes |
| `read_buf` | lines 655-742 | rewritten as one loop; `NAND_DATA` only (stock), never `RX_FIFO` |
| Page read order | lines 325-393 | same order through `nand_read_page_op` / `nand_change_read_column_op`; result handling rewritten (ECC statistics, `max_bitflips`, erased check, timeout) |
| OOB read | lines 422-437 | rewritten as stock does it (`READOOB`), via `nand_read_oob_op` |
| Raw page read | none in 4.19 | new, after stock `ark_nand_read_page_raw_syndrome` |
| `dev_ready` (bit 6 of `BCH_NAND_STATUS`) | lines 646-653 | carried but off by default (`rb_poll=1` enables it); default is stock's fixed 65 us delay |
| Decoder wait | line 278, endless | rewritten: `readl_poll_timeout_atomic`, 20 ms, fails the read |
| `READSYN` wait for `DECODE_END`, encoder, `write_buf`, `write_page`, BBT descriptors, interrupt handler | lines 164-171, 178-237, 745-834, 448-482, 903-931, 115-119 | dropped |
| Probe, registration, partitions, debugfs, READID-only mode | lines 836-1007 | rewritten |

Decisions fixed in the source:

- **Bad blocks: in-memory table only.** `attach_chip` clears
  `NAND_BBT_USE_FLASH` and the descriptors, and no flash node is attached, so
  the core runs `nand_memory_bbt` over the factory markers (OOB reads) and
  never searches for or writes a table. Neither `NAND_SKIP_BBTSCAN` nor
  `NAND_BBT_NO_OOB_BBM` is set; marking bad is impossible because
  `_block_markbad` is removed and program opcodes are refused. Stock's flash
  table (pattern at OOB 55, last 4 blocks) is not consulted: blocks that stock
  retired after manufacture without a marker would look good here. The unit
  reports 0 bad PEBs in `ubi0`.
- Only 2048 + 64 is accepted; any other geometry fails `attach_chip`.
- Partitions: the 12 stock entries plus `tail` (0x7c60000 to the end of the
  chip) from a table in the driver, no parser. `mtd0`..`mtd11` keep their
  stock numbers; `tail` is `mtd12`.
- `register_mtd=0` (default) sends two READID commands and reads four
  registers; it does not reset the chip, scan, or register anything.

Not verifiable without hardware:

1. Whether the driver reads a single correct page. No simulator of the
   controller exists; only the compiler and the stock disassembly back it.
2. Decoder timing: the wait reads `EX_BCH_DECODE_STATUS` bit 0 right after
   the ECC bytes, as stock does. If the busy bit rises late the status could
   be stale; stock has the same exposure.
3. What the decoder reports for unused result slots. Stock applies every
   position below 1024, so they must lie outside; the driver also refuses
   more than 7 positions.
4. Erased pages: what the decoder says about all-0xff steps (the erased check
   runs first whenever the status is not clean).
5. `BCH_CR` values 0x181 / 0x182 as the right idle state for OOB reads.
6. `rb_poll=1`, `init_regs=1`, and anything after a cold boot (clock, pin
   mux): only the kboot path, which inherits stock's set-up, is planned.
7. The core's own chip handling with a real ID (ONFI parameter page after a
   65 us delay, manufacturer init). The allow-list passes GET FEATURES and
   PARAM and drops SET FEATURES.
8. UBI on a non-writeable MTD and UBIFS on top (stage 4).

### 6.4 Stock dump tool and ECC model check

`mtd_rawdump.c`: static ARM EABI binary for stock 3.4, built by
`build-scratch.sh` with `arm-linux-gnueabi-gcc -static -Os -march=armv7-a
-Wall -Wextra -Werror` in `p2000-kmod34:0.3` (as `kernel-boot/build.sh` builds
`fbinfo`); 506104 bytes, sha256
`32bf9bf32cfb64eab484679cdacebadec17f9603758d95e46aae4325f54a55e8`, "for
GNU/Linux 3.2.0", no hardware floating point.

- Device access: `open(O_RDONLY)` twice, `fstat`, `fcntl(F_GETFL)`, `pread`,
  and the ioctls `MEMGETINFO`, `ECCGETLAYOUT`, `ECCGETSTATS`,
  `MEMGETBADBLOCK`, `MTDFILEMODE` (raw mode on the second descriptor),
  `MEMREADOOB`. **None writes to flash**; no erase, write, lock or mark-bad
  ioctl is in the source.
- It refuses everything except a read-only MTD node (major 90, odd minor) and
  checks that the descriptor is `O_RDONLY`.
- Per page: data with ECC, raw data, 64 OOB bytes (4168 bytes per page;
  mtd5 = 8.5 MB, everything but userdata = 252 MB).
- Tested: the ARM binary only as far as its usage message (emulated). The
  same source built natively ran against a fake MTD (an `LD_PRELOAD` shim
  serving a synthetic image); its output was record-identical to the
  synthetic dump and passed the decoder. Not tested on a real MTD.

`decode_rawdump.py`: takes such a dump (and optionally the corrected
reference image) and checks, without assuming the polynomial:

1. geometry and the kernel's own layout from `ECCGETLAYOUT` (expected: 26
   ECC bytes at OOB 3..28, free region 32/32);
2. data read with ECC equals the reference image;
3. raw against corrected data: bit flips per 1024-byte step, none above 7;
4. equal data, equal ECC bytes;
5. the code: for 32 bit/byte orderings it takes the GF(2) GCD of codeword
   differences. A cyclic code gives a common divisor of degree 98; it is then
   tested for dividing x^16383 + 1 and compared with the BCH generator
   (m = 14, t = 7) over each primitive degree-14 factor. Every step is then
   checked against it; a constant remainder (parity stored with an offset)
   is handled;
6. whether an all-0xff step is a codeword, i.e. whether the hardware decoder
   can be expected to flag erased pages (risk 3 of section 5).

It also reports the marker bytes, OOB byte 2, OOB 29..31 (where a 16-byte
encoder read-out would spill, risk 5) and OOB 32..63.
`decode_rawdump.py A --compare B` compares two dumps record by record (stock
against 6.12).

Self-test (`--selftest`, passes): synthetic dumps with the kernel's default
BCH for m = 14 (primitive polynomial 0x4443, t = 7) in three different
orderings, one with a parity offset, with injected bit flips, are accepted
and the generator is recovered; dumps with the ECC bytes one position off
(OOB 4 or OOB 2) are rejected. Not verified: that the controller's code is a
BCH code with one of the 32 orderings. If it is not, the tool says so and
the first four checks still stand.

### 6.5 Staged test procedure (replaces the order of section 4; its rules stay)

Nothing below writes to flash. Each step lists what the user is asked to
approve; no step starts without that. A power cycle returns to stock at any
point. Stop conditions end the session until the cause is understood.

**Stage 0 - reference from stock: done 2026-11-23** (section 6.2), except the
chip ID, the three register reads and the raw+OOB copy.

**Stage 1 - raw+OOB dump under stock (stock running, no jump).**

- Approve: upload `mtd_rawdump` (506 KB, hash above) to `/tmp` over SSH and
  run it against `/dev/mtdNro`, output streamed to the workstation. Also the
  read-only commands of section 2: `dmesg` NAND lines after a fresh boot, and
  `devmem` of 0xec000000, 0xec00027c, 0xec00028c only.
- Order: `mtd11` (128 erased pages) first; then `mtd4`, `mtd3`, `mtd0`,
  `mtd1`, `mtd5`; `mtd6` last or as a sample
  (`mtd_rawdump /dev/mtd6ro 0 4096`). Not `mtd7`.
- After each: `decode_rawdump.py DUMP --ref mtdN.a.bin` on the workstation.
- Pass: exit 0. Then the format of section 2 is proven from data, and it is
  known how erased pages look to the code and what OOB 29..31 holds.
- Stop if: the tool reports read errors, stock logs anything from the NAND
  driver, or the first partition's dump is not judged sound (for example the
  raw read not returning the data area).
- Risk: the raw read path of stock (`MTDFILEMODE`) has probably never run on
  this unit. It is two plain `read_buf` calls under the chip lock
  (section 6.1).

**Stage 2 - 6.12, READID only.**

- Approve: the usual kboot jump to the 6.12 spike; upload of `mtd.ko`,
  `nandcore.ko`, `nand.ko`, `ark_nand_ro.ko` (hashes from
  `kernel-boot/build/k612/nand/SHA256SUMS`, taken against the spike build
  that is jumped to); `insmod` of the first three (no hardware access); then
  `insmod ark_nand_ro.ko nodt=1`.
- That last step reads four controller registers, sends READID twice and
  reads 12 bytes. No reset, no page read, no MTD.
- Collect: `dmesg`, `/sys/kernel/debug/ark_nand_ro/status`.
- Pass: an ID that decodes to 2048 / 64 / 128 KiB; `NAND_CR` 0x006fffff (chip
  select 0); `BCH_INT_MASK` 0xf; `BCH_CR` 0x182 expected; note bit 6 of
  `BCH_NAND_STATUS`. Record the ID in this note.
- Stop if: the ID is all 0x00 or 0xff, or `NAND_CR` differs (the controller is
  not in the state stock left: do not go on to page reads).

**Stage 3 - 6.12, read-only MTD and comparison.**

- Approve: `rmmod ark_nand_ro`, then
  `insmod ark_nand_ro.ko nodt=1 register_mtd=1`. This resets the chip (0xff),
  identifies it, reads the OOB of the first pages of every block for the RAM
  bad-block table, and registers 13 read-only partitions.
- Check at once: `/proc/mtd` (13 entries, stock names and sizes); `status`:
  `timeouts=0`, `blocked_cmds=0`, `blocked_data_out=0`, bad-block count.
- Approve: reading. First `mtd4` and `mtd11` alone, compared at once; then
  `mtd0`-`mtd6` and `mtd8`-`mtd11` through `/dev/mtdNro`, streamed off the
  unit, twice. `mtd7` is not read off the unit; `mtd12` (`tail`) is read
  once and kept local.
- Compare: `check_dump.py .local/nand-ref-20261123 --compare NEWDIR` (every
  block of every partition identical) and `check_dump.py NEWDIR` (UBI/UBIFS
  CRCs on the new copy). With `mtd_rawdump` run under 6.12 on the partitions
  of stage 1: `decode_rawdump.py STOCK.dump --compare K612.dump` (data, raw
  data and all 64 OOB bytes identical).
- Pass: all blocks identical in both passes; `failed_steps=0`;
  `corrected_bits` small and of the order stage 1 showed; erased pages read
  as 0xff with no failure (`erased_steps` shows whether the decoder flagged
  them).
- Stop if: any timeout, any blocked opcode, any difference, any failed step.
- The `tail` dump shows whether the chip is larger than 124.375 MiB, where
  stock's `Bbt0` blocks are and whether the candidate scratch blocks of
  section 4 (d) are erased.

**Stage 4 - UBI and UBIFS read-only (section 4 (c)).** Separate approval:
`insmod ubi.ko`, `ubiattach -m 6` (UBI goes read-only on a non-writeable
MTD; whether it attaches cleanly that way is not verified), `crc16.ko`,
`ubifs.ko` and the compressor modules it asks for, `mount -o ro`, file
manifest against stock's. Only after stage 3 has passed.

**Stage 5 - writes.** Section 4 (d), unchanged, and not with this driver: it
cannot write.

### 6.6 Where this stops

Everything that can be done on the workstation is done. The next action is
stage 1 on the unit and needs the user's go-ahead. Open items that only the
unit can close: chip ID; a raw+OOB dump (ECC model, erased-page behaviour,
OOB 29..31); any read through the new driver.
