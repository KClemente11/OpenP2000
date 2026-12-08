# Knob wheel fix: rebuilt OpenP2000 binaries in the stick and NAND roots

Date 2026-12-06. Offline build only: nothing here touched the unit or a removable disk.

Fork `.local/mrlivi`, branch `codex/mrlivi-p2000`, commit `47544671` ("core: knob input puts
the controller's rotation on the CarPlay wheel", parent `2d464d73`; working tree clean, nothing
edited, committed or switched there). Goal: that commit in the unit's root, nothing else changed.

## 1. Binaries

Built the usual way: `OPENP2000_STICK_ROOT=<d6c4ed38 stick root> sh platform/p2000/build.sh app`
and `... build.sh ui` (same cache `.local/mrlivi-build`, same toolchain `beta-2026-10-18`,
`--offline`). The previous artifacts are kept in `.local/mrlivi-build/artifacts-pre-knob/`, the new
ones also in `.local/mrlivi-build/artifacts-knob-47544671/` (the shared `artifacts/` now holds the
47544671 build, so `find-bins.sh` finds it).

| /opt/openp2000/ | in d6c4ed38 (old) | 47544671 (new) | |
| --- | --- | --- | --- |
| livi-core | `f7ffc125…` | `d209370a…` (9,335,284 B) | changed: the commit's code (`config_file.rs`, new log line present) |
| openp2000-keys | `cc8fb0b5…` | `2c664530…` (593,136 B) | changed: links `livi-core-proto`, whose `config.rs` changed |
| openp2000-ui (`openp2000-ui-armv7`) | `c4cabb07…` | `5804143f…` (19,599,036 B) | changed: links `livi-core-proto` |
| livi-helperd | `3b4acb1c…` | `3b4acb1c…` | identical |
| livi-gst-host | `359a6a4e…` | `359a6a4e…` | identical |

Full new hashes: `kernel-boot/build/k612/rootfs-knob/openp2000-binaries.sha256`.

Why keys and the UI changed although their own code did not: they link `livi-core-proto`, and
the commit adds `Config::bind_knob_wheel()` and a call in `p2000_defaults()` to that crate. A
changed dependency changes code layout and symbol hashes (keys' `.text` is 224 bytes shorter;
sizes are equal by section alignment). It is not build noise: a control build of the parent
`2d464d73` (`git archive` into a scratch directory, APFS clone of the cache, same commands)
reproduced all five old hashes exactly (`f7ffc125`, `3b4acb1c`, `359a6a4e`, `cc8fb0b5`,
`c4cabb07`). The build is deterministic; the three changes are the commit's. Acceptable: the UI
and keys gain no behaviour change of their own (they do not call the new function).

The image's binaries were built against a sysroot from an earlier stick root (`1ce32b8a…`, no
longer on disk); these against `d6c4ed38`. helperd and gst-host coming out bit-identical shows
the sysroot change made no difference.

## 2. Stick root (`rootfs/rebin.sh`, new)

`rebin.sh` unpacks the pinned stick root in a docker volume, replaces only the
`/opt/openp2000` binaries whose bytes differ (as `install-bins.sh` installs them: root:root 0755),
rewrites `MANIFEST.sha256`, keeps the directory's mtime and the source's creation time, and packs
with build.sh's options (`-comp lz4 -Xhc -b 65536 -noappend -no-progress -all-root`). No package
install. It then reads the new image back and fails if any path outside those files differs
(type, mode, owner, size, mtime, SHA-256/link target, xattrs, link count).

```
OUT=kernel-boot/build/k612/rootfs-knob \
OPENP2000_BINS=.local/mrlivi-build/artifacts-knob-47544671/openp2000-app \
OPENP2000_UI_BIN=.local/mrlivi-build/artifacts-knob-47544671/openp2000-ui-armv7 \
  sh kernel-boot/k612/rootfs/rebin.sh
```

Result: 10,655 inodes as before, superblock options equal, creation time kept (1795557609).
File-level diff (`rootfs-knob/manifest-diff.txt`): exactly 4 paths,
`opt/openp2000/{MANIFEST.sha256, livi-core, openp2000-ui, openp2000-keys}`. A control run with the old
binaries gave only the binaries' mtimes as differences.

The file is 1,241,088 bytes larger than d6c4ed38 although the tree is the same: build.sh packs a
`docker export` tar (`-tar`), rebin.sh a directory, so the data layout differs (the control run
with unchanged binaries has the same size). It does not reach the NAND root, which is repacked.

`check-image.sh` (check-inside.sh under qemu, `OPENP2000_BINS` = the new binaries):
**FAILED CHECKS: 0**, 221 ok, including "MANIFEST.sha256 matches the installed binaries (5 files)"
(`rootfs-knob/check-inside.txt`).

## 3. NAND root

`rootfs-nand/build.sh` already takes overrides; no script change was needed:

```
SRC_SQSH=$PWD/kernel-boot/build/k612/rootfs-knob/p2000-root.sqsh \
SRC_SHA256=d7630536439c406ebaffef6c2685dd6663bc8ac4c5a52e378badaceeb54980c8 \
KMOD_SQSH=<copy of install/p2000-modules.sqsh 094d546d…> KMOD_TAR=<copy of install/nand/p2000-kmod-nand.tar 5250f917…> \
MCU_READY=1 OUT=$PWD/kernel-boot/build/k612/rootfs-nand-knob sh kernel-boot/k612/rootfs-nand/build.sh
```

(Paths must be absolute: docker reads a relative one as a volume name.) The module inputs were
copies taken before the build, the same files the current `rootfs-nand/` used. Module trees in
the image: `0e61b9b2…` (stick modules) and **`f5577820…`** (the NAND install kernel).

Checks: trim guards 0 failures, `removed-files.txt` equal to the committed list, `check-ubi.py`
FAILED CHECKS 0 (52 ok), ubireader extraction equals the squashfs, both module trees found in
`rootfs.img`, MCU flag present (root:root 0644, empty), stock files root-only.
`nandsim-test.sh` on the new `rootfs.img`: mounted from `/dev/ubiblock0_0`, both module trees'
SHA256SUMS ok, openp2000 MANIFEST ok, stock copy ok, device equals the squashfs, done.

File-level diff against the current NAND root (`rootfs-nand/p2000-root-nand.sqsh` `91adc607…`),
5,389 entries each: `opt/openp2000/{MANIFEST.sha256, livi-core, openp2000-ui, openp2000-keys}` and
`etc/p2000-root-nand` (its `source_sha256` line names the new stick root). Nothing else, times
included.

## 4. Artifacts

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `build/k612/rootfs-knob/p2000-root.sqsh` | 136,306,688 | `d7630536439c406ebaffef6c2685dd6663bc8ac4c5a52e378badaceeb54980c8` |
| `build/k612/rootfs-nand-knob/p2000-root-nand.sqsh` | 80,171,008 | `a29d797096f37492f5dfab4db1a6ef55211374721490d67a070a25800c82f7bf` |
| `build/k612/rootfs-nand-knob/rootfs.img` | 83,099,648 (634 PEBs) | `d0145ef319a7014f164af1769565f1caf782f160cd44bfb911b2032c07f735eb` |

Replaces `rootfs-nand/rootfs.img` `a854ba16…` (installed on the unit). The old images are untouched.

## 5. Install command

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-knob/rootfs.img
```

The zImage must carry kernel id `f5577820…` (make-stick.sh refuses a root without its id).
The install kernels were rebuilt by another session during this work (21:32):
`zImage-install-nand-mcutx` is now `59d65691…` (was `f8b3611e…`), with the same id `f5577820…`
and the same `p2000-kmod-nand.tar` `5250f917…`, so this root matches it. Which zImage to put on
the stick is that session's call (`install/ARTIFACTS.md`). Only the root changes for this fix; an
`install-root` stick rewrites both partitions anyway.

Not verified: behaviour on the unit (the wheel binding on a real controller and phone).

## 6. 2026-12-06 (later): knob fix + UI checkbox toggle (fork `f6016df8`)

The fork now has `f6016df8` on top of 47544671 ("openmmi-ui: checkbox rows can be toggled with
the controller and by touch"; it changes only the UI's Slint and simulator Rust). The binaries were
built the same way (`build.sh app` and `ui`, fork clean at f6016df8) and copied to
`.local/mrlivi-build/artifacts-knob-ui-f6016df8/`.

Compared with the 47544671 build, only **openp2000-ui** changed: `5804143f…` became
`d6110627665467bf776f58ca15dd4ac1533ab870df4a6c55de218d16b8a64d4a` (19,599,036 B). livi-core
`d209370a…`, openp2000-keys `2c664530…`, livi-helperd `3b4acb1c…` and livi-gst-host `359a6a4e…`
came out identical.

The new roots were built from the ORIGINAL stick root d6c4ed38, not from rootfs-knob:

- `rebin.sh` → `build/k612/rootfs-knob-ui/`. Compared with d6c4ed38, the files that differ are
  `opt/openp2000/{MANIFEST.sha256, livi-core, openp2000-ui, openp2000-keys}`. The superblock counts and
  the creation time are unchanged. check-image.sh / check-inside.sh: **FAILED CHECKS: 0** (221 ok).
- `rootfs-nand/build.sh` was run with `MCU_READY=1 STATE_FLASH=0`. The module inputs were copies of
  `p2000-modules.sqsh` `094d546d…` and `p2000-kmod-nand.tar` `5250f917…`, unchanged at the end. It
  wrote `build/k612/rootfs-nand-knob-ui/`. Results:
  - trim guards: 0 failures
  - `removed-files.txt`: equal to the committed list
  - `check-ubi.py`: FAILED CHECKS 0 (52 ok); the ubireader extraction equals the squashfs
  - module trees `0e61b9b2…` and `f5577820…`: both present
  - `mcu-ready.enable`: present; `state-flash.enable`: absent
  - `nandsim-test.sh`: passed (both trees' SHA256SUMS, the openp2000 MANIFEST, the stock copy, and
    the device equal to the squashfs)
- Compared with the current NAND root (`rootfs-nand/`, `91adc607…`, 5,389 entries each), the files
  that differ are the same four `/opt/openp2000` files and `etc/p2000-root-nand`.

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `build/k612/rootfs-knob-ui/p2000-root.sqsh` | 136,310,784 | `6d08b90f90fa5a396f5c25f5f90cda7543cc05d1e46c7cdbd00e37605d81b69d` |
| `build/k612/rootfs-nand-knob-ui/p2000-root-nand.sqsh` | 80,175,104 | `5aabc02e93b873cb7154e4327bec9eff206115c7bfa3156e717f541439787e27` |
| `build/k612/rootfs-nand-knob-ui/rootfs.img` | 83,099,648 (634 PEBs) | `78ff8b32fe7919707d1eab4d8e9a0b5e93bb75b2b125048c943455fe0e8233e1` |

Stick, with the kernel `zImage-install-nand-mcutx`
`7700620324448653751cc8ace53f7f762fb1804d12a8deedc451a91ead97ac85` (id `f5577820…`, checked):

```
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
     kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
     kernel-boot/build/k612/rootfs-nand-knob-ui/rootfs.img
```

This `rootfs.img` supersedes `rootfs-nand-knob/rootfs.img` (`d0145ef3…`). Behaviour on the unit has
not been tested.
