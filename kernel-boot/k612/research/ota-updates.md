# OTA software updates for OpenP2000 on 6.12: options and a staged plan

Date 2026-12-07. Offline research and design only: nothing was run on or sent to the unit,
nothing was written to any NAND, no code was added. Labels: **[V]** verified in a file, binary,
build or measurement (path or command), **[M]** measured on the Mac, **[I]** inference,
**[U]** unknown until tested.

Where things stand: 6.12 runs from mtd5, the root is a zstd squashfs in a static UBI volume on
mtd6, and persistent state is UBIFS on mtd12 `p2000-state`. Our driver can write mtd12 and
nothing else (`nand/ark_nand_ro.c`; the first writes on the unit were on 2026-12-07,
`persistent-state.md` section 10). All kernel and root updates today go through stock U-Boot's
power-on updater from a FAT stick (`uboot-recovery.md` sections 1 and 7, `install/make-stick.sh`).
Hard rules: S-Loader, U-boot and U-boot_back are never written, the U-Boot env only with
explicit approval, userdata (mtd7) never, and the proven USB-stick path must always recover a
failed update.

## 0. Recommendation

**Use option C first: Linux stages a signed update onto the stick in the USB port, and stock
U-Boot flashes it at the next cold start, exactly as `make-stick.sh install-root` does today.
Delivery is option D's upload from a phone or laptop over the unit's access point, while
parked.** Linux writes only the FAT stick, so it adds zero NAND-write risk. Flashing, power-loss
behaviour and recovery are the paths already proven on this unit. A "software-only" update
still re-flashes the **running** kernel byte for byte, a no-op that was proven on 2026-12-06.
That keeps the existing `update` -> `update.done` rule unchanged and avoids any bad-kernel loop.

Later and optional, with explicit approval: **A3**, a small addon partition cut from mtd6's
unused tail, for fast UI-only updates with automatic fallback to the UI in the root. **Do not do
B** (Linux writing mtd5 or mtd6 root data) unless C proves unusable.

## 1. Facts that size the options

| Item | Value |
| --- | --- |
| `openp2000-ui` (stripped static ARM) | 17,305,244 B; zstd -3 11.26 MB, zstd -19 9.66 MB, xz -9e 9.02 MB [M, `.local/mrlivi-build/artifacts/openp2000-ui-armv7`] |
| UI + `openp2000-app` (`livi-core`, `livi-helperd`, `livi-gst-host`, `openp2000-keys`, ...) | 34.6 MB raw, **15.6 MB** zstd -19 [M] |
| `p2000-state` (mtd12) | 25 PEBs = 3,276,800 B raw; UBI 19 LEBs (2.41 MB); UBIFS as formatted: **~250 KiB free when empty**, 244 KiB after the first pairing [V `persistent-state.md` sections 4 and 10] |
| Free NAND outside partitions | none. The tail 0x7c60000..0x8000000 (29 blocks) is 25 blocks of state plus 4 of `stock-bbt` (stock 3.4's flash BBT, read-only) [V `ark_nand_ro.c:1313-1328`, `persistent-state.md` 1.2] |
| mtd6 (`rootfs`) | 848 PEBs; our `rootfs.img` uses **634 PEBs** (632 LEBs), so **214 PEBs (~27 MB raw) are erased and unused** after a U-Boot flash. U-Boot's `filesystem` token scrubs all 848 [V `install/ARTIFACTS.md:122`, `uboot-recovery.md` section 7] |
| `bootanimation` (mtd9) + `reversingtrack` (mtd10) | 3 MiB each, adjacent (0x7620000..0x7c20000) = 48 PEBs, about 5.3 MB usable under UBI. Both are scrubbed by the vendor full update. U-Boot reads mtd9 at every boot and checks for the magic `BANI` [V `persistent-state.md` 1.1]. Who reads mtd10: [U] |
| RAM | `mem=180M`. Stick reads have already caused memory pressure [V `ark1668-p2000-install.dts:36`, `musb-storage-hang.md:635-639`]. Never buffer an 83 MB upload in RAM |
| Kernel partition | 4 MiB, no size check in U-Boot; our NAND kernel is about 3.8 MB [V] |
| U-Boot updater sources | usb0 FAT only, then MMC 0/1 (the SoC has no reachable SD slot). **It cannot read a staged image from NAND**: no NAND staging path exists without rewriting `bootcmd` in the env, and U-Boot has no `if`/`test`/`source` [V `uboot-recovery.md` sections 1 and 4] |
| Cold-start flashing | proven: `bootlogo` twice, `kernel` (recovery no-op), and `kernel`+`filesystem` (stick-free install). Warm restart from Linux flashes too (stock-proven), but **6.12 has no restart handler yet** (`src/ark-restart` is compiled and has never been loaded) [V `docs/KERNEL_612.md:1183, 1219`] |
| Rename rule | the NAND init renames `update` -> `update.done` only for exactly `kernel` (stick zImage = running) or exactly `filesystem kernel` (and the NAND volume = the stick's `rootfs.img`, root in use = NAND). Anything else keeps `update`, so the flash repeats at every cold start [V `install/nand-root.sh:444-472`, `install/stick-hygiene.sh`] |

## 2. Options

### A. Software-only, without touching mtd5/mtd6 root data

- **A1: the UI in `p2000-state`. It does not fit.** The compressed UI alone (9.0-9.7 MB) is
  about 3x the whole raw partition and about 38x the free UBIFS space. Even with the state UBIFS
  rebuilt to all 19 LEBs (about 1.5-2 MB free [I]), only these fit:
  configuration, settings profiles, themes or images, scripts, and **binary deltas** (zstd
  `--patch-from` or bsdiff against the root's UI). A delta must be applied into tmpfs at every
  boot. That costs about 17 MB of RAM out of 180 MB and some startup time. The size of a Rust
  static-binary delta for a typical change: [U] (only one UI build is on hand). Use A1 for small
  assets only, not for binaries.
- **A2: growing the state area. Impossible inside the rules.** The only unowned blocks are
  already used. `bootanimation` + `reversingtrack` (48 PEBs, about 5.3 MB) are not adjacent to
  the state partition (`Unicode` lies between) and are still too small for the UI. Writing them
  would also be a new write range into stock-owned partitions. Rejected.
- **A3: an addon partition cut from mtd6's unused tail.** Change the driver's partition table:
  `rootfs` 0x5a0000 + 688 PEBs, new `p2000-addon` = the last 160 PEBs (20 MiB). Open the write
  guard for that range alone, behind the same run-time switch and opt-in. Format it like the
  state partition: only if it is entirely erased or already ours. On it: UBI (154 LEBs, about
  19.5 MB) with one **static** volume holding a squashfs of `/opt/openp2000` (15.6 MB fits). Mount
  it with `ubiblock` and bind it over the root's `/opt/openp2000`.
  - Updates: UI or app bundle only (no kernel, no libraries from the root).
  - Fallback built in: the root's own `/opt/openp2000` is the "B" slot. An interrupted volume
    update leaves UBI's `upd_marker` set, and static volumes check a CRC on every LEB read, so
    init uses the base UI. A boot counter in the state (for example 3 failed UI starts) disables
    the addon automatically.
  - Every U-Boot `filesystem` flash scrubs the addon. That is the right behaviour: a fresh root
    starts with its own UI.
  - Costs: the root is capped at 688 PEBs, which means 664 LEBs available with the 20-PEB
    bad-block reserve, so 32 LEBs (about 4 MB) of growth headroom over today's 632. A kernel
    change is needed (partition table, guard range). It also adds a second write range on the
    same chip as the root: a guard bug could hit root PEBs. Those are recoverable by stick root
    or `install-root`, but it is a new capability.
  - Effort: about 1-2 weeks (driver, `nandsim` tests with root PEBs byte-identical, init,
    rollback counter).

### B. Linux writes the root (and maybe the kernel) itself

- An A/B root is impossible: 2 x 634 PEBs > 848, even with the deeper trims (about 582 PEBs).
  Only a single slot is possible: a static volume update in `ubiupdatevol` style (`upd_marker`
  set until the last LEB, which `nand-root.sh:148` already checks).
- The write path needs UBI read-write on mtd6. Once attached read-write, UBI's wear-levelling
  and scrubbing may move **any** root PEB, not only the ones being written. So the whole root
  partition becomes a write target for every boot that has it open.
- Power loss: the volume is marked corrupted, then init uses the stick root if a stick holds
  one, otherwise there is no root until the recovery stick (proven) is used. A kernel write to
  mtd5 by Linux has no fallback at all: a bad kernel means the Mac plus the recovery stick.
- Effort: 2-3 weeks plus on-unit qualification. It gains no update type that C lacks and only
  removes the stick. **Not recommended.**

### C. Linux stages, stock U-Boot flashes at the next cold start (recommended)

Flow:
1. The upload streams to the stick into `ota/tmp/` (never into RAM). Hashes are checked
   on the fly.
2. Then the signature, the manifest and the consistency checks (section 3).
3. Then `fsync`, `drop_caches`, and a re-read of every file from the stick to compare its hash.
4. Rename to `zImage` and `rootfs.img` at the stick root.
5. **Write `update` last** (`kernel\r\nfilesystem\r\n`, the token set `make-stick.sh
   install-root` already uses), `fsync`, then remount the stick read-only.
6. The UI says "Update ready: switch the car off and on".
7. After the flash, the existing rule renames `update` to `update.done`. The UI reports the new
   version (from `/etc/p2000-root-nand` or the manifest copy in the state).

- What it updates: root (UI, services, libraries) and, in a separate class, the kernel.
  **"Software" updates re-ship the running zImage** (the unit refuses the package unless the
  zImage's embedded id equals `/proc/device-tree/p2000,zimage-sha256`). U-Boot re-writes
  identical kernel bytes, a no-op proven on 2026-12-06. A kernel can then never be swapped by
  accident, and the rename rule applies unchanged. A **kernel-changing** package is allowed only
  for a kernel already qualified on the unit, and only with the recovery stick at hand. A bad
  kernel would re-flash itself at every cold start (its init never runs the rename), and only
  the Mac can break that loop.
- NAND risk added by Linux: **none** (FAT stick only). The NAND writes are U-Boot's own, the
  same as today's procedure.
- Power loss:
  - While staging: there is no `update`, so U-Boot flashes nothing. Leftover `ota/tmp/` is
    deleted at the next boot. FAT is not journalled, so a cut could damage the FAT. The
    `update`-last order plus the read-back means a damaged file is never flagged for flashing,
    and the stick is read-only from then on.
  - During U-Boot's flash: the kernel is written first. A cut in the root write leaves a partial
    volume, so init uses the stick root if the stick holds one. **Keep a `p2000-root.sqsh`
    fallback on the OTA stick.** `update` stays, so the next cold start re-flashes both
    (`uboot-recovery.md` section 7).
- Recovery: the proven stick paths (`recovery-root`, `install-root` with a known-good pair).
- Costs and limits:
  - A stick must stay in the port. That stick is also where the opt-in flags and the fallback
    root live.
  - Each software update re-flashes about 83 MB. Flash time is not measured [U], minutes [I]:
    the user must not crank or cut power while the vendor screen is up.
  - It needs a cold start, or a warm restart once `ark-restart` is qualified (loading it needs
    approval).
  - Do not stage while reverse is engaged: the updater is skipped when GPIO5 is low.
- Effort: about 3-5 days. Work items: the staging tool (static, in the root), the verifier,
  the manifest, a make-stick-style `package` mode on the Mac, the web UI hook, harness tests.

### D. Delivery channel and package security

- **Upload over the unit's AP (recommended).** The phone or laptop that joins `wlan0` AP opens
  the web UI (being designed in `research/webui/`) and uploads the package. The page gets no
  data from the internet: the user downloads the release to the phone first (Files app). A page
  served by the unit cannot fetch GitHub assets itself (no CORS headers, and no internet on the
  AP).
  - Upload only while parked and not reversing, and preferably with CarPlay idle. An 83 MB
    upload shares the radio with wireless CarPlay.
  - The upload endpoint needs authentication. An AP passphrase alone is weak because it is
    vendor-default on many units. Use a per-unit token, or require the operator's SSH identity
    and offer an `scp`-style path for laptops.
- **Internet through the phone (hotspot-client mode).** The single rtw88 dongle would leave AP
  mode (CarPlay drops), and AP+STA concurrency on it is unproven. CarPlay does not share the
  phone's internet. Deferred; it needs approval because it changes the Wi-Fi role.
- **Signed packages**:
  - Contents: a `manifest.json` with `product=p2000-openmmi`, `class` (`software` or `kernel`),
    a monotonically increasing `version`, `min_version`, the build id, and for each file its
    name, size and SHA-256. It also lists the zImage id and the root's **kmod ids** (from
    `check-ubi.py --kmod-id`), plus the size limits (zImage <= 0x400000, rootfs.img <= 688 PEBs
    so A3 stays possible, never > 848). The package also holds `manifest.sig`, an
    **ed25519** signature over the manifest bytes.
  - On-unit verifier: a small static nolibc tool like `p2000-statefs`, using TweetNaCl or
    Monocypher. The public key is built into the root image (read-only). Rotating the key is a
    root update signed with the old key.
  - The private key stays on the owner's Mac, outside the repo and out of logs, the same rule as
    the SSH keys.
  - The unit refuses a package on any of these:
    - a bad signature;
    - a wrong product;
    - a `version` at or below the stored one (stored in `p2000-state`; a downgrade only with a
      signed `allow_downgrade` plus a confirmation on screen);
    - `software` class with a zImage id that is not the running id;
    - root kmod ids that do not include the package's zImage id (the rule `make-stick.sh`
      enforces);
    - an oversize file;
    - free space on the stick below the package size plus the fallback root.

## 3. Comparison

| | A1 state | A3 addon (mtd6 tail) | B Linux writes root | **C stage on stick** |
| --- | --- | --- | --- | --- |
| Updates | config, assets, small deltas | UI and app bundle | root (kernel: no fallback) | root and kernel (kernel only when qualified) |
| New NAND write capability | none (mtd12 exists) | yes: 160 PEBs inside mtd6 | yes: all of mtd6 (+ mtd5) | **none** |
| Power loss | UBIFS journal (proven) | `upd_marker`/CRC, then base UI | stick root or recovery stick | no `update` = no flash; mid-flash = stick root plus re-flash at the next cold start |
| Recovery | wipe state | base UI automatic; `install-root` | recovery stick | proven stick paths |
| Needs a stick in the port | no | no | no | **yes** |
| Restart needed | UI restart | UI restart | reboot | cold start (or a qualified warm restart) |
| Effort | small | 1-2 weeks | 2-3 weeks+ | 3-5 days |
| Explicit approval | none new | partition table + guard range, root cap, first on-unit writes | write path to mtd6/mtd5 (advise against) | each on-unit rehearsal; later `ark-restart` load |

None of the options touch S-Loader, U-Boot, the env or userdata.

## 4. Staged plan

1. **Package and signing (offline).** Write the manifest spec, the signer (Mac), the verifier
   (static ARM), and a `make-stick.sh package` mode that writes a signed package from the same
   checks as `install-root`. The user can install a package by copying it to a stick on the Mac
   and running a "stage from stick" button on the unit. That is C without the network.
2. **C over the AP.** Add the web UI upload, streamed to the stick, and the "Update ready"
   prompt. Only the `software` class at first (running kernel re-shipped). Report
   `update.done` and the new version after the cold start.
3. **Warm restart (optional).** Qualify `ark-restart`, so "Install now" can reboot the unit
   instead of asking for an ignition cycle. Each module load needs the user's approval.
4. **A3 (optional, approval).** Add it only if 83 MB root re-flashes prove too slow or too
   disruptive for UI iterations.
5. **Kernel class.** Allow kernel packages only after each kernel has been qualified once by
   the Mac stick.

## 5. Test plan

Offline:
- Verifier vectors: a good package and every refusal (signature, product, downgrade, zImage id,
  kmod id, oversize, truncated file, wrong hash, extra token in `update`).
- Staging harness on a FAT32 disk image in QEMU: kill at random points (tmp copy, read-back,
  rename, `update` write), then check that `update` is either absent or the whole package
  verifies.
- Extend `nand-test.sh` for the rename rule with a re-shipped running kernel.
- For A3: `nandsim` with the new table, all root PEBs and mtd0-mtd11/mtd13 byte-identical, 12
  emulated cuts during a volume update, and the boot counter fallback.

On the unit (each step only with the user's go-ahead, recovery stick at hand, not reversing,
stable power):
1. **No-op software update**: upload a package whose `rootfs.img` and zImage equal what is
   installed. Cold start. Expect: the vendor screen, mtd6 and mtd5 SHA-256 unchanged,
   `rootfs_size`/`kernel_size` re-set, `update.done`, the version reported. **Measure the flash
   time.**
2. **Real software update** (UI change only), then the same checks. The UI shows the new build.
3. **Cut during staging** (unit switched off mid-upload). Expect: no `update`, an unchanged
   boot, and `ota/tmp` cleaned.
4. **Downgrade and wrong-kernel packages are refused** on the unit (nothing staged).
5. Optional and recoverable, so ask explicitly: **cut during U-Boot's root flash**. Expect: the
   stick root boots, and the next cold start completes the flash.
6. Optional: warm restart via `ark-restart` with a staged no-op package.

Open [U]: the flash time for an 83 MB root; the size of a UI delta (A1); who reads
`reversingtrack`; whether uploads disturb an active wireless CarPlay session; the long-term
reliability of a stick left in the port (heat, a vibration-induced FAT error before the next
cold start, mitigated by the read-only remount and the hashes in the manifest).

## 6. Implementation (offline), option A3: the addon partition

Date 2026-12-07. Built and tested offline only (host, QEMU + nandsim). **Nothing ran on the
unit, nothing was flashed, no NAND was written, no install kernel or root image was rebuilt.**
The user approved building this offline; every step on the unit needs its own approval
(section 6.8). Labels as above.

### 6.1 Layout and numbers

| Item | Value |
| --- | --- |
| Split | `rootfs` (mtd6) 0x5a0000 + **688 PEBs** (0x5600000) ends at 0x5ba0000; **`p2000-addon` = mtd14**, 0x5ba0000..0x6fa0000, the last **160 PEBs** (20 MiB) of the stock rootfs range, ending exactly where userdata (mtd7) starts [V `nand/ark_nand_ro.c` `ARK_ADDON_*`, `BUILD_BUG_ON`s; nandsim table] |
| Numbering | mtd0-mtd13 unchanged; the addon is **appended** after `stock-bbt`, so no user of a number moves. Userspace finds partitions by name (`nand-root.sh`, `p2000-statefs`, `flash-carry.sh`, the kernel command line's `ubi.mtd=rootfs`) [V grep] |
| Addon UBI | own UBI device (attached as ubi3), `max_beb_per1024` 2: 160 − 2 layout − 1 WL − 1 EBA − 2 bad-block reserve = **154 LEBs × 126,976 B = 19,554,304 B** for the one static volume `p2000-addon` [V nandsim: "static volume p2000-addon: 154 LEBs"]. Today's UI + app bundle (15.6 MB zstd-19, section 1) fits with about 3.9 MB to spare |
| Root cap | our root image ≤ **688 PEBs**, its volume ≤ **664 LEBs** (688 − 4 − 20 reserve). Today: 634 PEBs / 632 LEBs, so **32 LEBs (4.06 MB) of growth** [V `check-ubi.py --max-pebs 688` on `build/k612/rootfs-nand/rootfs.img` (a854ba16…): "634 of 688 PEBs", "664 available, 32 to spare"] |
| U-Boot | `filesystem` uses U-Boot's **own** built-in `mtdparts default` and scrubs `0x5a0000 0x6a00000`, the whole stock range (`uboot-recovery.md` section 7, 0x30c88): every root flash erases the addon too, so a fresh root starts with its built-in programs. Our kernel table does not reach U-Boot (its command line is fixed in the kernel config; the driver ignores partition parsers) |

**The split is conditional (driver, `ark_addon_decide`, reads only):** at probe the driver reads
the first page of every good block of the stock rootfs range. The UBI image sequence number of
mtd6 is taken from the first valid erase-counter header from the start. If **any** good block of
the 160-block tail carries a valid EC header **with that number**, the root's UBI image reaches
into the tail (a root image over 688 PEBs flashed anyway, or a stock UBIFS root that stock 3.4 has
auto-resized over all 848): the driver then registers the stock table (mtd6 848 blocks, **no
mtd14**) and logs why. So an oversize root can never be overwritten through the addon, and the
stock root case (recovery-root, flash carry from a stock root) keeps working. Anything else in
the tail (erased, the addon's own UBI image, garbage, an unreadable page) does not prevent the
split; `p2000-ota` refuses to format a tail that is neither empty nor its own. Cost: 160 page reads
at probe [I: tens of ms]; UBI's attach of mtd6 scans 160 fewer PEBs. `addon_split=0` (module
parameter) turns the split off. [U] the decision has not run on hardware or under QEMU (nandsim
does not use this driver); it is source-reviewed only.

### 6.2 Kernel driver (`nand/ark_nand_ro.c`)

- Partition table built at probe: the 14 stock/state entries, with the split `rootfs` shortened
  and `p2000-addon` appended. Every entry masks `MTD_WRITEABLE`; the probe still fails if any
  partition is writeable, and now also if `rootfs` has the wrong size for the decision or the
  addon partition is missing/unexpected (`ark_nfc_check_flags`).
- Write guard: a second range `[addon_first, addon_end)` with its **own** enable
  (`addon_enabled`), independent of p2000-state's. The latch accepts a SEQIN/ERASE1 row only
  inside an area whose switch is on, records which area it opened, and passes data-out,
  PAGEPROG and ERASE2 only while **that** area's switch is still on (switching one area off
  between a command and its confirm stops it, even if the other area is on). Without the split
  the addon range is empty.
- MTD entry points (`_erase`, `_write_oob`, `_block_markbad` wrappers) accept a range only if it
  lies entirely inside one switched-on area; ECC/raw/OOB page hooks check the page again.
- Run-time switch **`addon_write`** (`/sys/module/ark_nand_ro/parameters/addon_write`, 0600):
  refused before the MTD is registered (so a command-line value is refused), without the split,
  with `state_rw=0`, and after a failed read-back. 1 adds `MTD_WRITEABLE` to mtd14 alone and opens
  its guard range; 0 takes both back; logged with the writing process. Off at every boot.
- Read-back of every programmed page as before; a mismatch switches **both** areas off until
  reboot. New debugfs lines: `addon_split`, `addon`, `addon_area`, `addon_write`,
  `addon_writing`, `addon_pages_written`, `addon_blocks_erased`, `addon_range_refused`,
  `split_probe` (root image_seq, tail blocks with it / with any UBI header / unreadable).
- Kernel id unchanged by construction (no configuration or command-line change); the driver
  module grows from 16,295 to 20,204 B of text [M, `arm-linux-gnueabihf-size`, W=1 build silent].

### 6.3 `p2000-ota` (`ota/p2000-ota.c`, static nolibc, **37,556 B** ARM)

Commands `status`, `verify PKG`, `install [--switch] PKG`, `clear [--switch]`,
`check [--block] [--full]`, `detach`, `attach-ro NAME`, `detach-ubi`, `selftest`; exit codes 0 ok,
3 none/empty, 4 refused, 5 foreign, 6 busy, 7 incomplete. Ed25519 and SHA-512 from **Monocypher
4.0.2** (vendored unchanged in `ota/monocypher/`, BSD-2-Clause OR CC0, provenance and hashes in
its README; the same copy the 2026-11 DSP update daemon used). RFC 8032 vectors 1 and 2 are
checked before every verification.

Volume content (one static volume, written with `UBI_IOCVOLUP`: UBI sets the update marker before
the first byte and clears it after the last): the squashfs, zero padding to 4 KiB, the signed
`manifest.json`, its 64-byte signature, a 64-byte trailer (`P2000-OTA-ADDON1`, offsets, CRC). The
volume is created with UBI's skip-check flag like the root (no 15 MB CRC pass at every boot);
`install` reads the whole volume back and compares the payload's SHA-512, the manifest and the
signature; a mismatch empties the volume again (`UBI_IOCVOLUP` 0 bytes). `install` writes only to
an empty partition, an interrupted first format or its own UBI device (the read-only
classification of `p2000-statefs`), refuses while the addon is mounted (busy), does nothing when
the same signed manifest is installed and its payload verifies, and refuses a version not newer
than the installed one unless the signed manifest says `allow_downgrade`. With `--switch` it turns
`addon_write` on only after the package verified and off again on every exit path (after
detaching). `check` is the boot check: attach **read-only** (refused if the MTD is writeable),
exactly one static volume, no update marker, not corrupted, trailer valid, manifest signed and
compatible, squashfs super block (zstd, no xattr table, size); `--block` creates the ubiblock;
`--full` also hashes the payload (not done at boot: about 15 MB of NAND reads and SHA-512).

### 6.4 Package (`ota/make-package.py`)

A ustar archive with exactly `manifest.json`, `manifest.sig`, `overlay.sqsh` in that order
(reproducible: same tree and version give the same bytes). `overlay.sqsh`: zstd-19, 64 KiB
blocks, no xattrs, root-owned, times 0. Manifest (signed bytes, Ed25519 over `manifest.json`):
`format` 1, `product` p2000-openmmi, `class` software, `kind` addon, `version` (monotonic
integer), `min_root_version`, `kernel_id` and `kmod_id` (the NAND kernel's `/etc/p2000-kernel-id`;
the root must hold `usr/lib/p2000-kmod/<id>`), `payload_size`, `payload_sha512`, `files` (path,
size, SHA-256, mode, or symlink target), `allow_downgrade`, `build`. Only paths below
`opt/openp2000/`, `usr/share/openp2000/`, `usr/lib/openp2000/` (no `etc/`, no module trees, no key);
only regular files, directories and symlinks (no device nodes: no overlay whiteouts). Size limit
the 154-LEB volume.

**The signing key** (owner, on the Mac, never in a repository, a log or a chat):

    python3 kernel-boot/k612/ota/make-package.py keygen --out ~/.config/p2000-ota/signing-key.pem
    # -> private key 0600 (back it up offline), public key in signing-key.pem.pub (64 hex digits)
    OTA_PUBKEY=~/.config/p2000-ota/signing-key.pem.pub OTA_VERSION=2026120700 \
      sh kernel-boot/k612/rootfs-nand/build.sh        # bakes /etc/openp2000/ota-pubkey.ed25519 (public)
    python3 kernel-boot/k612/ota/make-package.py build --key ~/.config/p2000-ota/signing-key.pem \
      --tree <dir with opt/openp2000/...> --version 2026120701 --kernel-id <id> --out openp2000-addon.p2000pkg

`keygen` refuses a path inside a Git work tree. Rotating the key = a root image with the new public
key (via U-Boot, as every root). The tests use throwaway keys made in a container's `/tmp`.

### 6.5 Boot (`install/addon-root.sh`) and the hook for `nand-root.sh`

**The one line to add to `install/nand-root.sh`**, in `nand_root_up`, directly after the `fi`
that closes the overlay block (the one ending with `nand_why="overlay FAILED"; ... return 1`)
and before `mount -o bind /dev /newroot/dev`:

    	[ -f /lib/p2000/addon-root.sh ] && . /lib/p2000/addon-root.sh && addon_root_up

(applied by the nandsim test to a copy of `nand-root.sh`; `install/inner.sh` already puts
`/lib/p2000/addon-root.sh` and `/bin/p2000-ota` into the NAND initramfs and `install/verify.sh`
checks both). `addon_root_up` never fails the root. It uses the addon only if: the root carries
`/etc/openp2000/ota-pubkey.ed25519` (otherwise nothing is attached or read at all); no
`p2000-addon.off` on the stick and no `/etc/openp2000/addon.disable` in the root; mtd14 exists;
`p2000-ota check --block` passes (version ≥ the root's `/etc/openp2000/ota-version`, kernel and
kmod ids match); the failure counter is below 3; the squashfs mounts and holds only directories
on the way to, and files/directories/symlinks below, the three allowed prefixes. Then it
unmounts the plain overlay (nothing is open in it yet) and mounts
`lowerdir=/r/addon:/r/ro` with the same RAM upper and work directories (on failure the plain
overlay again). `/run/p2000-addon.src` names the version. Install from a stick at boot:
`p2000-addon.pkg` **plus** the opt-in `p2000-addon-flash.on` (and no `.off`): `p2000-ota install
--switch` before the check; the same package on later boots writes nothing.

**Failure counter (minimal).** Only with the flash state (p2000-state). Before the overlay:
p2000-state is attached **read-only** as ubi4 (`p2000-ota attach-ro`, refused if writeable; its
switch is still off at this point), UBIFS mounted `-o ro`, `openmmi-addon/boots` ("VERSION COUNT")
read, unmounted, detached. COUNT ≥ 3 for the installed version: skipped (logged; remove the file
or install another version to retry). When used, a background watcher waits (≤ 180 s) for
`state_flash_up`'s read-write mount at `/r/state`, writes COUNT+1, waits (≤ 600 s) for `done` in
`/run/p2000-autostart.status`, and 30 s later, if `openp2000-ui` (when the autostart started it) and
`livi-core` (when started) are alive, writes 0. Without a flash state: no counter (logged); the
stick's `p2000-addon.off` is the way back. Limits [I]: a car switched off within about 75 s of
the autostart's end counts as a failed boot (three such short trips in a row skip the addon); a
UI that dies later than 30 s after `done` is not caught.

### 6.6 Root cap enforced

`rootfs-nand/check-ubi.py --max-pebs N` (default 848, unchanged behaviour); `rootfs-nand/build.sh`
checks our image with `--max-pebs 688` (and reports the cap); `install/make-stick.sh install-root`
refuses an image over 688 PEBs or a volume over 664 (recovery-root keeps 848/824 for the stock
root). `build.sh` also gained `OTA_PUBKEY=` and `OTA_VERSION=` (default: neither file in the image,
checked both ways).

### 6.7 Tests

- **Write guard** (`nand/write-path-test.sh`): **56 checks, 0 failed** (35 before). New: the
  addon range = the last 160 of the 848 blocks ending at userdata; exhaustive over all 65,536 pages
  and 1,024 blocks for each switch combination (off/off: 0; state only: 1,600 pages/25 blocks;
  addon only: 10,240 pages/160 blocks; both: 11,840/185); with `addon_write` alone: last page and
  block of the split rootfs refused, first/last addon page and last addon block pass, first
  userdata page/block refused, first p2000-state page/block refused; `state_write` alone opens no
  addon page; no split = nothing; a switch going off between SEQIN/ERASE1 and its confirm stops it
  even with the other area on. On-flash format check unchanged: PASS (1,776 stock pages).
- **Package and verifier** (`ota/ota-host-test.sh`, host build of `p2000-ota` from the same
  source): **46 checks, 0 failed**: RFC 8032 vectors; good package (OpenSSL signature verified by
  Monocypher), reproducible, version = root's accepted; refused: other key, tampered manifest,
  tampered/short signature, no key in the root, tampered payload, short payload, truncation inside
  the payload / manifest / first header, trailing bytes, an extra entry, wrong entry order, gzip
  squashfs, a squashfs naming an xattr table, older than the root, `min_root_version` above the
  root, wrong kernel id, `kmod_id` ≠ kernel id, root without the module tree, unreadable root
  version, wrong product/class/format, oversize (make-package and a hand-signed manifest), paths
  outside the prefixes (four cases), duplicate key, trailing JSON, NUL; make-package refuses a file
  outside the prefixes and a FIFO; `keygen` refuses a Git work tree and makes a 0600 key elsewhere.
- **QEMU + nandsim** (`ota/addon-nandsim-test.sh 12`): **67 checks, 0 failed** in two boots
  (results `build/k612/ota/nandsim/results.txt`). nandsim built in with the unit chip's ID and
  ark_nand_ro's table **with the split** (rootfs 688 blocks, mtd14 `p2000-addon`), every partition
  read-only; writable test aliases of p2000-addon and p2000-state stand for the switched-on MTDs
  (nandsim has no switch); UBI/UBIFS as modules so a "reboot" (all unmounted, rmmod, `insmod ubi
  mtd=rootfs block=0,rootfs`) keeps the chip; `nand_root_up` from a copy of `nand-root.sh` with the
  hook line, `addon-root.sh`, `p2000-ota`, `p2000-statefs` (nolibc builds). Shown:
  - default boot (no addon): plain root, **all 15 partitions byte-identical, nandsim erase count
    unchanged**; writes to rootfs, p2000-addon (switch off), p2000-state, userdata refused;
  - verify (good, other key, wrong kernel) writes nothing; install without the switch refused,
    nothing written; install 101: UBI formatted, 154-LEB static volume, read back equal, **only
    p2000-addon changed** (mtd0-mtd13 byte-identical), no bad block, detached afterwards;
  - reboot: **overlay visible** (addon `openp2000-ui`, new file, 3 MB blob SHA-512 over the root's;
    a root-only file still there; ubi3 read-only; RAM upper layer writable), the boot wrote
    nothing; install while mounted: busy (6); the same package again: nothing written; 100 over
    101: refused;
  - stick: package without `p2000-addon-flash.on` ignored; with it, 102 installed and used in the
    same boot; next boot "already installed", nothing written; `p2000-addon.off`: plain root;
  - interrupted install (update stopped after 1.5 MB): next boot "update incomplete", **plain
    root**; a complete install afterwards works;
  - **12 of 12 UBI-emulated power cuts** during the install (after 3..39 EC/VID header writes):
    every boot saw "update incomplete" and the plain root, never a mixed addon; afterwards a
    complete install works; mtd0-mtd13 still identical, no bad block;
  - failure counter: count 3 for the installed version → skipped, plain root, the peek attach
    detached again; another version's count ignored; the watcher adds 1 once the state is mounted
    read-write, sets 0 when the autostart is done and the UI is alive, keeps 1 when the UI died;
  - `clear`: all 160 blocks erased, nothing else touched, plain root after; one page of foreign
    data in p2000-addon: install and clear refused (5), nothing written or erased;
  - second boot, a root **without** the key: the addon is not even attached, nothing written.

  Found on the way: nandsim exposes its erase counter (`nandsim_wear_report`) only on a registered
  master MTD (`MTD_PARTITIONED_MASTER`, drivers/mtd/nand/raw/nandsim.c:510); this test enables it.
  `nand/state-nandsim-test.sh` builds without it, so its "nandsim erase count unchanged" checks
  compare two empty strings (its partition-hash checks are unaffected). Not changed here.

### 6.8 What needs the user's explicit approval on the unit (in this order, each separately)

1. **Flashing a NAND kernel with this driver** (U-Boot `kernel` token, the proven path). It
   changes what Linux sees: mtd6 688 blocks and mtd14 `p2000-addon` (read-only) when the tail is
   free, which it is after the last `install-root` (U-Boot scrubbed it). Read-only checks after
   boot: `dmesg | grep "rootfs split"`, `cat /proc/mtd` (15 entries), no `0x400` in any
   `/sys/class/mtd/mtd*/flags`, `addon_write` = N, debugfs `split_probe`, the root still boots
   from mtd6 (UBI attaches the 634-PEB image within 688), SHA-256 of mtd0-mtd13 unchanged across a
   restart, `p2000-ota status` → `empty (160 erased)`.
2. **A root image with `OTA_PUBKEY`** (and `OTA_VERSION`) via `make-stick.sh install-root` (U-Boot
   `filesystem`). Without it the addon is never even attached.
3. **The first enabling of addon writes**: the first `p2000-ota install --switch` (from SSH while
   the addon is not mounted, i.e. booted with `p2000-addon.off`, or from a stick with
   `p2000-addon.pkg` + `p2000-addon-flash.on`). This is the first write ever to mtd14 (UBI formats
   it). Before: hashes of mtd0-mtd13; after: identical, debugfs `addon_pages_written` > 0,
   `verify_failed=0`, `addon_range_refused=0`; then a restart with the addon in use.
4. **The failure counter's writes into p2000-state** (one small sync file, two writes per boot with
   the addon) and its read-only peek attach of p2000-state at boot.
5. `p2000-ota clear --switch` (erases mtd14) whenever the addon should go; optional: a power cut
   during an install (expect the plain root at the next boot).

### 6.9 Files

| File | Change |
| --- | --- |
| `nand/ark_nand_ro.c` | conditional split, mtd14, second guard range with its own switch `addon_write`, wrappers, counters, debugfs |
| `nand/wguard-test.c` | addon range tests (exhaustive per switch combination, boundaries, races) |
| `nand/README.md` | `addon_split`, `addon_write`, mtd14 |
| `ota/p2000-ota.c`, `ota/monocypher/`, `ota/nolibc-shim/stddef.h` | new: the tool, Monocypher 4.0.2, a stddef.h for the nolibc build |
| `ota/make-package.py` | new: keygen, pubkey, build, inspect |
| `ota/ota-host-test.sh`, `ota/ota_host_test.py` | new: host tests |
| `ota/addon-nandsim-test.sh`, `ota/addon-guest.sh` | new: QEMU + nandsim test |
| `install/addon-root.sh` | new: boot logic (sourced by the one-line hook) |
| `install/inner.sh`, `install/verify.sh` | build `p2000-ota`, put it and `addon-root.sh` into the NAND initramfs; verify both, `addon_write` off by default, 15 `ARK_PART` entries |
| `rootfs-nand/check-ubi.py`, `rootfs-nand/build.sh`, `install/make-stick.sh` | root cap 688 PEBs / 664 LEBs; `OTA_PUBKEY`, `OTA_VERSION` |
| `install/nand-root.sh` | **not changed here** (another agent's file): the one-line hook above |
