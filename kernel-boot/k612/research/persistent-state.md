# Persistent state for OpenP2000 in NAND: the p2000-state partition

Date 2026-12-06 (revised the same day: **NAND writing is OFF by default**; it needs a run-time
switch that init flips only with an explicit opt-in, section 2.1). Offline work only: **nothing here has run on the unit, nothing was written to any
NAND, the controller's write path is untested until it runs on the unit** (section 7).
Labels: **[V]** verified in a file, binary, build or test (path:line, address or command),
**[I]** inference, **[U]** unknown until the unit shows it.

Problem (user, 2026-12-06): "Connecting to a phone never stores the phone after a reboot." The root
(squashfs in a static UBI volume in mtd6) is read-only, and BlueZ's bonds, LIVI's known phones,
WirePlumber's volumes live in the RAM overlay. The NAND driver was read-only by design
(`nand/ark_nand_ro.c`); stock userdata (mtd7) holds the operator's SSH identity and is only read.

## 0. Result

| | |
| --- | --- |
| Area | **`p2000-state` = the first 25 blocks after the last stock partition, 0x7c60000..0x7f80000 (3,276,800 bytes), mtd12.** The last 4 blocks (0x7f80000.., stock 3.4's flash bad-block table) become `stock-bbt`, mtd13, read-only. mtd0-mtd11 keep their numbers. `bootanimation` (mtd9) rejected: the vendor package scrubs it (section 1) |
| Driver | `nand/ark_nand_ro.c`: program/erase/mark-bad **inside p2000-state only**, stock 3.4's write sequence and on-flash format, three independent guards, read-back of every programmed page, bounded waits. **Closed at every boot**: all 14 partitions registered read-only, guard shut; only root at run time (`/sys/module/ark_nand_ro/parameters/state_write`, 0600; a command-line value is refused; logged) makes mtd12 writeable. No configuration change: **the kernel id stays `f5577820…`**, the NAND root image needs no rebuild |
| File system | UBI (2 PEBs reserved for bad blocks) + one dynamic volume `p2000-state` (19 LEBs) + UBIFS (LZO, created by UBIFS at the first mount, mounted `-o sync`): 10-LEB file system, about 250 KiB free when empty |
| Opt-in | init switches writing on and runs `p2000-statefs` **only** with `p2000-state-flash.on` on a stick (first line `switch-only`: switch on, nothing else, for `blocktest`) or `/etc/openp2000/state-flash.enable` in the root image (`rootfs-nand/build.sh STATE_FLASH=1`, default 0). Without: nothing switched, attached or written; log `state: in RAM only (no opt-in …: NAND writing stays off)` |
| Created | by `/bin/p2000-statefs up` (new, 10.7 KB static, nolibc) only if the area is entirely erased, or already ours (a UBI layout volume whose only volume is `p2000-state`), or an interrupted first format (EC headers only); anything else: refused, nothing written, state in RAM |
| Persisted | bound: `var/lib/bluetooth` (bonds; BlueZ cache pruned to bonded devices at each start), `var/lib/lockdown` (wired CarPlay pair records), `root/.local/state/wireplumber`; copied in and back on change: `root/.config/LIVI/devices.json` (LIVI's known phones). **Not**: LIVI's `config.json` and its backup `~/.local/share/LIVI/config.json` (hold the access point passphrase; rewritten at every start from `p2000-openmmi.conf` + carry), anything from `/carry`, SSH, userdata |
| Off switch | `p2000-state-flash.off` in the stick's top directory overrides both opt-ins: nothing is switched on, attached or written that boot |
| Tests | host: write guard (35 checks, all 65,536 pages and 1,024 blocks), on-flash format against all 1,776 programmed stock pages (OOB byte for byte); init harness `nand-test.sh` (7 opt-in checks); QEMU + nandsim: 68 checks, 0 failed (**default boot writes nothing, all 14 partitions byte-identical**; off overrides on; formatting rules, refusals, binds, restart, 12 emulated power cuts, bad blocks) |
| Artifacts | `zImage-install-nand` `d9c9789e…` (3,802,323 B, 260,909 to spare), `-mcutx` `77006203…` (twice, identical); kernel id, modules, kmod tar unchanged |

## 1. Which area: evidence

Partition table (U-Boot `mtdparts`, `/proc/mtd` of the unit) ends at 0x7c60000; the chip is 128 MiB
(READID `01 f1 80 1d`, `research/nand-driver-port.md`), so 0x7c60000..0x8000000 (29 blocks) belongs
to no partition. Disassembly by two sub-investigations (scratch notes, method of
`research/uboot-recovery.md`; U-Boot `uboot.bin` SHA-256 `4096889a…6601f8`, run addresses; stock
3.4 `kernel-boot/build/vendor/Image` with `kallsyms.txt`).

### 1.1 bootanimation (mtd9): rejected

- [V] mtd9 reads entirely 0xff in all three dumps (`.local/nand-ref-20261123/mtd9.a.bin`,
  `nand-612-20261125/mtd9.{a,b}.bin`: SHA-256 `908b6cfc…`, 0 non-ff bytes).
- [V] **The vendor updater erases it.** Token `bootanimation` (0x31438) calls 0x30b74 at 0x31454, which
  looks the partition up and runs `nand scrub <off> <size>` **unconditionally**, before the writer
  0x30bd0 (whose failed `fatload` of the absent `bootanimation` file then writes nothing). The vendor
  `update` file is `uboot\r\nkernel\r\nfilesystem\r\nuserdata\nbootanimation\n`: a full vendor update
  scrubs all 24 blocks, bad-block markers included (`opts.scrub=1`, 0x373b8-0x373c4). That is why
  mtd9 is blank. `reversingtrack` (0x31470, 0x3148c) is the same.
- [V] U-Boot reads mtd9 at every start (`disconfig ${screen}`, handler 0x68bdc → 0x684c0 → 0x68a20:
  `nand read 0xc000000 0x7620000 0x300000`, magic `BANI` 0x494e4142, otherwise only a message).
  Harmless for any content, but it shows mtd9 has an owner.
- [V] Stock rootfs: no file mentions `bootanimation` (`grep -rl` over the extracted root of the original firmware).

### 1.2 The tail: chosen, minus its last 4 blocks

- [V] **U-Boot never writes it.** `nand scrub` is issued only from 0x30b74 and 0x30bd0, always for a
  partition found by name (0x30a28); the tail has no name. The normal boot (`bootcmd` = `run nandboot`
  → `bootnand` 0x321c4) only reads; the only boot-time write is `saveenv` to 0x120000. A whole-chip
  `nand erase 0 0x8000000` exists only in the console command `update all` (0x3395c), reachable from
  no variable or boot step. 0x68c64 (after the updater's `saveenv`) redraws the logo, reads only.
- [V] **U-Boot keeps no flash bad-block table**: `board_nand_init` 0x4ad40 sets only
  `NAND_NO_SUBPAGE_WRITE` (0x4ada8); `NAND_USE_FLASH_BBT` (0x10000) is set only in an AG-AND branch
  (0x45d54) not taken here; `nand_default_bbt` 0x45d3c leaves `bbt_td/md` NULL (0x45d78-0x45d80) and
  `nand_scan_bbt` 0x45864 builds a RAM table from markers (0x458c0-0x458f4). The `Bbt0`/`1tbB`
  strings at file 0x4fd36 are unused descriptor data.
- [V] **Stock 3.4 does keep one, in the last 4 blocks**: `ark1680_nand_probe` 0x80322584 sets
  `bbt_options |= NAND_BBT_USE_FLASH` (0x803226fc) and its own descriptors (td 0x80618250 "Bbt0",
  md 0x80618294 "1tbB": options 0x2392 = 2BIT|LASTBLOCK|PERCHIP|VERSION|CREATE|WRITE, OOB offset 55,
  version 59, maxblocks 4). LASTBLOCK + maxblocks 4 = blocks 1020-1023 = 0x7f80000.. Those stay
  read-only (`stock-bbt`). Stock's own bad-block marking also writes OOB markers (generic
  `nand_default_block_markbad` 0x8024a438), which our RAM scan sees.
- [V] Stock userspace cannot address the tail: no partition, `libarkcmn.so`/`changelogo`/
  `change-arkdata` open MTDs by name from `/proc/mtd`.
- [U] The tail was never dumped: its content is the first on-unit check (section 7, step 2).
  `p2000-statefs` refuses to format anything that is not entirely erased.
- [I] Consequence: a full vendor update leaves the state alone (paired phones survive a reflash);
  `p2000-statefs wipe` forgets them on purpose.

## 2. Read-only guarantee for everything else, re-argued from source

Writes to any byte outside 0x7c60000..0x7f80000 must pass all of these, each of which alone stops
them (6.12.118 lines):

1. **MTD flags** [V]. The master's `MTD_WRITEABLE` is cleared before registration
   (`ark_nfc_register_mtd`); each partition's flags are `parent & ~mask_flags | add_flags`
   (`mtdpart.c:68-70`); every entry masks `MTD_WRITEABLE`, p2000-state included, and only the
   run-time switch (section 2.1) sets the flag on that one partition's `mtd_info` later.
   `mtd_erase`, `mtd_write_oob` (hence `mtd_write`), `mtd_block_markbad`, `mtd_panic_write` return
   EROFS for a partition without the flag (`mtdcore.c:1405`, `:1765`, `:2357`, `:1573`), before the
   master is called. The probe fails if any partition is writeable (`ark_nfc_check_flags`). The
   master is not registered (`MTD_PARTITIONED_MASTER` off, verify.sh). So **mtd6 and mtd7 stay
   non-writeable MTDs**: UBI attaches them read-only (`ubi/build.c:754-757`) with every write/erase/
   mark-bad primitive refusing in `ro_mode` (`install-nand-kernel.md` §3, unchanged), and init still
   checks both flags (`nand-root.sh` `nand_check`, `flash-carry.sh`).
2. **Range wrappers on the master** [V]. With the write path built (`state_rw`) `_erase`, `_write_oob`, `_block_markbad`
   are `ark_mtd_erase_state`, `ark_mtd_write_oob_state`, `ark_mtd_markbad_state`: anything not
   entirely inside p2000-state, or anything while the switch is off, returns EROFS (`ark_state_range`, `wg.enabled`). The ECC hooks `write_page`,
   `write_page_raw`, `write_oob` check the page again (`ark_state_page`) before any command. With
   `state_rw=0` the hooks are the old EROFS stubs and the wrappers are absent.
3. **Command latch** [V, host-tested]. `ark_nfc_cmd_ctrl` holds SEQIN and ERASE1 back with their
   address bytes; at the end of the address phase (`NAND_CMD_NONE` + `CTRL_CHANGE`, `nand_legacy.c:430`)
   `ark_wg_release` sends them only if the row (2 cycles: `chip_shift - page_shift = 16`,
   `nand_base.c:5418`) lies in pages 63680..65279, the column is 0 or 2048 (SEQIN) or the row starts a
   block (ERASE1). PAGEPROG/ERASE2 pass only right after such a command, data-out only between a
   checked SEQIN and its PAGEPROG (whole words, ≤ 2112 − column bytes). Every other opcode outside the
   read allow-list (RNDIN, SET FEATURES, cache program, …) is dropped with its address. A refusal makes
   the status wait return EPERM (`ark_nfc_waitfunc`), so it can never look like success.
4. **No flash BBT** [V]: `NAND_BBT_USE_FLASH` forced off, `bbt_td/md` NULL, no flash node; the core
   never searches for or writes a table. A mark-bad writes OOB markers (pages 0, 1 and 63: Spansion,
   `nand_amd.c:44`) only through `write_oob`, i.e. inside p2000-state.

### 2.1 Off by default: the run-time switch and the opt-in

- [V source, verify] Every entry of the partition table masks `MTD_WRITEABLE`, p2000-state included;
  no `add_flags` anywhere; the master is not writeable; the probe fails if any partition is
  (`ark_nfc_check_flags`); the guard starts closed (`wg.enabled = false`). So at boot even mtd12 is a
  read-only MTD: UBI could only attach it read-only, `/dev/mtd12` writes and erases end in EROFS.
- [V source] `state_write` (`module_param_cb`, 0600 = root only): `ark_state_write_set` refuses
  until the driver has registered its MTD, which is after every command-line parameter has been
  parsed, so `ark_nand_ro.state_write=1` on a command line is refused (and the configuration's
  command line does not contain it, verify); refuses with `state_rw=0` and after a failed read-back.
  On 1 it adds `MTD_WRITEABLE` to the p2000-state partition alone and opens the guard; on 0 it takes
  both back; each change is logged with the writing process.
- [V harness, nandsim] Init (`nand-root.sh` `state_flash_up`) writes `1` to the switch only with an
  opt-in, and runs `p2000-statefs up` only after the driver accepted it; `p2000-state-flash.off`
  wins over both opt-ins; `switch-only` stops after the switch. `p2000-statefs check` is read-only
  and works without any of it; `up`, `wipe`, `blocktest` stop with "NAND writing is switched off"
  while the switch is off.

Also: no write path is reachable without a caller. Nothing in the kernel writes MTDs by itself
(`MTD_OOPS`, `MTD_PSTORE`, `MTD_BLOCK`, `MTD_SWAP` off; UBI fastmap off); the only writer in user
space is `p2000-statefs` (UBI attach of mtd12 only, by name) and UBI/UBIFS on ubi2.

## 3. The write path

Sources: stock 3.4 (the read path's model, proven on the unit) and Limcet 4.19
(`.claude/worktrees/limcet-p305-kernel-upgrade-52107e/validation/limcet-419-survey-20261119/lk/linux/drivers/mtd/nand/raw/ark_nand.c`,
SHA-256 `2b3686e2…`), U-Boot for comparison.

| Step | Stock 3.4 [V] | 4.19 | U-Boot [V] | 6.12 driver |
| --- | --- | --- | --- | --- |
| SEQIN, address | core `nand_write_page` 0x80247440 (`0x80`, col 0, page; 2+2 cycles, `nand_command_lp` 0x80248310) | in `write_page` (461) | core | core `nand_prog_page_begin_op` (`nand_base.c:1609`) |
| encoder on, per 1024 B | `enable_hwecc(WRITE)` 0x80321cfc: BCH_CR `|=0x100`, `|=0x8`, `&=~0x8`, `|=0x3`; no WRBLK_START | 147-161 (+WRBLK_START without USE_DATA_INTERFACE) | same + `WRBLK_START` | `ark_bch_encode_start`, identical |
| data | `write_buf` 0x80321970: 256 × `writel` to NAND_DATA 0x14 | 659-748 (TX_FIFO without USE_DATA_INTERFACE) | TX_FIFO 0x18 | `ark_nfc_write_buf`: NAND_DATA, little-endian words |
| encoder result | `calculate_ecc` 0x80321ea4: BCH_CR `&=~1`, spin while `BCH_NAND_STATUS & 0x3f` (unbounded), 4 words from 0x1d0 | 178-237 | waits BCH_INT bit 0 first | `ark_bch_encode_finish`: same, wait bounded 20 ms |
| OOB | 16 bytes per step at 3+13·step (step 1 overwrites 16..18; 29..31 = step 1's bytes 13..15); 64 bytes to NAND_DATA | same | same | `ark_wg_oob_ecc`: 13 bytes at 3 and 16, **29..31 = ff** (what all 1,776 stock pages hold, section 6.1); 0..2, 32..63 from the caller (ff) |
| PAGEPROG, status | core: `0x10`, `nand_wait` 0x80247ff4 (20 ms, a timeout is not an error), FAIL → EIO | 475-479 | | core `nand_prog_page_end_op` (`:1643`) with `ark_nfc_waitfunc`: STATUS, poll bit 6 ≤ 400 ms (timeout → ETIMEDOUT), FAIL → EIO |
| erase | generic: `0x60` + 2 row cycles, `0xd0`, wait | | | core `nand_erase_op` (`:1956`) via the guard |
| OOB only (markers) | `write_oob_syndrome` 0x80322210: SEQIN col 2048, 64 bytes, PAGEPROG, no ECC | | | `ark_nand_write_oob`: `nand_prog_page_op(page, 2048, oob, 64)` |
| write protect | `nand_check_wp` 0x80245be0: STATUS bit 7; no WP GPIO in stock or U-Boot | | | core `nand_check_wp` (`:360`), unchanged |
| after | — | — | — | BCH_CR idle 0x182 (stock's state after a page); read-back through the decoder; mismatch → EIO and writing off until reboot |

Choices: the stock kernel's data-register variant (not U-Boot's FIFO) because the read path already
uses it and it is what this kernel's predecessor executed; both produce the same format (section 6.1).
Raw page program (`ark_nand_write_page_raw`, stock 0x80322284) exists for completeness, same guards.
`enc_tail_nonff`/`last_enc_tail` in debugfs record what the encoder's spill bytes really are [U].

**Safety valve.** A page that does not read back equal (≤ 1 corrected bit, no uncorrectable step)
points at the write path, not at a worn block. The write then fails and `state_off` refuses every
further program, erase and mark-bad until the next boot, so that UBI's torture/mark-bad logic cannot
turn a driver error into 25 blocks marked bad [I design; V code].

## 4. File system: UBI + UBIFS, and why not something simpler

- 3 MiB is small but UBI+UBIFS fits [V nandsim]: 25 PEBs − 2 layout − 1 wear-levelling − 1 atomic
  change − 2 bad-block reserve (`max_beb_per1024 = 2` → `get_bad_peb_limit`, `ubi/build.c:547-582`,
  computed over the whole 1024-block chip) = **19 LEBs** of 126,976 bytes. UBIFS's own default layout
  at first mount: 10-LEB main area, 5-LEB journal, about 250 KiB free when empty; enough for dozens of
  bonded phones (a bond is a few KiB) [I].
- Why not a custom journal (e.g. two alternating blocks with a CRC'd tar): it would need its own
  wear levelling, bad-block handling, bit-flip scrubbing and power-cut proofs. UBI/UBIFS bring all of
  that, are in the kernel already (UBI and UBIFS built in for the read-only mounts), are power-cut
  tested upstream, and are tested here under emulated cuts (section 6.2). The cost is a small file
  system; accepted.
- `-o sync` (sync + dirsync): a bond written by BlueZ (`g_file_set_contents`: temporary file, rename)
  is on flash when the call returns; a power loss 1 s after pairing keeps it [V nandsim cut cycles].
- No fastmap (off in the configuration; it would write at attach/detach).
- Wear [I]: a sync write of a small file costs a few 2 KiB pages; even one save every 5 s for two
  hours a day spreads to ~4 erases per PEB per day, far below SLC endurance over the car's life.

## 5. What is persisted, and the secret

| Path (in the root) | How | Why |
| --- | --- | --- |
| `var/lib/bluetooth` | bind mount | BlueZ bonds (link keys) and device info; `cache/<address>` of devices without a bond directory is deleted at each start (BlueZ caches every device it has seen) |
| `var/lib/lockdown` | bind mount | wired CarPlay pair records (`iap2-wired/src/carkit.rs:14-23`) |
| `root/.local/state/wireplumber` | bind mount | volumes, default devices |
| `root/.config/LIVI/devices.json` | copied in at start; `p2000-state flash-sync` copies it back every 5 s when it differs | LIVI's known phones (`livi-core/src/services.rs:350-351`, `devices.rs:256-257` writes a `.tmp` and renames it, which a bind-mounted single file cannot survive) |
| `var/lib/openp2000/ui-settings.conf` | copied in at start, copied back the same way | the seven settings of LIVI's configuration a settings page can change (section 5.1); the UI writes it, `carplay-config.sh` reads it with a whitelist |

Not persisted, by decision: **LIVI's `config.json`** (`~/.config/LIVI`) **and its backup mirror**
(`~/.local/share/LIVI/config.json`, `livi-core/src/paths.rs:46-57`): both hold `wifiPassword`, the
access point passphrase from the carry (`rootfs/outer/carplay-config.sh`). They are regenerated at
every start, so nothing is lost by not storing them. The seven settings of it that a settings page
can change are kept in a file of their own instead (`var/lib/openp2000/ui-settings.conf`, the table
above and section 5.1); every other key is what the boot script writes, at every start. Nothing from
`/carry`, SSH, userdata: `state_path_ok` refuses such names, the nandsim test checks that the fake
passphrase written into both LIVI files appears nowhere in the raw partition. The state holds
Bluetooth link keys unencrypted, like any car's head unit.

### 5.1 `ui-settings.conf`: the settings of LIVI's configuration that are kept (2026-12-09)

Full description: `research/settings-simplify-and-persist.md`. In short [V host tests; not on the unit]:

- **What**: `autoConn`, `appearanceMode`, `audioVolume`, `navVolume`, `voiceAssistantVolume`,
  `callVolume`, `autoSwitchOnReverse`: `key=value` lines, at most 1024 bytes (about 250 in practice),
  no secret. Only keys a page of the P2000 settings tree changes.
- **Write** (the UI, outside the root, `OPENP2000_UI_SETTINGS_FILE` from `p2000-autostart`
  `ui_start`): one write 1.5 s after the last change, only when the text differs, temporary file +
  `fsync` + rename in `/newroot/var/lib/openp2000` (the RAM overlay). No command is run.
- **To the flash**: `p2000-state flash-sync` as for the other `NAND_STATE_COPY` files (every 5 s,
  `cmp` first, `.new` + rename on the `-o sync` UBIFS). A volume turned from one end to the other is
  one write of one small file; the wear estimate of section 4 covers it many times over.
- **Read** (`rootfs/outer/carplay-config.sh` `ui_settings`, at every start, after the state files
  were copied in): whitelist of those seven keys and their values (`true|false`, `auto|day|night`,
  0 to 1 with at most two decimals); anything else is ignored with a note in
  `/run/p2000-ui-settings.log` and is never an error. Without the file config.json is byte for
  byte what it was before this change.
- **Window**: a change is on the flash at most about 7 s later (1.5 s + one sync period); a power
  cut inside that window loses that change only, the file on the flash stays the previous whole one.

## 6. Tests

### 6.1 Host: write guard and on-flash format

`rtk proxy sh kernel-boot/k612/nand/write-path-test.sh` (output `kernel-boot/build/k612/nand-state/write-path-test.txt`) [V]:

- **Guard** (the block between `ARK-WGUARD-BEGIN/END` extracted from the driver unchanged and
  compiled into `nand/wguard-test.c`, which mirrors `ark_nfc_cmd_ctrl` and 6.12's
  `nand_command_lp`): **35 checks pass**, among them: for **all 65,536 pages** a program reaches
  the chip exactly for the 1,600 p2000-state pages; for **all 1,024 blocks** an erase exactly for the
  25; refusals for the page before (Unicode) and after (stock-bbt), mtd6, mtd7, page 0, column 1024,
  oversize data, non-word data, PAGEPROG/ERASE2 out of sequence, a read between SEQIN and PAGEPROG,
  RNDIN, SET FEATURES, 3 row cycles, 7 address bytes, writing switched off mid-command, `state_rw=0`.
  `install/inner.sh` runs the same selftest in every NAND build (`wguard-test.txt`, checked by verify).
- **On-flash format** (`nand/write_model_test.py`): every programmed page of the stock raw dumps
  (`.local/nand-raw-20261124`: mtd1 U-Boot 183, mtd3 environment 2, mtd4 arkdata 1, mtd5 kernel
  1,590 = **1,776 pages, 3,552 steps**). A software model of the code (BCH, GF(2^14), primitive
  0x4443, t = 7, data and parity bits LSB first, stored parity XOR a constant with 6 pad bits; the
  constant fitted on one step) reproduces **every** stored code; the driver's own `ark_wg_oob_ecc`
  given those codes produces the **64 OOB bytes byte for byte** for all 1,784 pages fed (8 erased
  included; 911 erased pages all ff). An all-ff step encodes to all ff (erased pages are codewords).
  Negative control: codes one byte off → every page differs. One page is outside the model: mtd1
  page 0 (38 of 104 bits differ in both steps; the boot chain's page, never written by us).
- What it cannot show: that the ARK encoder, driven by this sequence, outputs those bytes. Only the
  unit shows that (section 7 step 3: read-back through the hardware decoder, and the OOB compared
  with the model: `write_model_test.py --blocktest-oob`, expected page-0 OOB
  `ffffff18ddcd9ef7ce59e544c95a72fedec6295cd08c763d3c61b92a` followed by 35 bytes of ff).

### 6.2 QEMU + nandsim: the partition, the tool, init, power cuts

`rtk proxy sh kernel-boot/k612/nand/state-nandsim-test.sh [CYCLES]` (6.12.118 test kernel, qemu
`virt` Cortex-A15, UBI and UBIFS built in as on the unit, nandsim module with ID `01 f1 80 1d`, the
unit's 14 partitions with only mtd12 writeable; before every scenario all other partitions are filled
with random data and must hash the same afterwards with no bad block anywhere else). Runs the unit's
`p2000-statefs` (nolibc build), `nand-root.sh` `state_flash_up`/`state_restore` and `p2000-state`.
Results `kernel-boot/build/k612/nand-state/results.txt`:

68 checks, **0 failed** (run 4 of 2026-12-06, with the opt-in; runs 1-2 found and fixed: a wrong flag
constant in the test, and the sync daemon deleting a saved file when the root went away, now
deleted only after it was seen in the root and while its directory exists) [V]. In the guest mtd12
is writeable as after `state_write=1` (nandsim has no switch); the switch is a file:

| Scenario | What was shown |
| --- | --- |
| default | **no opt-in: switch untouched, nothing attached, nandsim erase count unchanged, all 14 partitions (mtd12 included) byte-identical, state in RAM**; `.on` + `.off`: the same; `.on` with `switch-only`: switch on, nothing attached or written, `check` still empty; after use, a restart without opt-in: nothing attached or written; the root image's `state-flash.enable` switches it on |

| fresh | `check` = empty (25 erased); first start with `.on`: UBI formats, volume created (19 LEBs, 2 reserved for bad), UBIFS created at mount (`-o sync`), 3 directories bound, a bound directory starts with the image's content, `var/lib/bluetooth` 0700; a stick's `p2000-state.tar` restored into the NEW state; devices.json saved by `flash-sync`; **config.json and its backup not in the state, the fake passphrase nowhere in the raw partition**; after detach/re-attach: `check` = ours, `up` = kept, bond, lockdown record, WirePlumber state and devices.json back; BlueZ cache of a non-bonded device dropped; the stick archive NOT restored over a state in use; `wipe` → empty |
| foreign | one page of other data: `check` = foreign, `up` refuses, no attach, partition byte for byte the same, nandsim erase count unchanged; init: "in RAM only", start goes on |
| otherubi | a UBI image with volume `rootfs`: foreign, refused, `wipe` refused, nothing written or erased |
| blank | an EC header alone in one block: blank-ubi, that block erased, then formatted; UBIFS writable |
| novol | layout volume without a volume: ours-novol, volume created |
| cut-ubifs | 6 of 6 cycles with a UBIFS-emulated cut (orphan, GC head, index head, bud LEBs; up to 2,850 writes): re-attach, recovery mount, `chk_general/chk_index/chk_fs` clean, no UBI/UBIFS error, all 120 files hold a value whose rename had returned (or the one in flight), whole |
| cut-ubi | 6 of 6 cycles with a UBI-emulated cut (EC and VID header writes): same result |
| badblock | a factory-bad block and one whose erase fails after 2 erases: UBI attaches with 1 bad, marks the failing one bad (2 bad PEBs, mtd12 `bad_blocks` 2), files intact after re-attach |
| every scenario | all 13 other partitions (filled with random data) hash the same afterwards, 0 bad blocks outside mtd12 |

Differences to the unit [I]: nandsim's driver and software ECC instead of the ARK path; sub-page
writes allowed (VID offset 2048 passed explicitly, `P2000_STATEFS_VID`); power cuts are UBIFS's and
UBI's own emulation (a cut write left with garbage or ff, an EC/VID header not written), not a cut
inside a page program. A hard power-off of a VM cannot be used: nandsim keeps the chip in RAM.

### 6.3 Builds

`NAND=1 MCU_TX=1 rtk proxy sh kernel-boot/k612/install/build.sh`; with the off-by-default driver
builds 4 and 5: **all seven outputs identical**; both `verify.txt` VERIFIED (NAND: 515 checks, among
them the new symbols, "NAND writing off at boot" (14 read-only entries, guard closed, switch 0600,
not on the command line), the guard selftest, the static tool, and `nand-test.sh` with 7 new opt-in
checks: no opt-in → switch untouched and no `p2000-statefs`; stick `.on` → switch then `up`, before
the autostart; `.off` over `.on` and over the root's file; root file → on; `switch-only`; a refused
switch → RAM only) [V]. (Builds 1-3 of the default-on version, `cc8ce698…`, are superseded.)

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `install/nand/zImage-install-nand` | 3,802,323 (limit 4,063,232) | `d9c9789e783469e71e8889a3602cff2c915585cebebee8e67810511ce17d442e` (was `4329990d…`) |
| `install/nand/zImage-install-nand-mcutx` | 3,802,361 | `7700620324448653751cc8ace53f7f762fb1804d12a8deedc451a91ead97ac85` (was `94d6cd1d…`) |
| `install/nand/p2000-modules-nand.sqsh` | unchanged | `1e29b4dc…` |
| `install/nand/p2000-kmod-nand.tar` | unchanged | `5250f917…` |
| kernel id | unchanged | `f5577820cf3030788a080c09a176ef78547c75049b9df1c51ff2e9a3d9fbb707` |
| `install/zImage-install`, `-mcutx`, `p2000-modules.sqsh` | unchanged | `5a2971e9…`, `0d2c9a32…`, `094d546d…` |

The configuration is unchanged (so is the id): the change is the driver (+ about 10 KB) and the
initramfs (`p2000-statefs`, scripts). Recorded in `install/ARTIFACTS.md`. `rootfs-nand/build.sh` gained
`STATE_FLASH` (default 0, the default output unchanged by construction); no root image was rebuilt.

## 7. On-unit rehearsal (only with the user's approval, step by step)

Each step stops at the first surprise and needs its own go-ahead. Steps 1-2 write nothing to NAND
except U-Boot's usual write of the kernel partition.

1. **Flash the kernel only, no opt-in** (U-Boot `kernel` token, the recovery-proven path,
   `research/uboot-recovery.md`): a stick with `update` = `kernel` and `zImage` =
   `zImage-install-nand-mcutx` `77006203…`, nothing else about the state. Without an opt-in the
   kernel registers every partition read-only and init logs `state: in RAM only (no opt-in …)`.
   Keep the previous kernel (`94d6cd1d…`) as the recovery stick.
2. **Read-only checks** (SSH, root): `dmesg | grep -i "MTD ark1680"` → `every partition read-only;
   p2000-state … writable only after state_write=1`, 0 bad blocks; `cat /proc/mtd` → 14 entries,
   mtd12 `p2000-state` 00320000, mtd13 `stock-bbt` 00080000; `cat /sys/class/mtd/mtd*/flags` → **no**
   0x400 anywhere; `cat /sys/module/ark_nand_ro/parameters/state_write` → `N`; debugfs
   `/sys/kernel/debug/ark_nand_ro/status` → `state_write=0`, every write counter 0, `blocked_cmds=0`;
   `p2000-statefs check p2000-state` → expect `empty … 25 erased` (anything else: stop; nothing
   would ever be formatted); `sha256sum /dev/mtd{0,1,2,3,4,5,6,7,8,9,10,11,12,13}ro > /tmp/before`
   (mtd7 only hashed on the unit, never copied off); optionally `mtd_rawdump /dev/mtd13ro` to see
   stock's `Bbt0`/`1tbB` table. A restart, then the same hashes: identical (the default boot writes
   nothing).
3. **One block, with a switch-only stick**: a stick with `p2000-state-flash.on` whose first line is
   `switch-only`; restart. Log: `state: NAND writing switched on for p2000-state only (mtd12; opt-in:
   p2000-state-flash.on on the stick)`, then `switch-only: nothing attached or formatted`; dmesg:
   `p2000-state: writing switched ON by sh[…]`; only mtd12 now shows 0x400. Then
   `p2000-statefs blocktest p2000-state 0` (writes block 995, the first of mtd12, then erases it) →
   `64 pages programmed, read back equal (0 bytes differ); ECC corrected +0 failed +0`, the OOB of
   page 0 (on the workstation `write_model_test.py --blocktest-oob "<hex>"
   .local/nand-raw-20261124/mtd5.rawdump` must PASS: the hardware wrote stock's code; expected
   `ffffff18ddcd9ef7ce59e544c95a72fedec6295cd08c763d3c61b92a` + 35 × ff), and `empty` again. Debugfs:
   `pages_written=64 verify_ok=64 verify_failed=0 blocks_erased=2 prog_failed=0 erase_failed=0
   range_refused=0 guard_refused=0`; note `enc_tail_nonff`. `echo 0 > …/state_write`; hashes of
   mtd0-mtd11 and mtd13 compared with `/tmp/before` → identical (mtd12 erased again: identical too).
   Remove the stick and restart: the default boot again.
4. **The file system** (separate approval): `p2000-state-flash.on` empty on the stick, restart. Log:
   `state: up ubi2:p2000-state (new)`, `state: flash … 3 directories bound`; `p2000-state show`. Pair
   a phone, power off and on with the same stick: the phone reconnects without pairing. A power pull
   during pairing and one while idle; `dmesg | grep -i "ubi\|ubifs"` shows recovery, no error. Hashes
   of mtd0-mtd11, mtd13 once more. Only when this is approved for daily use: a root image built with
   `STATE_FLASH=1` (or keep the stick file).
5. After some days of use: `p2000-state show` (free space), debugfs counters (`verify_failed` 0,
   `corrected_bits` small), hashes of the other partitions.

Back out at any step: remove the opt-in (or add `p2000-state-flash.off`): nothing is switched on;
`p2000-statefs wipe p2000-state` (with the switch on, only our own content, not attached); or the
previous kernel. Nothing else reads the area: U-Boot, stock and the vendor updater ignore it
(section 1).

## 8. Risks and open points

- [U] **The controller write path has never run.** Encoder timing (the FSM wait right after the
  last word, as stock), the result word order, OOB 29..31, program/erase status reading. Covered by
  step 3 before any file system, by the read-back of every page, and by the switch-off.
- [U] The tail's content (never dumped); `check` refuses anything not erased.
- [I] Factory bad blocks are known only from markers (RAM scan), as for every partition; stock's table
  may know blocks it retired without a marker (it writes markers too). 2 reserved PEBs; a third bad
  block in the area would shrink the volume (UBI then refuses new LEBs, the state goes read-only).
- [I] 250 KiB of UBIFS: the BlueZ cache is pruned; WirePlumber and LIVI files are small. `p2000-state
  show` prints the free space.
- [I] `devices.json` is copied back every 5 s: a phone list changed less than 5 s before a power loss
  is lost (the bond itself is not: it is bound, synchronous).
- [I] Kernel id unchanged on purpose: no configuration or command-line change; the switch is a run-time
  parameter of the built-in driver.
- Not done: UI settings in `config.json` (passphrase inside; follow-up), hard power loss inside a page
  program on real hardware (step 4), endurance over years.

## 9. Files

| File | Change |
| --- | --- |
| `nand/ark_nand_ro.c` | write path for p2000-state, partition split, guards, read-back, counters |
| `nand/p2000-statefs.c` | new: check / up / wipe / detach / blocktest |
| `nand/wguard-test.c`, `nand/write_model_test.py`, `nand/write-path-test.sh` | new: host tests |
| `nand/state-nandsim-test.sh`, `nand/state-guest.sh` | new: QEMU + nandsim test |
| `nand/README.md` | the driver's new mode and partitions |
| `install/nand-root.sh` | `state_flash_up` (opt-in, switch, attach; called from `root_up` for the NAND and the stick root), `state_path_ok`, `state_restore` rule |
| `install/nand-test.sh` | 7 opt-in checks (default off, `.on`, `.off` over both, root file, `switch-only`, refused switch) |
| `install/ARTIFACTS.md` | the new NAND kernels |
| `rootfs-nand/build.sh` | `STATE_FLASH=1` (default 0) adds `/etc/openp2000/state-flash.enable`, checked both ways |
| `install/p2000-state` | `flash-sync`, `flash-sync-once`, `show` with the flash state |
| `install/inner.sh` | builds `p2000-statefs` (nolibc) into the NAND initramfs; runs the guard selftest; Kconfig help text |
| `install/verify.sh` | the new symbols, writing off at boot, the guard test, the static tool |

## 10. On the unit (2026-12-07): first writes, bond survives a cold start

Kernel `77006203…`, root `78ff8b32…`, opt-in: empty `p2000-state-flash.on` on the stick (no
`update`). Read-only snapshot of all 14 partitions before (state empty, 25 erased, switch N).

- **First boot with the opt-in:** `empty` → `up (new)`, UBI 19 LEBs + 2 reserved, UBIFS created,
  3 directories bound, 252 KiB free. Debugfs: `pages_written=151 verify_ok=151 verify_failed=0
  blocks_erased=29 prog_failed=0 erase_failed=0 range_refused=0 guard_refused=0 enc_tail_nonff=0`,
  ECC corrected 0. **SHA-256 of mtd0–mtd11 and mtd13 identical to the snapshot; only mtd12 changed.**
- **Phone paired, CarPlay connected once, cold start (power off) with the stick in:** `ours` →
  `up (kept)`, UBIFS `recovery needed` / `recovery completed` (journal replay after the power cut),
  `1 files copied in` (devices.json), 244 KiB free; erase counters max 2. In the state: BlueZ adapter
  settings, the phone's bond (`info`, `attributes`, cache) and LIVI `devices.json`. After that boot:
  189 pages written in total, 0 verify, program, erase or guard failures. **User: CarPlay
  reconnected on its own after the cold start, no new pairing.**
- Still to do: the root flag (`STATE_FLASH=1`) so no stick is needed, and UI settings (config.json,
  passphrase inside).
