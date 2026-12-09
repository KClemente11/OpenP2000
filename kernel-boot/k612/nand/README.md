# ARK1668 NAND for Linux 6.12: the driver (read-only except p2000-state) and tools

This directory is OpenP2000's NAND flash driver for the ARK1668 on Linux 6.12, with its
host tools and tests. The driver reads the unit's flash and writes only inside the project's
own state and addon partitions; the boot loaders and the rest of the flash are never written
by Linux.

Offline work of 2026-11-23 (read path, since proven on the unit) and
2026-12-06 (write path for the state partition: NOT run on the unit yet).
Analysis and evidence: [`../research/nand-driver-port.md`](../research/nand-driver-port.md)
section 6 (read path), [`../research/persistent-state.md`](../research/persistent-state.md)
(the state partition, its write path, tests and the on-unit rehearsal).
`../install/inner.sh` builds the driver into the NAND install kernels
(`MTD_NAND_ARK_RO=y`) and `p2000-statefs` into their initramfs; the spike
build does not use this directory.

| File | Purpose |
| --- | --- |
| `ark_nand_ro.c`, `Kbuild` | Controller driver for 6.12.118: read-only everywhere, program/erase only inside `p2000-state` (`state_rw`) and `p2000-addon`, each behind its own switch; built in by the NAND install kernels, also an out-of-tree module |
| `p2000-statefs.c` | The state partition's tool (check, up, wipe, detach, blocktest), static with the kernel's nolibc |
| `wguard-test.c`, `write_model_test.py`, `write-path-test.sh` | Host tests of the write path: the guard block extracted from the driver, the on-flash format against every programmed page of the stock raw dumps |
| `state-nandsim-test.sh`, `state-guest.sh` | QEMU + nandsim test of the state partition: formatting rules, refusals, binds, power cuts, bad blocks |
| `ark-nand-ro.dtsi` | Device tree fragment (optional: `nodt=1` creates the device from the module) |
| `build-scratch.sh` | Builds the module (W=1, `-Werror`) and `mtd_rawdump` in a private copy of the spike tree |
| `check_dump.py` | Host: verifies partition images, writes a per-block manifest, compares two dumps |
| `mtd_rawdump.c` | Stock 3.4: static read-only dump of pages with OOB |
| `decode_rawdump.py` | Host: checks such a dump against the ECC model |

## Build

```
rtk proxy sh kernel-boot/k612/nand/build-scratch.sh
```

It mounts the spike's volume `p2000-k612-src` read-only, copies the kernel
tree and build tree once into its own volume `p2000-k612-nand-scratch`, turns
on `MTD`, `MTD_RAW_NAND`, `MTD_UBI`, `UBIFS_FS`, `MTD_BLOCK` and
`MTD_CMDLINE_PARTS` as modules there (the spike has `CONFIG_MTD` off), and
builds. Output in `kernel-boot/build/k612/nand/` (ignored): `ark_nand_ro.ko`,
`mtd.ko`, `nandcore.ko`, `nand.ko`, `ubi.ko`, `ubifs.ko`, `crc16.ko`,
`load-order.txt`, `mtd_rawdump`, `SHA256SUMS`, and an empty
`w1-ark_nand_ro.log`.

The script prints the `Image` and `zImage` hashes before and after the
configuration change. They were equal on 2026-11-23, so the modules load into
the spike kernel as built that day without rebuilding it. Re-run the script
after any spike rebuild; if the spike is to carry MTD permanently,
`../verify.sh` (which requires `CONFIG_MTD` off) has to change too.

## Driver

Load order: `mtd.ko`, `nandcore.ko`, `nand.ko`, `ark_nand_ro.ko`.

| Parameter | Default | Meaning |
| --- | --- | --- |
| `register_mtd` | 0 | 0: READID and register report only; no reset, no scan, no MTD. 1: scan and register the MTD |
| `state_rw` | 1 built in, 0 as a module | 1: the write path for `p2000-state` (mtd12, 0x7c60000, 25 blocks) exists, closed until `state_write=1`; 0: read-only everywhere, no switch |
| `addon_split` | 1 | 1: rootfs (mtd6) ends at 0x5ba0000 (688 blocks) and `p2000-addon` (mtd14, the last 160 blocks of the stock rootfs range) is appended, unless a tail block carries the root image's UBI sequence number; 0: stock rootfs, no mtd14 (`research/ota-updates.md`, "Implementation (offline)") |
| `addon_write` | 0 at every boot | as `state_write`, for mtd14 alone and independent of it; refused without the split |
| `state_write` | 0 at every boot | run time only, root (0600): 1 adds `MTD_WRITEABLE` to mtd12 alone and opens the guard, 0 closes both; a command-line value is refused (the MTD is not registered yet); logged. Init sets it only with an opt-in (`install/nand-root.sh`) |
| `state_verify` | 1 | read every programmed page back through the decoder; a mismatch fails the write and switches writing off until the next boot |
| `nodt` | 0 | 1: create the platform device at `0xec000000` from the module (the spike device tree has no NAND node) |
| `rb_poll` | 0 | 0: fixed delay after a read command, as stock (65 us). 1: poll the ready bit as the P305 project's driver does, bounded at 400 ms |
| `chip_delay_us` | 65 | the delay for `rb_poll=0` |
| `init_regs` | 0 | 1: write stock's `NAND_CR = 0x006fffff` and `BCH_INT_MASK = 0xf` at probe; 0: keep what the previous kernel left and warn if `NAND_CR` differs |

Results: kernel log, and `/sys/kernel/debug/ark_nand_ro/status` (ID, register
values at probe and now, geometry, `mtd->ecc_stats`, and the driver's own
counters: `pages_read`, `dirty_pages`, `corrected_bits`, `ecc_area_flips`,
`failed_steps`, `last_failed_page`, `erased_steps`, `erased_bitflips`,
`max_bitflips`, `timeouts`, `blocked_cmds`, `blocked_data_out`).

Partitions: mtd0-mtd11 the stock table, mtd12 `p2000-state` (0x7c60000,
0x320000), mtd13 `stock-bbt` (0x7f80000 to the end: stock 3.4's flash
bad-block table), and with the split mtd14 `p2000-addon` (0x5ba0000,
0x1400000; mtd6 `rootfs` is then 0x5600000 long). The guard holds the two
areas with their own switches; `wguard-test.c` checks all pages and blocks
for every combination of the two (offline only: neither the split nor the
addon write path has run on the unit). Until 2026-12-06 mtd12 was `tail` (both): the split
changes no other number.

Write path (`state_rw=1`, open only after `state_write=1`; research/persistent-state.md sections 2.1 and 3): stock
3.4's sequence (SEQIN; per 1024-byte step encoder reset/enable, 256 words to
`NAND_DATA`, encoder off, FSM wait, 4 result words; 64 OOB bytes with the two
13-byte codes at 3 and 16 and 29..31 = ff; PAGEPROG; status), the core's
erase (ERASE1, 2 row cycles, ERASE2, status) and OOB program (bad-block
markers). Guarded three times: MTD flags (only mtd12 has `MTD_WRITEABLE`,
the master has not), the master's erase/write/markbad wrappers (range), and
the command latch (SEQIN/ERASE1 held until their address is complete, sent
only for a row inside `p2000-state`; PAGEPROG/ERASE2/data-out only after
that). Bounded waits; read-back of every programmed page; counters in
debugfs `status` (`pages_written`, `blocks_erased`, `verify_ok`,
`verify_failed`, `range_refused`, `guard_refused`, `enc_tail_nonff`, ...).

Read-only (everything but mtd12 always; mtd12 too until `state_write=1`) by construction:

- with `state_rw=0` the write hooks are stubs returning EROFS and the
  command latch sends only READ0, READSTART, RNDOUT, RNDOUTSTART, READID,
  STATUS, PARAM, GET FEATURES and RESET; any other opcode is dropped with its
  address bytes and counted in `blocked_cmds`; with `state_rw=1` program and
  erase opcodes pass only for rows inside `p2000-state` (above);
- `MTD_WRITEABLE` is cleared on the master before registration and masked on
  each of the 14 partitions, `p2000-state` included (only `state_write=1` adds it there later);
  `_panic_write`, `_lock`, `_unlock` are removed; with `state_rw=0`
  `_write_oob`, `_block_markbad` are removed and `_erase` is a stub; the
  probe fails if any partition is writeable;
- bad blocks: **in-memory table only**, built by the core's scan of the
  factory markers (OOB reads). `NAND_BBT_USE_FLASH` is forced off, no flash
  node is attached (so `nand-on-flash-bbt` cannot switch it on), and the core
  therefore neither searches for nor writes a flash table. `NAND_SKIP_BBTSCAN`
  and `NAND_BBT_NO_OOB_BBM` are not used;
- no partition is treated differently from another.

Waits: the BCH decoder wait is bounded at 20 ms and fails the read with
`-ETIMEDOUT`; with `rb_poll=1` the ready wait is bounded at 400 ms and fails
the read. With `rb_poll=0` there is no wait loop in the driver at all. The
core's own waits (reset: 250 ms status poll) are bounded.

ECC: an uncorrectable 1024-byte step is counted in `mtd->ecc_stats.failed`
(the core then returns `-EBADMSG`); corrected bits are counted in
`ecc_stats.corrected` and the worst step is returned as `max_bitflips`. A
step the decoder does not call clean is first tested as an erased chunk
(`nand_check_erased_ecc_chunk`, up to 7 zero bits).

## Host tools

```
python3 kernel-boot/k612/nand/check_dump.py .local/nand-ref-20261123 \
    [--vendor-zip /path/to/vendor-update-v20221121.zip] \
    [--manifest .local/nand-ref-20261123/manifest.json] \
    [--compare DIR_WITH_A_SECOND_DUMP]
python3 kernel-boot/k612/nand/decode_rawdump.py DUMP [--ref mtdN.bin]
python3 kernel-boot/k612/nand/decode_rawdump.py --selftest
```

Both print hashes and counts only. Dumps and manifests stay in `.local/`. `--vendor-zip` is
an optional comparison with the vendor update package; the package is not in this
repository, the user supplies a copy.

## Stock dump tool

`mtd_rawdump /dev/mtdNro [first_page [page_count]] > dump`, static ARM EABI
binary (ARMv7, soft-float ABI, built like `kernel-boot/build.sh` builds
`fbinfo`). It accepts only the read-only nodes (major 90, odd minor), opens
them `O_RDONLY`, and uses `pread` plus the ioctls `MEMGETINFO`,
`ECCGETLAYOUT`, `ECCGETSTATS`, `MEMGETBADBLOCK`, `MTDFILEMODE`
(`MTD_FILE_MODE_RAW`, on a second descriptor) and `MEMREADOOB`. None of them
programs or erases; `MTDFILEMODE` changes a field of that open file in kernel
memory. Each record holds the page read with ECC, the page read raw, and the
64 OOB bytes: 4168 bytes per page.
