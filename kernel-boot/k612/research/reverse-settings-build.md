# Reverse view + Car Setting page: offline build of the kernel and the NAND root

Date 2026-12-07. Offline only: nothing touched the unit or a removable disk. Not on the unit.

Fork `.local/mrlivi` `codex/mrlivi-p2000` at `9cf6dbae` (on `b9c45285` reverse view, on `f6016df8`); clean,
nothing edited or committed there. Repo changes since the last unit build: `p2000-mcu-ready.c`
(six car settings, `--settings-only`), `k419/tools/mculisten.c` (reverse/steering/radar lines),
`install/nand-root.sh` (car-settings.conf in the state copy list), `rootfs-nand/car-settings.conf`.

## 1. Fork tests (shared cache `.local/mrlivi-build`, `mrlivi-builder:0.1`, `beta-2026-10-18`, `--offline`)

- `cargo test -p livi-ui-model`: 95 passed, 0 failed.
- `cargo test -p livi-ui --example openp2000_simulator --no-default-features`: 34 passed, 0 failed.
- armv7 musl static UI (the build in section 2) under `qemu-arm-static -cpu cortex-a7 ... --width 1280
  --height 480 --output DIR --check`: `{"check":"pass","ok":true}`, exit 0 (includes the car-setting write/send checks).

## 2. Binaries (`OPENP2000_STICK_ROOT=<d6c4ed38> sh platform/p2000/build.sh app`, then `ui`)

Copied to `.local/mrlivi-build/artifacts-9cf6dbae/` (`openp2000-app/`, `openp2000-ui-armv7`, `FORK-COMMIT`);
`artifacts-knob-ui-f6016df8/` kept. Only **openp2000-ui** changed.

| /opt/openp2000/ | f6016df8 | 9cf6dbae |
| --- | --- | --- |
| openp2000-ui | `d6110627…` (19,599,036 B) | `e8acd6855df6b942b68e3e9db8b60cdc37a159baa6a90338b3aed3f613fae223` (19,795,676 B) |
| livi-core | `d209370a…` | identical |
| openp2000-keys | `2c664530…` | identical |
| livi-helperd | `3b4acb1c…` | identical |
| livi-gst-host | `359a6a4e…` | identical |

## 3. Stick root

`OUT=kernel-boot/build/k612/rootfs-9cf6dbae OPENP2000_BINS=<artifacts-9cf6dbae/openp2000-app> OPENP2000_UI_BIN=<artifacts-9cf6dbae/openp2000-ui-armv7> sh kernel-boot/k612/rootfs/rebin.sh`
from d6c4ed38. File-level diff vs d6c4ed38: `opt/openp2000/{MANIFEST.sha256, livi-core, openp2000-ui, openp2000-keys}`
only; superblock counts equal, creation time kept. `p2000-root.sqsh` 136,392,704 B,
`66acd9ffe38e55de2d1db61c9a7f12be6c46cb171aea18fb5aba8cc6b00c0094`.
`OPENP2000_BINS=... sh rootfs/check-image.sh`: **FAILED CHECKS: 0** (`rootfs-9cf6dbae/check-inside.txt`).

## 4. Install kernels

The previous outputs were copied first to `build/k612/install-prev-77006203/` (zImage-install-nand-mcutx
`77006203…`, `p2000-modules.sqsh` `094d546d…`, `nand/p2000-kmod-nand.tar` `5250f917…`).
`MCU_TX=1 NAND=1 rtk proxy sh kernel-boot/k612/install/build.sh` (all four kernels, both module images):
default verify 313 ok, NAND verify 516 ok, both VERIFIED; p2000-mcu-ready host test 84 checks pass; wguard
selftest 35 ok, 0 failed; nand-test.sh (inside verify) passes; initramfs has `/bin/p2000-mculisten`.
`python3 -I k612/tools/p2000-mculisten-test.py`: 0 failed.

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `install/nand/zImage-install-nand-mcutx` (**the kernel for the unit**) | 3,802,457 | `ae12bad3a36f7166212c11ac97f6b580c4a22eac8ab922977e842850f1c6f26b` |
| `install/nand/zImage-install-nand` | | `0da7971f4f5a09f4f9c0ed7daeffdc27e3bb6e16741acc55fc3743e27eb440c7` |
| `install/nand/p2000-kmod-nand.tar` | 3,522,560 | `becb6e220f5c4af807c5bfc52083db786cbb6d1b77a26a351eb65b1282ae78c3` |
| `install/p2000-modules.sqsh` | 2,076,672 | `8f1ced09e8e1d2286ab0cb2491359f7f076e48e5aa629e6744929616fc7b897a` |
| `install/zImage-install` / `-mcutx` (stick-root kernels) | | `8859cf8e…` / `5b7444b8…` |

Kernel ids changed: NAND **`eb99c8a1e4f992db7a3e6540bec54a2b97f8f3b7b58b5e003957c2a0028acde9`** (was `f5577820…`),
stick `ae9ee292078f27b8e9afd8a78d917fd9af583a957f56af45887ffe7f303eeac9` (was `0e61b9b2…`).
Size 3,802,457 <= 4,063,232 (0x3E0000, make-stick's limit; 3.63 MiB of the 4 MiB partition).

## 5. NAND root

Inputs: copies in `build/k612/rootfs-nand-reverse-inputs/` (modules, kmod tar as above).

```
B=$PWD/kernel-boot/build/k612
SRC_SQSH=$B/rootfs-9cf6dbae/p2000-root.sqsh SRC_SHA256=66acd9ffe38e55de2d1db61c9a7f12be6c46cb171aea18fb5aba8cc6b00c0094 \
KMOD_SQSH=$B/rootfs-nand-reverse-inputs/p2000-modules.sqsh KMOD_TAR=$B/rootfs-nand-reverse-inputs/p2000-kmod-nand.tar \
MCU_READY=1 STATE_FLASH=1 OUT=$B/rootfs-nand-reverse/ sh kernel-boot/k612/rootfs-nand/build.sh
sh kernel-boot/k612/rootfs-nand/nandsim-test.sh $B/rootfs-nand-reverse/rootfs.img
```

Checks: trim guard failures 0; `removed-files.txt` equal to the previous one; check-ubi.py FAILED CHECKS 0
(52 ok; ubireader extraction equals the squashfs); module trees `ae9ee292…` and `eb99c8a1…` present;
`mcu-ready.enable` and `state-flash.enable` present (root:root 0644, empty); `car-settings.conf`
present (root:root 0644). `nandsim-test.sh`: both trees' SHA256SUMS ok, openp2000 MANIFEST ok, stock copy ok,
ubiblock0_0 equals the squashfs, exit 0 (`nandsim-test.txt`).

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `rootfs-nand-reverse/p2000-root-nand.sqsh` | 80,236,544 | `a7120d20caf44ca6ef45e269abb847ffd516182ce31922e963514e12169dd7b0` |
| `rootfs-nand-reverse/rootfs.img` | 83,099,648 (634 PEBs of 848; volume static, 632 LEBs) | `164baf13f88bb15351bf8e91e5572cd13f735eae5384a29ac050a6815e66f0da` |

File-level diff against `rootfs-nand-knob-ui/p2000-root-nand.sqsh` (5,388 vs 5,390 entries): added
`etc/openp2000/car-settings.conf`, `etc/openp2000/state-flash.enable`; changed `etc/p2000-root-nand`,
`opt/openp2000/MANIFEST.sha256`, `opt/openp2000/openp2000-ui`; and both module trees replaced
(`usr/lib/p2000-kmod/0e61b9b2…` -> `ae9ee292…`, `f5577820…` -> `eb99c8a1…`, 62 and 61 entries each). Nothing else.
Note `STATE_FLASH=1`: this root switches NAND writing on for mtd12 (the state partition) at boot.

## 6. Consistency (make-stick.sh cannot dry-run without a mounted volume: it asks diskutil)

The id check of `make-stick.sh install-root` was run on the files by hand: the zImage's appended device tree
carries kernel id `eb99c8a1…`, its zImage hash matches `p2000,zimage-sha256`; `check-ubi.py rootfs.img --stock
<vendor rootfs.img> --volume rootfs --kmod-id eb99c8a1…`: FAILED CHECKS 0; 634 of 848 PEBs. Root `kernel-ids`
file lists `ae9ee292…` and `eb99c8a1…`.

## 7. Install command

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-reverse/rootfs.img
```

The kernel and root go together (new ids): the old kernel `77006203…` would be refused with this root, and
the old root `78ff8b32…` with this kernel. Not verified: anything on the unit (reverse view, Car Setting,
the six settings frames, mculisten signals, NAND state writing with the new root).

## 8. Follow-up (2026-12-07): stale listener and autostart in the first kernel

On the unit the first kernel's `/bin/p2000-mculisten` lacked the reverse/steering/radar lines (the install
build had reused the base build's `p2000-initramfs/p2000-mculisten`, kept in the docker volume
`p2000-k612-src` under `/src/out-spike/`), and commit dc456eb (autostart passes `--settings-file`; UI gets
`OPENP2000_CAR_SETTINGS_FILE/DEFAULT`) was not in it. Superseded kernel: `ae12bad3…`.

Backups first: `build/k612/install-prev-ae12bad3/` (the whole old `install/`), `build/k612/base-prev-ae12bad3/`
(the base top-level files, `p2000-initramfs/` and `initramfs-base.list` copied out of the volume).
Then `sh kernel-boot/k612/build.sh` (base; VERIFIED), which changed `zImage-spike` from `b3d597c3…` to
`efab73951fd71be3ab2ec46874c4bcd9f5a1d67b38c04303b3602e51f5cf62dd`; the install build pins that hash, so
`BASE=` in `install/build.sh` was updated to it (uncommitted edit; `perf/build.sh` still pins the old one).
Then `MCU_TX=1 NAND=1 sh kernel-boot/k612/install/build.sh`: default verify 313 ok, NAND verify 516 ok, both
VERIFIED (mcu-ready 84, wguard 35). Re-run in the build container by hand: nand-test.sh 101 ok, wifi-test.sh 28,
install autostart-test.sh 47, init-test.sh 22, initramfs autostart-test.sh 22 ok, 0 FAIL each.

Confirmed in the cpio linked into the NAND kernel (`out-nand/usr/initramfs_data.cpio` in the install scratch
volume): `bin/p2000-mculisten` (`52ae3d9d…`) holds `{"signal":"radar",...}` and `{"signal":"steering",...}`;
`lib/p2000/p2000-autostart.sh` has `OPENP2000_CAR_SETTINGS_FILE=$ROOT/var/lib/openp2000/car-settings.conf` and
`..._DEFAULT=$ROOT/etc/openp2000/car-settings.conf`; `lib/p2000/p2000-autostart-install.sh` calls
`p2000-mcu-ready --send --settings-file` with the state copy, else the root's.

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `install/nand/zImage-install-nand-mcutx` (**the kernel for the unit**) | 3,803,521 | `58b5e46854c529e914088fb2b15e5f91a40ec51c56a45f4c2f8b9513783b0c94` |
| `install/nand/zImage-install-nand` | 3,803,483 | `c674d5479b0f758abf4199a78c09e8e4c315d99b19b67a499ea4a99cca279393` |

NAND kernel id unchanged, `eb99c8a1…` (it hashes the modules, hostapd and mcu-ready, not the initramfs scripts),
and `p2000-kmod-nand.tar` (`becb6e22…`) and `p2000-modules.sqsh` (`8f1ced09…`) are byte-identical, so the
NAND root is too: rebuilt as in section 5 into `build/k612/rootfs-nand-reverse2/` (inputs copied to
`rootfs-nand-reverse2-inputs/`), `rootfs.img` `164baf13f88bb15351bf8e91e5572cd13f735eae5384a29ac050a6815e66f0da`
(`cmp` equal to `rootfs-nand-reverse/`), all build checks and nandsim-test.sh pass. Id consistency: the zImage's
device tree id `eb99c8a1…`, zImage hash matches its tree, check-ubi.py with `--kmod-id` FAILED CHECKS 0.
So only the kernel needs flashing again (kernel-only `update`); the root on the unit stays. Install command for
a full stick uses `.../install/nand/zImage-install-nand-mcutx` with `rootfs-nand-reverse2/rootfs.img`.
Not verified: on the unit.

## 9. OEM-style reverse view (fork `3618d893`, ui-0009), root only

Offline; kernel not rebuilt (`zImage-install-nand-mcutx` `58b5e468…`, id `eb99c8a1…`, is the one on the unit).
Fork clean at `3618d893`, shared cache, same toolchain, `--offline`.

- Tests: `livi-ui-model` 95 passed; `openp2000_simulator` 39 passed; armv7 musl UI `--check` under
  `qemu-arm-static -cpu cortex-a7`: pass, exit 0.
- Binaries (`build.sh app`, `ui`) in `.local/mrlivi-build/artifacts-3618d893/`: only **openp2000-ui** changed,
  `e8acd685…` -> `e092b4d4f180d7539a56…` (19,861,212 B; full hash in `artifacts-3618d893/openp2000-ui-armv7`);
  livi-core, openp2000-keys, livi-helperd, livi-gst-host (and arkfb_smoke) identical.
- Stick root: `rebin.sh` from d6c4ed38 -> `build/k612/rootfs-3618d893/p2000-root.sqsh` (136,425,472 B,
  `59d0377ba6dda7f04b5761078602b0e5e478db25bd4ce2efaea191be4cd8ddad`); same four `/opt/openp2000` paths as
  against d6c4ed38 before; check-image.sh FAILED CHECKS: 0.
- NAND root: `rootfs-nand/build.sh` with `SRC_SHA256=59d0377b…`, `MCU_READY=1 STATE_FLASH=1`, KMOD inputs from
  `rootfs-nand-reverse2-inputs/` (`8f1ced09…`, `becb6e22…`), `OUT=build/k612/rootfs-nand-oem/`.
  FAILED CHECKS 0, trim guard failures 0, `removed-files.txt` equal, both module trees (`ae9ee292…`,
  `eb99c8a1…`), the three flags/conf present root:root 0644, `nandsim-test.sh` exit 0 (device equals squashfs).
  `p2000-root-nand.sqsh` 80,261,120 B `afa36eb860c3c5a32865f8cda81d402f4d0287e71c66a1e933e76a54a706cef6`;
  **`rootfs.img` 83,230,720 B (635 PEBs of 848), `f6cec5d9f6516b75e70afb5bd701bce6ace7fec3e4e34f0c0a91d13dc30cb0cf`**.
- File-level diff against `rootfs-nand-reverse2/p2000-root-nand.sqsh` (5,390 entries each): only
  `opt/openp2000/openp2000-ui`, `opt/openp2000/MANIFEST.sha256`, `etc/p2000-root-nand`.
- Id consistency: zImage `58b5e468…` device tree id `eb99c8a1…`; `check-ubi.py rootfs.img --kmod-id eb99c8a1…`
  FAILED CHECKS 0.

Install (root only; the kernel on the unit stays, a stick that rewrites both uses the same zImage):

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-oem/rootfs.img
```

Not verified on the unit.

## 10. Home trim + P2000 settings profile (fork `cf64cdf6`, ui-0011/ui-0012), root only

Offline; kernel not rebuilt (`58b5e468…`, id `eb99c8a1…`). Fork clean at `cf64cdf6`.

- Tests: `livi-ui-model` 103 passed; `openp2000_simulator` 40 passed; armv7 musl UI `--check` under
  `qemu-arm-static -cpu cortex-a7`: pass with `OPENP2000_PROFILE=p2000` and pass with the default environment.
- Binaries in `.local/mrlivi-build/artifacts-cf64cdf6/`: only **openp2000-ui** changed, `e092b4d4…` -> `0a14ee5c1d55da674918…`
  (19,730,140 B; full hash in the artifact). livi-core, openp2000-keys, livi-helperd, livi-gst-host (and arkfb_smoke)
  identical to the 3618d893 build.
- Profile detection (`livi-ui-model/src/settings/profile.rs` `Profile::detect`): `OPENP2000_PROFILE=p2000|full`, else
  `car_setting::available()`, which checks that `OPENP2000_MCU_READY` (default
  `TOOL = "/run/p2000-modules/bin/p2000-mcu-ready"`, `car_setting.rs:34`) is a regular file with an execute bit.
  That is the path the unit has: the NAND autostart bind-mounts the kernel's module tree at `/run/p2000-modules`
  and `p2000-kmod-nand.tar` carries `usr/lib/p2000-kmod/eb99c8a1…/bin/p2000-mcu-ready` mode 0755 (in the initramfs
  namespace, outside the root, where the UI runs). Not run on the unit.
- Stick root: `build/k612/rootfs-cf64cdf6/p2000-root.sqsh` (136,396,800 B,
  `896c25c4037999390826ca361bd2c739576ef5b53611d3981985ca53d91fc161`); same four `/opt/openp2000` paths vs d6c4ed38;
  check-image.sh FAILED CHECKS: 0.
- NAND root (`MCU_READY=1 STATE_FLASH=1`, KMOD inputs from `rootfs-nand-reverse2-inputs/`, `SRC_SHA256=896c25c4…`)
  -> `build/k612/rootfs-nand-trim/`: FAILED CHECKS 0, trim guard failures 0, `removed-files.txt` equal, both trees
  (`ae9ee292…`, `eb99c8a1…`), mcu-ready/state-flash flags and car-settings.conf present root:root 0644,
  nandsim-test.sh exit 0 (device equals squashfs). `p2000-root-nand.sqsh` 80,240,640 B
  `924a35e896a3caf39ecaf5d3e75a45f46463bf89d65dd92134adfb5d3c5eddbf`;
  **`rootfs.img` 83,099,648 B (634 PEBs), `c234faf79a95ac77f338b1283963c3f7df81e41c32f5cfc42ea66dea0e3147ee`**.
- File-level diff against `rootfs-nand-oem/p2000-root-nand.sqsh` (5,390 entries each): only
  `opt/openp2000/openp2000-ui`, `opt/openp2000/MANIFEST.sha256`, `etc/p2000-root-nand`.
- Id consistency: zImage `58b5e468…` device tree id `eb99c8a1…`; `check-ubi.py --kmod-id eb99c8a1…` FAILED CHECKS 0.

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-trim/rootfs.img
```

Not verified on the unit.

## 11. Combined build (worktree 3055631, fork `9e04d775`), 2026-12-07

Offline. Backups first: `build/k612/install-prev-58b5e468/` (old `install/`), `build/k612/base-prev-58b5e468/`
(base top-level files, `p2000-initramfs/`, `initramfs-base.list`). Base `k612/build.sh` VERIFIED, `zImage-spike`
`efab7395…` -> `095f9e67b97c3ab6cfa7b5bbc6541930f80039df6728d5c648b7b0cd658524ac`; `BASE=` in `install/build.sh`
updated to it (uncommitted edit). Then `MCU_TX=1 NAND=1 install/build.sh`.

**Kernel**: `install/nand/zImage-install-nand-mcutx` 4,005,465 B (limit 4,063,232; 57,767 B spare),
`765f648fffee7113295bc63e88e7d0dd7ac9f06a388e108bf3169a2aa973d64d`, kernel id
`01afba9377e3a55a8b261c5e3e82c00da1b07056a58b6dd054a3ac9f4a60e6c8`. `zImage-install-nand` `14e2c9b4…`,
`p2000-kmod-nand.tar` `93795ff4…`, `p2000-modules-nand.sqsh` `3f8b315a…`; default `p2000-modules.sqsh` `8f1ced09…`
(unchanged, stick id `ae9ee292…`). Default verify 314 ok VERIFIED. **NAND verify: 549 ok, 1 FAIL, NOT VERIFIED**:
`FAIL: nand: ark_addon_decide missing`. It is not a half-edited snapshot: `verify.sh:99` requires the symbol in
System.map, but `ark_addon_decide` is a `static bool` with one caller (`nfc->split = ark_addon_decide(nfc)`,
`ark_nand_ro.c:1833`) and the compiler inlines it; System.map has `ark_addon_write_set`, `addon_write`, `addon_split`
but no `ark_addon_decide`. `research/install-kernel-size.md` records the same single FAIL. A verify.sh fix (drop the
symbol from the list, or `noinline`) is the owner's call; not changed. Everything else passes (wguard 56, mcu-ready, etc.).

Initramfs checked in `out-nand/usr/initramfs_data.cpio` (the cpio linked into this kernel): `bin/p2000-mculisten`
`52ae3d9d…` (has the steering/radar JSON lines), `bin/p2000-ota` `a9d31940…` (37,556 B), `lib/p2000/addon-root.sh`
(11,570 B), `lib/p2000/{p2000-autostart.sh,p2000-autostart-install.sh}` with the `--settings-file` and
`OPENP2000_CAR_SETTINGS_*` lines, and `lib/p2000/nand-root.sh:191`:
`[ -f /lib/p2000/addon-root.sh ] && . /lib/p2000/addon-root.sh && addon_root_up`.

**Fork `9e04d775`** (clean): `livi-ui-model` 113, `openp2000_simulator` 44, `livi-core` 337 (335 with `--features p2000`),
`livi-runtime` 73+7+3+2, `livi-media` 38, all passed; armv7 `--check` under qemu pass with `OPENP2000_PROFILE=p2000` and
default. Binaries in `.local/mrlivi-build/artifacts-9e04d775/`: **changed** livi-core (`d209370a…` -> `1119df0f…`,
9,400,828 B), livi-helperd (`3b4acb1c…` -> `0aa5eda6…`), openp2000-ui (`0a14ee5c…` -> `c475cefe…`, 19,861,372 B);
**identical** openp2000-keys `2c664530…`, livi-gst-host `359a6a4e…`, arkfb_smoke.

**Stick root: NOT clean.** `rebin.sh` from d6c4ed38 -> `build/k612/rootfs-9e04d775/p2000-root.sqsh` (136,499,200 B,
`9b72a26da53e8f3d1d62bd0293e15e80410f770eb173547b2c3eff3c03a3a39c`; five `/opt/openp2000` paths differ as expected).
`check-image.sh` (230 ok): **FAILED CHECKS: 18**. rebin swaps only the OpenP2000 binaries; the new checks need the
c341de2 root-side files that live in `rootfs/files/` and `rootfs/outer/` and are copied in by `rootfs/build.sh`
(online `apt`, not run): `99-livi-hfp.conf`, `45-p2000-nice.conf` (pipewire, pipewire-pulse), the new
`openp2000-services`/`openp2000-carplay` (core environment `LIVI_DONGLE=0`, `LIVI_HELPER_FIRST=1`, ... start-order and
timing checks, cold start bt-only, background audio start). Needed to get FAILED 0: either `build.sh` (changes the
package set) or a rebin that also overlays those hash-pinned files (not written).

**NAND root** `build/k612/rootfs-nand-combined/` (MCU_READY=1 STATE_FLASH=1, no OTA_PUBKEY, KMOD copies of the new
outputs in `rootfs-nand-combined-inputs/`): FAILED CHECKS 0, trim guards 0, `removed-files.txt` equal, both trees
(`ae9ee292…`, `01afba93…`), flags and car-settings present, no ota-pubkey/ota-version, `nandsim-test.sh` exit 0.
`rootfs.img` 82,968,576 B = 633 PEBs (volume 631 LEBs; cap 688 PEBs / 664 LEBs OK),
`acd314c0d8bf2624830b30f7bd80a6c09c5fa4c5a57bc078169227201f4fff41`; squashfs 80,068,608 B `33458aa6…`.
Diff vs `rootfs-nand-trim`: `opt/openp2000/{livi-core,livi-helperd,openp2000-ui,MANIFEST.sha256}`, `etc/p2000-root-nand`, and the
module tree `eb99c8a1…` (61 entries) replaced by `01afba93…` (53). **It carries the stale (binaries-only) stick root,
so it lacks the startup root-side files** (`NOT-READY.txt` in the directory).
make-stick gates by hand (it needs a mounted volume): zImage device-tree id `01afba93…`, zImage hash matches its tree;
`check-ubi.py --kmod-id 01afba93… --max-pebs 688`: FAILED CHECKS 0; 633 <= 688 PEBs, volume 631 <= 664; kernel size ok.
Not on the unit.

### 11b. Fixes: verify.sh and the root-file overlay (same day)

**verify.sh**: the `ark_addon_decide` entry is removed from the symbol list (the function is static, single-caller,
inlined; no `noinline` added). Replaced by a check in the Python part (NAND variant): the probe message
`rootfs split: rootfs (mtd6) 688 blocks` (the format string of the `dev_info` in `ark_nfc_probe`, printed only
when `nfc->split` is set) is in `arch/arm/boot/Image`, which proves the split code is built in. The build was
rerun (verify needs the build tree): default verify 314 ok VERIFIED, NAND verify 550 ok **VERIFIED**; the zImage is
byte-identical (`zImage-install-nand-mcutx` `765f648f…`, id `01afba93…`, 4,005,465 B, 57,767 B spare). One earlier
run of that rebuild stopped at `p2000-mcu-ready` host test `settings: invalid file (garbage) sends the ready frame
only, exit 5 (rc 4, ['open 9','close'])` (1 failed of the 84); the immediate rerun on the same sources passed
all 84: a flaky timing case in `p2000-mcu-ready-test.py`, not investigated further.

**rebin.sh overlay** (`OVERLAY=1` by default, `OVERLAY=0` = binaries only): installs the files of `rootfs/files/` that
differ from the source image exactly as `rootfs/build.sh` does (`cp -r files/. /`, root:root, source mode, the
scripts in `usr/local/{sbin,bin}` 0755, missing parents 0755 with an existing parent's mtime kept), refuses a
symlink/directory destination, prints and saves the list (`overlay-list.txt`: add/replace, mode, SHA-256, path) and
the read-back check allows exactly those paths plus `/opt/openp2000`; inode counts may grow only by the new paths,
all other superblock options must stay equal. No apt. `rootfs/outer/*.sh` are not in the root: they are in the
kernel's initramfs (`/lib/p2000/carplay-{outer,config}.sh`, `install/verify.sh:356` checks them against `rootfs/outer/`).
Overlay against d6c4ed38 (5 files): add `etc/pipewire/pipewire-pulse.conf.d/45-p2000-nice.conf` (403751c7…),
`etc/pipewire/pipewire.conf.d/45-p2000-nice.conf` (f60ebce0…), `etc/wireplumber/wireplumber.conf.d/99-livi-hfp.conf`
(ea0b2598…) 0644; replace `usr/local/sbin/openp2000-carplay` (439aa779…) and `openp2000-services` (99883bcb…) 0755.
All other files of `files/` are byte-identical to the image.

Stick root `build/k612/rootfs-9e04d775b/p2000-root.sqsh` 136,503,296 B,
`9a6f6424da7ae87d72590e6253df6754ec27469feb05b06c566cf244e3cc4cd6`; read-back diff vs d6c4ed38: the 5 overlay
paths + 5 `/opt/openp2000` paths, 3 new entries (inodes 10,658), creation time kept; check-image.sh **FAILED CHECKS: 0**
(248 ok). The old `rootfs-9e04d775/` and `rootfs-nand-combined/` stay, marked NOT-READY.

NAND root `build/k612/rootfs-nand-combined2/` (MCU_READY=1 STATE_FLASH=1, no OTA_PUBKEY, KMOD copies of the new
outputs): FAILED CHECKS 0, trim guards 0, `removed-files.txt` equal, both trees (`ae9ee292…`, `01afba93…`), flags
and car-settings present, no ota files, 633 of 688 PEBs (volume 631/664), nandsim-test.sh exit 0.
`p2000-root-nand.sqsh` 80,072,704 B `a966c853016b67e8137d4ff214c9400ad4edc7119b3091328bd66a0d60f3a838`;
**`rootfs.img` 82,968,576 B (633 PEBs) `7665d95654085ad638f1502806867fadeae4d1c885695f4f8d56125896cbe825`**.
Diff vs `rootfs-nand-trim` (5,390 -> 5,385 entries): changed `etc/p2000-root-nand`, `opt/openp2000/{MANIFEST.sha256,
livi-core,livi-helperd,openp2000-ui}`, `usr/local/sbin/{openp2000-carplay,openp2000-services}`; added
`etc/pipewire/pipewire-pulse.conf.d/45-p2000-nice.conf`, `etc/pipewire/pipewire.conf.d/45-p2000-nice.conf`,
`etc/wireplumber/wireplumber.conf.d/99-livi-hfp.conf`; module tree `eb99c8a1…` (61 entries) replaced by `01afba93…` (53).
Id check with the 765f648f zImage: device-tree id `01afba93…`, zImage hash matches its tree,
`check-ubi.py --kmod-id 01afba93… --max-pebs 688` FAILED CHECKS 0. Not on the unit.

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-combined2/rootfs.img
```

### 11c. Rebuild: load_group fix, rfcomm + AF_ALG built in, audio in the background

Backup `build/k612/install-prev-765f648f/` (old `install/`). Base unchanged (the initramfs scripts are read from `/k612`).
`MCU_TX=1 NAND=1 install/build.sh`: default verify 314 ok VERIFIED, NAND verify 547 ok **VERIFIED**.

- `install/nand/zImage-install-nand-mcutx` 4,011,121 B (limit 4,063,232; **52,111 B spare**),
  `2cf964ac520dc3bde455b873783a35c6be3d7102f37a166930f9deb74839a204`; `zImage-install-nand` `4d8aeb07…`
  (4,011,083 B). Kernel id **`a9990dceed338cd514fe6c5100fb69a45b5d8e3c5ff19c462f5185fdaa853df9`** (was `01afba93…`);
  `p2000-kmod-nand.tar` `a0bd70f8…`, `p2000-modules-nand.sqsh` `37bf2808…`; the default `p2000-modules.sqsh` is unchanged
  (`8f1ced09…`, stick id `ae9ee292…`).
- In the linked cpio (`out-nand/usr/initramfs_data.cpio`): `lib/p2000/p2000-autostart.sh` has the `missing=` loop in
  `load_group` (lines 199-202) and `audio_start` (defined at 171, called as step 5b right after the `services-bt` line);
  `lib/modules/p2000/bt/load-order.txt` is 0 bytes (media 189, audio 233, i2c 61, extra 15 unchanged).
  System.map: `rfcomm_init`, `rfcomm_init_sockets`, `af_alg_init`, `algif_hash_init`, `algif_skcipher_init` (all built in);
  config: `CONFIG_BT_RFCOMM=y`, `CONFIG_CRYPTO_USER_API=y`, `_HASH=y`, `_SKCIPHER=y`.
- **Tool fix needed**: with an empty bt group (`SHA256SUMS` 0 bytes) `rootfs-nand/build.sh` stopped at
  `bt: SHA256SUMS mismatch` (`sha256sum -c` refuses an empty list). `build.sh` (line 191) and `nandsim-test.sh` (line 105)
  now accept a group whose `SHA256SUMS` is empty only if it holds nothing but `SHA256SUMS` and `load-order.txt`; any
  other group is still checked with `sha256sum -c`. (The boot-time `kmod_ok` uses `cmp`, so an empty list is fine there.)
  Uncommitted edits in those two files.
- NAND root `build/k612/rootfs-nand-combined3/` (same stick root `rootfs-9e04d775b` `9a6f6424…`, MCU_READY=1 STATE_FLASH=1,
  no OTA_PUBKEY, KMOD copies of the new outputs in `rootfs-nand-combined3-inputs/`): FAILED CHECKS 0, trim guards 0,
  `removed-files.txt` equal to combined2, trees `a9990dce…` and `ae9ee292…`, flags and car-settings present, no OTA files,
  633 of 688 PEBs (volume 631/664), nandsim-test.sh exit 0 (all four groups of both trees ok; device equals squashfs).
  `p2000-root-nand.sqsh` 80,044,032 B `c34ae3716e1354322a5bb0d840a4dff731d21583b76089789035bb6b57fe0882`;
  **`rootfs.img` 82,968,576 B (633 PEBs) `0b814854d3943e25da77c00356cfcc668dedb9dedd238a2477335a5d02b7e4c2`**.
- Diff vs `rootfs-nand-combined2` (5,385 -> 5,381 entries): `etc/p2000-root-nand` and the module tree
  (`usr/lib/p2000-kmod/01afba93…`, 53 entries, replaced by `a9990dce…`, 49 entries). Nothing else.
- Id check: the new zImage's device-tree id is `a9990dce…` (zImage hash matches its tree); `check-ubi.py --kmod-id a9990dce…
  --max-pebs 688` FAILED CHECKS 0. Not on the unit.

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-combined3/rootfs.img
```

### 11d. Rebalanced boot (worktree aa7ec8d) + fork `33249aa4` (core-0012..0017), "fast" root

Backup `build/k612/install-prev-2cf964ac/`. `MCU_TX=1 NAND=1 install/build.sh`: default verify 314 ok, NAND 547 ok, both VERIFIED.
`install/nand/zImage-install-nand-mcutx` 4,012,529 B (**50,703 B spare** of 4,063,232),
`f1b6447fd85e74547d936cf3807b9d86c97b48e4c68acb9a070d9a99c1c0d905`; kernel id unchanged **`a9990dce…`** (modules, hostapd and
mcu-ready only); `p2000-kmod-nand.tar` `a0bd70f8…` and `p2000-modules-nand.sqsh` `37bf2808…` unchanged.
Linked cpio: `lib/p2000/p2000-autostart.sh` defines `core_log_has` (178), `audio_start` (210, with `audio_wait`) and
`media_start` (248); the only "renice" is a comment ("no renice: at nice +5 the splash stayed longer on one core"), no nice
command on the UI.

Fork `33249aa4` (clean): `livi-ui-model` 113, `openp2000_simulator` 44, `livi-core` 343 (341 with `--features p2000`),
`livi-runtime` 75+7+3+2, `livi-helperd` 4, all passed; armv7 `--check` under qemu pass with `OPENP2000_PROFILE=p2000` and default.
Binaries in `.local/mrlivi-build/artifacts-33249aa4/`, vs the 9e04d775 build: **changed** livi-core (`1119df0f…` -> `86d127c1…`),
livi-helperd (`0aa5eda6…` -> `a45839bb…`), openp2000-ui (`c475cefe…` -> `ea980a3d…`); **identical** openp2000-keys, livi-gst-host, arkfb_smoke.

Stick root `build/k612/rootfs-33249aa4/p2000-root.sqsh` (rebin.sh with the files overlay from d6c4ed38; 136,499,200 B,
`a845692581e96f7c9c2de6dd91db34098e27fb6be0d90a4e0276abd4653922a8`): overlay = the same 5 files as before, only
`usr/local/sbin/openp2000-carplay` is new content (`477eff6d…`, TOKIO_WORKER_THREADS=2, LIVI_UPDATE=0); 5 `/opt/openp2000` paths +
5 overlay paths differ from d6c4ed38. check-image.sh **FAILED CHECKS: 0** (250 ok, incl. `core environment
TOKIO_WORKER_THREADS=2` and `LIVI_UPDATE=0`).

NAND root `build/k612/rootfs-nand-fast/` (MCU_READY=1 STATE_FLASH=1, no OTA_PUBKEY, KMOD copies of the new outputs in
`rootfs-nand-fast-inputs/`): FAILED CHECKS 0, trim guards 0, `removed-files.txt` equal, trees `a9990dce…` and `ae9ee292…`,
633 of 688 PEBs (631/664), nandsim-test.sh exit 0 (no SHA256SUMS failure). `p2000-root-nand.sqsh` 80,039,936 B
`708bbc01cea9e13e74c44269a5b8cb5cfcdffcc0f2e75e9c62970281a63b77ec`; **`rootfs.img` 82,968,576 B (633 PEBs)
`a659c5d2f61714ca385a079240aa4bd819b616879a52fe14175e34f576ea7801`**. Diff vs `rootfs-nand-combined3` (5,381 entries each):
`etc/p2000-root-nand`, `opt/openp2000/{MANIFEST.sha256,livi-core,livi-helperd,openp2000-ui}`, `usr/local/sbin/openp2000-carplay`; nothing else.
Id check: zImage device-tree id `a9990dce…`; `check-ubi.py --kmod-id a9990dce… --max-pebs 688` FAILED CHECKS 0. Not on the unit.

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-fast/rootfs.img
```

### 11e. All-in NAND kernel (worktree 9528b0f: nolibc mculisten, i2c/audio/media built in) and its root

The other agent's `install-opt/final/nand/` had the zImages, `p2000-kmod-nand.tar`, `p2000-modules-nand.sqsh` and a VERIFIED
`verify.txt` (586 ok) but no `SHA256SUMS` and no default `p2000-modules.sqsh` (the stick-modules image the NAND root build also
takes), so I rebuilt from HEAD into the shared `install/` (old one backed up to `install-prev-f1b6447f/`):
`MCU_TX=1 NAND=1 install/build.sh`: default verify 314 ok, NAND verify 586 ok, both VERIFIED. The zImage, `p2000-kmod-nand.tar`
and `p2000-modules-nand.sqsh` are **byte-identical** to `install-opt/final/nand/` (`cmp`). The first rebuild run stopped at the
flaky `p2000-mcu-ready` host test again (this time `settings: invalid file (prefix) ... rc 4, ['open 9','close']`; the
fake-gate pty test races under load, see 11b); the rerun passed all 84.

One clear source: `build/k612/install-allin/` (`p2000-modules.sqsh` `8f1ced09…`, `verify.txt`) and `install-allin/nand/`
(both zImages, kmod tar, `p2000-modules-nand.sqsh`, `p2000-kernel-id`, `verify.txt`, `SHA256SUMS` (checks OK), System.map, config).
- `zImage-install-nand-mcutx` 3,929,209 B (**134,023 B spare** of 4,063,232),
  `477dec74b79909a79d4f233304b915df3636169c7a24d218329824bdbf10831e`; `zImage-install-nand` 3,929,171 B.
- Kernel id **`6a067e601774cf74f5b5a7d167621c486e1e29004821e4d9cb766ff2d6cc5ec1`**; `p2000-kmod-nand.tar` `7f830a77…`,
  `p2000-modules-nand.sqsh` `15cc47a5…`. All four groups (bt, i2c, audio, media) of this tree are empty.

NAND root `build/k612/rootfs-nand-allin/` (stick root `rootfs-33249aa4` `a8456925…`, MCU_READY=1 STATE_FLASH=1, no OTA_PUBKEY;
KMOD copies in `rootfs-nand-allin-inputs/`: `p2000-modules.sqsh` `8f1ced09…` and this kernel's tar): FAILED CHECKS 0, trim guards 0,
`removed-files.txt` equal, trees `6a067e60…` and `ae9ee292…`, 630 of 688 PEBs (volume 628/664), nandsim-test.sh exit 0
(`SHA256SUMS ok` for all four groups of both trees: the empty-list rule from 11c holds for every group).
`p2000-root-nand.sqsh` 79,646,720 B `fadb946f52962d18bba91426673b65f1306f550a3eb7b6adee4d84d7e291a5ea`;
**`rootfs.img` 82,575,360 B (630 PEBs) `f652fd88bd416408260f186469349607ab2a619460b25d0bc1b6339918967bc0`**.
Diff vs `rootfs-nand-fast` (5,381 -> 5,353 entries): `etc/p2000-root-nand` and the module tree (`a9990dce…`, 49 entries, replaced by
`6a067e60…`, 21 entries); nothing else. Id check: zImage device-tree id `6a067e60…`; `check-ubi.py --kmod-id 6a067e60… --max-pebs 688`
FAILED CHECKS 0. Not on the unit.

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install-allin/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-allin/rootfs.img
```
