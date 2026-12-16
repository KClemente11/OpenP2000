# Install artifacts (current build, 2026-12-06, NAND state partition off by default; OpenP2000 boot splash; Wi-Fi recovery, RAM diagnostic record, stock L2 set-up)

> **Changed 2026-12-08.** The artifacts listed below are local build outputs made before two
> changes; nothing has been rebuilt yet, so the hashes are those of the earlier build.
> (1) The root image no longer carries any vendor file: `rootfs-nand/build.sh` needs no vendor
> archive, `/usr/share/p2000-stock/` (name kept for installed kernels) holds the project's own
> Dropbear (`ssh/owner/build`) and the access point files `rootfs-nand/ap/hostapd.conf` and
> `udhcpd.conf` without a passphrase, and the passphrase is per unit (`/r/state/wifi/passphrase`
> in the flash state, else 16 characters from the kernel RNG, never printed; optional private
> input `AP_PASSPHRASE_FILE`). The "Root image" item under "What changed in this build" below
> describes the retired design, in which those files were copied from the r10 package.
> (2) **Naming:** the artifacts were built before the rename OpenMMI -> OpenP2000
> and hold the old names (`/etc/openmmi`, `/opt/openmmi/mrlivi-ui`, `openmmi-*`, the "OpenMMI"
> splash); the text below already uses the new names. The sources now use the new names. The next install
> kernel build embeds the new `branding/splash.oms` (OpenP2000, 9,255 bytes, `1b753c97…`); the
> new `branding/bootlogo.jpg` is 10,611 bytes (`3b721bee…`); the next NAND root moves a flash
> state's `var/lib/openmmi/*.conf` to `var/lib/openp2000/` once (`install/nand-root.sh` state_migrate).

## OpenP2000 0.4.0-alpha third release candidate: baked Settings preview emblem (built 2026-12-16; flashed on the car 2026-12-17)

Flashed from a stick on the owner's car on 2026-12-17: it works well (owner's report). `release/build-release.sh` of commit `f9a57517` (branch
`claude/amber-ui-release-integration-039495`), Apple Silicon Mac, Docker Desktop arm64, 2,152 s,
exit 0, every gate passed.

- **LIVI fork.** `624492fe`, the `git am` of the 17 patches on `6f08c8c8`. The LIVI source archive
  has the same contents as fork `openp2000/amber-release` `cc09aa10` (tree `800ff164`).
- **What changed against the second candidate.** Only the UI: the Settings preview for General,
  Video and Appearance is a baked bitmap instead of an SVG rasterised on every frame
  ([the Amber note](../research/amber-ui-20261216.md)). The kernel and `update` are byte-identical.
  The NAND squashfs grows by 20,480 bytes, and the image stays at 629 PEBs.
- **Wired CarPlay.** BUILDINFO says it is on, checked by `release/check-wired.sh`.
- **The second candidate's files** are kept outside the repository in
  `.local/releases/0.4.0-alpha-rc2-3cb46fe3/`.

| File (`release/out/`) | Bytes | SHA-256 | Note |
| --- | ---: | --- | --- |
| `zImage` | 3,974,405 | `c98257d507ba64408d05f70a2a9eef03745dc66e371761f4465cfe12cf4ddf31` | identical to the second candidate's |
| `rootfs.img` | 82,444,288 (629 of 688 PEBs) | `1a5c764eb8516e19e9e7713ccc3579bc562fec0b445462e23488d78f61ae931c` | static volume `rootfs`, 627 PEBs reserved (limit 664); `check-ubi.py` 50 ok, 0 failed |
| `update` | 20 | `fd4c7328b55789ea720829f7983ba47ca6342096da4bf9ce2f06136ad667679e` | `kernel\r\nfilesystem\r\n` |
| `BUILDINFO` | 9,976 | `31f03ccb766eadb37c9f659a902088581f7d6396a651329d73ba95ce9546e6ae` | |
| `packages.txt`, `packages-source.txt` | 10,965 and 21,830 | `0c58c91a…`, `d2c5754d…` | unchanged |
| `openp2000-0.4.0-alpha-src.tar.gz` | 16,092,229 | `9dfe623852af2dd4de7bbe82ecd285bc2763de5b9dcd3782d2a96df4c3cc7b67` | |
| `openp2000-livi-0.4.0-alpha-src.tar.gz` | 31,520,621 | `c53952d175a60392cb094cb6d7c44b14c561485815095fd7dc999249c03599ca` | |

The NAND root's UI `/opt/openp2000/openp2000-ui` is `e7d12e1a…` (the second candidate's was
`9bb17642…`). The NAND squashfs is 79,572,992 bytes, `50b544e8…`. `/etc/p2000-root-nand` says
`version=0.4.0-alpha`, `build_sha=f9a57517…`. All `SHA256SUMS` lines verify.

## OpenP2000 0.4.0-alpha second release candidate: About rows, font weights, Roboto Medium (built 2026-12-16; offline only, NOT run on the unit)

Built, not confirmed on the car. `release/build-release.sh` of commit `3cb46fe3` (branch
`claude/amber-ui-release-integration-039495`), Apple Silicon Mac, Docker Desktop arm64, 1,583 s,
exit 0. LIVI fork `ba699a18` (`git am` of the 17 patches on `6f08c8c8`); the LIVI source archive is
identical to fork `openp2000/amber-release` `9dd7519a` (tree `8a3d8a4f`). Against the first
candidate only the UI changed: About rows in full, the Roboto Light and Medium weights, body text in
Roboto Medium ([the Amber note](../research/amber-ui-20261216.md)). BUILDINFO says wired CarPlay on,
checked by `release/check-wired.sh`. Commits after `3cb46fe3` on the branch change only docs and
screenshots, not the image.

| File (`release/out/`) | Bytes | SHA-256 | Note |
| --- | ---: | --- | --- |
| `zImage` | 3,974,405 | `c98257d507ba64408d05f70a2a9eef03745dc66e371761f4465cfe12cf4ddf31` | identical to the first candidate's; kernel id `4454ba67…`; 88,827 bytes to spare |
| `rootfs.img` | 82,444,288 (629 of 688 PEBs) | `a3c19dec34cf0f5052268e746f1d240a114a4914c2bac304a8d7676bb65b5138` | static volume `rootfs`, 627 PEBs reserved (limit 664); `check-ubi.py` 50 ok, 0 failed |
| `update` | 20 | `fd4c7328b55789ea720829f7983ba47ca6342096da4bf9ce2f06136ad667679e` | `kernel\r\nfilesystem\r\n` |
| `BUILDINFO` | 9,976 | `33a0b144defde5f8deb6d3d1c00b6c925a4116552c4f9b709ab94958794c7717` | |
| `packages.txt`, `packages-source.txt` | 10,965 and 21,830 | `0c58c91a…`, `d2c5754d…` | unchanged |
| `openp2000-0.4.0-alpha-src.tar.gz` | 13,047,274 | `277080f66dbc8a15d30fae42a2beaa62c60e94aab7e0c0f9be73e59aa7642678` | |
| `openp2000-livi-0.4.0-alpha-src.tar.gz` | 31,507,807 | `792998e69614da2b273593d6ece5b520eaba24be5897b337920be486f1a9fcf2` | |

The NAND root's UI `/opt/openp2000/openp2000-ui` is 15,601,860 bytes, `9bb17642…` (the first
candidate's was `8154323b…`, the same size); it embeds the four corrected Roboto files and not the
old misnamed Medium. The NAND squashfs is 79,552,512 bytes; `/etc/p2000-root-nand` says
`version=0.4.0-alpha`, `build_sha=3cb46fe3…`. All `SHA256SUMS` lines verify.

## OpenP2000 0.4.0-alpha first release candidate with the Amber interface (built 2026-12-16; flashed on the car the same day)

Flashed from a stick on the owner's car on 2026-12-16: the upgrade ran and Amber came up and works well (owner's report); About cut text short there, fixed in the second candidate above. `release/build-release.sh` of commit `367d4785` (branch
`claude/amber-ui-release-integration-039495` on `main` `4c0e669`), Apple Silicon Mac, Docker Desktop
arm64, 1,527 s, exit 0. LIVI fork `6cf4d0ed` (`git am` of the 17 patches on `6f08c8c8`, tree
`ee132531`). Release settings as for 0.3.0-alpha; the shipped `openp2000-carplay` starts
`LIVI_CP_WIRED=1` as on `main`. This build's BUILDINFO still says "wired CarPlay off": that check
used `! grep` under `sh -e`, which does not fail. It is replaced after this build by
`release/check-wired.sh`, which asserts wired on (passes on this image; `release/check-wired-test.sh`).

| File (`release/out/`) | Bytes | SHA-256 | Note |
| --- | ---: | --- | --- |
| `zImage` | 3,974,405 | `c98257d507ba64408d05f70a2a9eef03745dc66e371761f4465cfe12cf4ddf31` | byte-identical to `main` `4c0e669`'s; kernel id `4454ba67…`; 88,827 bytes under 0x3E0000 |
| `rootfs.img` | 82,444,288 (629 of 688 PEBs) | `97a147a50e72755d16490d20e5259cd595101ea8c9e6fbf50d12fda2e9c1bb6a` | static volume `rootfs`, 627 PEBs reserved (limit 664, 37 to spare) |
| `update` | 20 | `fd4c7328b55789ea720829f7983ba47ca6342096da4bf9ce2f06136ad667679e` | `kernel\r\nfilesystem\r\n` |
| `BUILDINFO` | 9,953 | `5cb03720fcfa025800b2bd8a838a0af0480539800d4333ee4aee0116dc2bc8b2` | |
| `packages.txt`, `packages-source.txt` | 10,965 and 21,830 | `0c58c91a…`, `d2c5754d…` | unchanged from 0.3.0-alpha |
| `openp2000-0.4.0-alpha-src.tar.gz` | 13,039,486 | `bd339f7bf3341d1d655f6947ceeb37f3c541df50802a61f8d1a2bd5b5e695ebd` | holds the 17 patches |
| `openp2000-livi-0.4.0-alpha-src.tar.gz` | 31,507,596 | `f4d02e98ad7a2c9bf2c11c59e268e9ea626449ffc4408c3e1c628409ea4741a0` | the patched LIVI tree (identical to `ee132531`, with the 22 Amber PNGs and `ridge.png`) |

Against the same pipeline run on `main` `4c0e669` the same day:

| | `main` `4c0e669` | 0.4.0-alpha RC | Change |
| --- | ---: | ---: | ---: |
| `openp2000-ui` | 16,978,116 (`e8e898f8…`) | 15,601,860 (`8154323b…`) | −1,376,256 |
| `openp2000-ui`, gzip -9 | 8,584,577 | 9,005,616 | +421,039 (the PNG artwork does not compress) |
| other LIVI binaries | | | byte-identical |
| `zImage` | 3,974,405 | 3,974,405 | identical |
| NAND squashfs (zstd) | 79,073,280 | 79,556,608 | +483,328 |
| `rootfs.img` | 625 of 688 PEBs | 629 of 688 PEBs | +4 |
| volume `rootfs` reserved | 623 of 664 | 627 of 664 | +4 (37 left) |
| build time | 1,616 s | 1,527 s | (warm caches; not a performance measure) |

Checks, all passed: `release/check-payload.py` (kernel size, magic, id and zImage hash; `check-ubi.py
--max-pebs 688` 50 ok; static volume within 664; `update` bytes); `check-inside.sh` found this build's
four LIVI binaries in the image; `/etc/p2000-root-nand` records `version=0.4.0-alpha`; no access point
passphrase, key or password hash in the root. The UI in the root is the binary checked separately
(`../research/amber-ui-20261216.md`, "Release integration").

## OpenP2000 0.3.0-alpha, first release build from a clean clone (built 2026-12-12; offline only, NOT run on the unit)

Built, not confirmed on the car. The first build made by `release/build-release.sh` from a clean clone
of the commit and the public internet only: every build image from a committed Dockerfile (bases pinned
by digest, Debian packages by snapshot.debian.org time), the LIVI fork from upstream `f-io/LIVI`
`6f08c8c8` plus the nine `openp2000-000*.patch` (`git am`, fork commit `3c4deb7a`), no local image,
cache or private file. Release settings: `MCU_READY=1 STATE_FLASH=1 DSP_EQ=1`, no access point
passphrase (each unit makes its own at first start), no GStreamer registry, wired CarPlay off. No
owner-specific input went in.

Record build: run C (D, a second run, below) of commit `42641a1f` (worktree branch, not on `main`), Apple Silicon Mac, Docker
Desktop arm64, 25 minutes with the download cache and the Docker layer cache warm (the build images
themselves had been built from their Dockerfiles from scratch earlier the same day). Step times: kernel
322 s, Dropbear 11 s, web interface 1 s, echo canceller 16 s, ffmpeg-slim 278 s (armhf under
emulation), root pass 1 235 s, LIVI 223 s, root pass 2 215 s, NAND root 186 s.

| File (`release/out/`) | Bytes | SHA-256 | Note |
| --- | ---: | --- | --- |
| `zImage` | 3,960,397 | `19ad4748e756986b9e2aab59d523b1edc18dd33b702512ab98e1260782f51f64` | `zImage-install-nand-mcutx`; kernel id `a663880a5004efc783f72f2d833ca6367b8a606f94454eac4246d897732ca8d4`; 102,835 bytes under 0x3E0000; no `CONFIG_TUN` |
| `rootfs.img` | 81,920,000 (625 of 688 PEBs) | `a7b802c8a0198af4c9dfff95efebe3de9b6b5409e381cfa333d229949748bb57` | static volume `rootfs`, 623 LEBs (limit 664) |
| `update` | 20 | `fd4c7328b55789ea720829f7983ba47ca6342096da4bf9ce2f06136ad667679e` | `kernel\r\nfilesystem\r\n` |
| `packages.txt`, `packages-source.txt` | 10,965 and 21,830 | `0c58c91a…`, `d2c5754d…` | 434 packages, the same list as the pinned r6 stick root `d6c4ed38…`; snapshot `20261124T220000Z` |
| `openp2000-livi-0.3.0-alpha-src.tar.gz` | 27,459,140 | `6f365e2e4f501266df2300004f55b6fb55a4885589de5542ec662d257371f72d` | the patched LIVI tree |

Inside: `zImage-spike` `e0a195b9…` equals the `BASE` pinned in `install/build.sh` (the kernel built
bit for bit from a fresh source volume, in every run); install and NAND install kernels VERIFIED;
stick root 134,623,232 bytes (`d50dabd5…`); NAND squashfs 78,999,552 bytes (`137cd4e9…`). LIVI
binaries: `livi-core` `641efd37…`, `livi-helperd` `ee3c902e…`, `livi-gst-host` `b73f3689…`,
`openp2000-keys` `a7b07b7f…`, byte-identical to r6's; `openp2000-ui` `3dd2a55a…` (new: it shows
0.3.0-alpha and the build commit). Dropbear (owner) `e09fa9fb…` (new toolchain, `ssh/README.md`); echo
canceller `29c550c2…` (`audio/aec3-spa/README.md`); web interface `b6c82ca6…`, test signal `3a58a145…`.

Checks, all passed: `release/check-payload.py` (the `make-stick.sh` install-root gates: kernel size and
magic, kernel id and zImage hash from the device tree, `check-ubi.py --kmod-id a663880a… --max-pebs 688`
50 ok, whole PEBs, static volume within 664, the `update` bytes); the NAND root build's trim guards,
`removed-files.txt` equal to the committed list (no change needed), `check-ubi.py` 51 ok,
`check-inside.sh` 0 failed and no warning (it found this build's four LIVI binaries in the image);
`/etc/p2000-root-nand` records `version=0.3.0-alpha`; `openp2000-carplay` keeps `LIVI_CP_WIRED=0`.

Reproducibility, partly checked:

- Runs A and B of commit `ede2c8a1` (the same commit twice): identical `zImage`, `update`, both package
  lists, both source archives, all LIVI binaries including the UI, Dropbear, web interface and echo
  canceller. They differed in `rootfs.img`. A rebuild of the root and of ffmpeg-slim in the same clone
  found the only differences: the root's `/etc/machine-id` and `/var/lib/dbus/machine-id` (random,
  written by the dbus package at install time), ldconfig's `aux-cache`, and the file times inside
  `ffmpeg-slim.tar` (contents identical).
- Commit `42641a1f` fixed those: the root ships an empty `/etc/machine-id` (`openp2000-services`
  already creates one at boot with `dbus-uuidgen --ensure`; built, not confirmed on the car), no
  `aux-cache`, and `ffmpeg-slim.tar` has fixed times.
- Runs C and D of commit `42641a1f`: identical everything except the stick root, and so the NAND
  squashfs and `rootfs.img` (run D: stick root `fdc10c22…`, NAND squashfs `296d36af…`, `rootfs.img`
  `8710a8698fdfb117ab409ec5f0099ed229d6f861944e9e8f478039d36f7aed55`; same sizes, same PEB count,
  all gates passed). `ffmpeg-slim.tar` now matches. The remaining difference inside the root was not
  looked for: the owner stopped the byte-for-byte work here. **So the kernel, the package set, the
  sources and every built program reproduce; `rootfs.img` does not yet.** `release/out/` on the build
  machine holds run D.

Compared with r6: no `CONFIG_TUN` (kernel 10,288 bytes smaller, new kernel ids); the root is built from
scratch by `rootfs/build.sh` (r6 rebinned the pinned root `d6c4ed38…`), with the same Debian packages;
6 PEBs more than r6's 619 (NAND squashfs 78,999,552 bytes against 78,311,424; r6 also carried a
unit-made GStreamer registry and a private access point passphrase, this image neither); new Dropbear
and echo canceller hashes (same sources; other toolchain, or a reproducible rebuild of the plugin); the
machine id made at boot; the UI's version string.

Not done: nothing was sent to the unit and no stick was written; `make-stick.sh` itself was not run
(its gates were, as above). The QEMU NAND simulator tests, the Rust cargo tests and the simulator were
not run on this build. CI (`.github/workflows/release.yml`) has not run yet.

## OpenP2000 r6 (built 2026-12-10; offline only, NOT run on the unit)

> After r6, main switched wired CarPlay off again (`LIVI_CP_WIRED=0`, no `CONFIG_TUN`); the wired work
> is on the branch `feature/wired-carplay`. `k612/build.sh` on main (2026-12-12): VERIFIED, new
> `zImage-spike` `e0a195b9…` (r5's `38cf5bb0…` without TUN, plus the later `musb_ark` start-up string
> and comment changes); `install/build.sh` pins it. The next build from main is wireless only.

The UI fixes from the r5 car test (`c9b246e`: the AECM-only call echo canceller, knob media controls,
back chevrons, the "Show Wi-Fi password" row) and wired CarPlay (`LIVI_CP_WIRED=1`, `CONFIG_TUN=y` in the
kernel). Chain as r5 (worktree at `c9b246e`; the ignored `kernel-boot/build/` holds the pinned stick root,
the unit-made GStreamer registry and the earlier outputs):

1. Fork `57f4556b` (`.local/mrlivi-upstream`, clean; OpenP2000 0.2.0 on LIVI 10.7.0): `platform/p2000/build.sh ui`
   and `app` (`OPENP2000_BUILD=.local/mrlivi-build-upstream`, `OPENP2000_STICK_ROOT` = the pinned stick root
   `d6c4ed38…`, offline in `mrlivi-builder:0.1`). Both exit 0; binaries copied to
   `.local/mrlivi-build-upstream/artifacts-57f4556b`. The UI binary holds the strings `0.2.0`, `10.7.0` and
   `Show Wi-Fi password`. `livi-helperd`, `livi-gst-host` and `openp2000-keys` are byte-identical to r5's;
   `livi-core` and the UI are new.
2. `webui/build-armv7.sh`: the same web server and test signal as r5 (same hashes).
3. `k612/build.sh` rerun (`inner.sh` and `verify.sh` enable `CONFIG_TUN`, kernel source comments and the
   `musb_ark` start-up string changed): 340 ok, VERIFIED, `CONFIG_TUN=y`; **new `zImage-spike`
   `0f8a9747…`** (was `38cf5bb0…`). `install/build.sh` pins that base: its `BASE` was updated to
   `0f8a9747…` deliberately (one line; **uncommitted**, it is not part of this record's commit).
4. `MCU_TX=1 NAND=1 install/build.sh`, twice, the two output directories identical (only the random
   temporary directory name inside `dsp-test.txt` differs): install 316 ok, NAND 692 ok, both VERIFIED,
   `CONFIG_TUN=y` in both kernel configs. **Both kernel ids are new.**
5. `rootfs/rebin.sh` on the pinned stick root `d6c4ed38…` (`OPENP2000_BINS` = `artifacts-57f4556b/openp2000-app`;
   7 renames, 5 binaries, 14 overlay files: the overlay installs the changed `openp2000-carplay`,
   `carplay.env.example`, `call-audio.conf` (new in the root), `call-aec.conf` and the AECM-only
   `openp2000-call-aec` of `audio/aec3-spa/call-aec/`); `rootfs/check-image.sh`: 276 ok, 0 failed, the same
   2 warnings as r3 to r5 (rebuild with `rootfs/build.sh` before giving an image to anyone).
6. `rootfs-nand/build.sh`, twice, the same `rootfs.img` hash both times, with r5's settings (`SRC_SQSH` and
   `SRC_SHA256` = the rebinned root, `KMOD_SQSH`/`KMOD_TAR` = the new install outputs,
   `MCU_READY=1 STATE_FLASH=1 DSP_EQ=1`, `GST_REGISTRY=…/gst-registry-unit/registry.armv8l.bin`,
   `AP_PASSPHRASE_FILE=<the same private file as r3 to r5>`, `CHECK_INSIDE=1`): trim guards 0 failures,
   `check-ubi.py` 51 ok, module trees 51 ok, `check-inside.sh` 275 ok, 0 failed, the same 2 warnings.
   **Built with `AP_PASSPHRASE_FILE`: this `rootfs.img` is for the owner's unit only and must not be shared.**

Read back from the built NAND root: `openp2000-carplay` sets `LIVI_CP_WIRED=1`; the installed
`openp2000-call-aec` is the AECM-only file of the tree (`efe86e46…`); the UI binary is the one above.

| File (`kernel-boot/build/k612/…`) | Bytes | SHA-256 | Note |
| --- | ---: | --- | --- |
| `install/nand/zImage-install-nand-mcutx` | 3,970,685 | `dc3a20c02eb54984f5e3a072df0a07e728eb5bb1e007759fef055571ba6fd5b3` | **the kernel for the unit**; kernel id `9a3f9c667b9e1e3e15e452ae8af07dce4e4f2f4fb43d761413df2fd3192ae147`; 92,547 bytes under 0x3E0000; MCU port gated; `CONFIG_TUN=y` |
| `install/nand/zImage-install-nand` | 3,970,647 | `4f7d89a02b77b7de209682dc916bf0000f66551ea5e480aa0d21cf57340b9acd` | same kernel and id; receive-only |
| `install/nand/p2000-modules-nand.sqsh` | 1,515,520 | `e23ce3c2c2dd9682542e8a1a35960efa2f18f572eb9099ba0cb2811ae627ba6d` | modules for id `9a3f9c66…`; stick fallback only |
| `install/nand/p2000-kmod-nand.tar` | 2,109,440 | `fc127c4da8a2de9100dfaa11b025d1680d7b1575fb99b335b56ceec5b41188b3` | the same tree for the root image |
| `install/zImage-install` | 3,621,715 | `010ab74ca8a634167e5236a9a12689b2309723b72b01107025967b65235df45f` | kernel id `5ce8382227936383be97d81ad1c0da2609eb1ec9b5e544788d8301f1ebeb1fa8`; root from the stick |
| `install/zImage-install-mcutx` | 3,621,753 | `68495719b39e96eeeed4dadebb0b0bfa829910bbd7eb6f4da499d4c36b7db0f8` | same kernel and id; MCU port gated |
| `install/p2000-modules.sqsh` | 2,449,408 | `7ad71deec425ca49068eabf77f64db69076aa242703db01185e29c49cc9fbae3` | modules for id `5ce83822…` |
| `rootfs-nand-openp2000-r6/rootfs.img` (**for the owner's unit only**) | 81,133,568 (619 PEBs of the 688 cap) | `90b1aa46ba4b849fb7989e9346e231d5073b5a29dfad3f068fe99d2f6f25dc41` | static volume `rootfs`, 617 LEBs (limit 664); module trees for both new ids; `mcu-ready.enable`, `state-flash.enable`, `dsp-eq.enable`; the same unit-made GStreamer registry `2e9879b5…` |
| `rootfs-nand-openp2000-r6/p2000-root-nand.sqsh` | 78,311,424 | `7692cb1c19f045cf329132035d780c32905ad342d16cdf12d98c141f903c66f8` | the squashfs inside that `rootfs.img`; 32,768 bytes of the 617th LEB are left |
| `rootfs-openp2000-r6/p2000-root.sqsh` (stick root) | 134,922,240 | `3a0aec97474a79c3f528807d168534fc13dae9ac2deab1d2a3806853d77fa4dd` | the source of the NAND root |
| `/opt/openp2000/openp2000-ui` | 16,781,492 | `194d8af7c991e6de86334e70e62193b05e734625cbcb52753563ffd5143632ee` | fork `57f4556b`, armv7 static musl |
| `/opt/openp2000/livi-core` | 11,104,812 | `641efd37868a7918fe9cccd395321e40b7590b77dd2dab7e061c6f143514d469` | fork `57f4556b`, armhf (same size as r5's, different hash) |
| `/opt/openp2000/livi-helperd` | 6,320,408 | `ee3c902e9dd59851a24b88943d8d95b77c1351a09c992f5860fcff485194f67c` | as r5 |
| `/opt/openp2000/livi-gst-host` | 1,117,556 | `b73f3689f5b4d5f95e7e3a48753049c40ac23e27c37a7d22e4b494e7a0dc5860` | as r5 |
| `/opt/openp2000/openp2000-keys` | 1,051,888 | `a7b07b7fa8261debb8429e62256bd96c3f3f9733a6bdfabaa92860a4e15760ad` | as r5 |
| `/usr/lib/openp2000/openp2000-webui`, `openp2000-testsignal` | 132,532 and 50,404 | `e4b7cf16…`, `30b0e1ea…` | as r5 |

Other offline checks, all with 0 failed: `bootlog-test.sh` 18 ok, `wifi-test.sh` 50 ok, `nand-test.sh`
131 ok, `init-test.sh` 22 ok, `autostart-test.sh` 48 ok, `ssh-access-test.sh` 40 ok (with the Dropbear
source; they ran in `p2000-k419:0.3`, because the checkout path holds a space, and again inside
`install/build.sh`'s `verify.sh`), `test-webui-outside.sh` 49 ok (real mode, `--cap-add SYS_NICE` as r4/r5),
`test-carplay-config.sh` 35 ok (real mode), `openp2000-dsp-test.py` 127 ok,
`audio/aec3-spa/call-aec/test-inside.sh` 40 ok, helper robustness 0 failed (PipeWire 1.4.2 armhf under
qemu-user, the plugin from the pinned stick root's build, `/b` outside the tree; `test-settings.sh` passes);
`install/nandsim-test.sh` 14 scenarios done; `rootfs-nand/nandsim-test.sh` on this `rootfs.img`: attached
read-only, mounted, both module trees, manifest and stock copy ok, the block device equals the squashfs;
`python3 -m unittest discover -s tests`: 50 tests, OK (1 skipped). `make-stick.sh` itself was not run; its
`install-root` payload gates were run with the script's own code: kernel size and magic, kernel id and zImage
hash from the device tree, all four kernels name their modules image's hash, `check-ubi.py --kmod-id 9a3f9c66…
--max-pebs 688` 50 ok, 619 of 688 PEBs, volume 617 of 664.

Not done: nothing was sent to the unit, and no stick was written. Wired CarPlay (`LIVI_CP_WIRED=1`, the
`tun` support), the AECM-only call path, the knob media controls and the Wi-Fi password row are untested on
the car. The Rust cargo tests, the simulator and the About page were not run. No OTA package was built
(`ota/make-package.py` needs the owner's private signing key and a root built with `OTA_PUBKEY`).

## OpenP2000 r5 (built 2026-12-10; offline only, NOT run on the unit)

The first build with the LIVI fork rebased onto upstream `6f08c8c8` (OpenP2000 0.2.0, LIVI 10.7.0;
`research/livi-upstream-rebase-20261210.md`) and the web equaliser of `ee93dff`. Chain as r4
(worktree at `abaea88`; the ignored `kernel-boot/build/` was cloned from r4's worktree, because it
holds the pinned stick root, the unit-made GStreamer registry and the earlier outputs):

1. Fork `ffb2794d` (`.local/mrlivi-upstream`, branch `openp2000/upstream-6f08c8c8`, clean):
   `platform/p2000/build.sh ui` and `app` (`OPENP2000_BUILD=.local/mrlivi-build-upstream`,
   `OPENP2000_STICK_ROOT` = the pinned stick root `d6c4ed38…` for `app`'s sysroot, offline in
   `mrlivi-builder:0.1`). Both exit 0. Binaries copied to `.local/mrlivi-build-upstream/artifacts-ffb2794d`.
   The UI binary holds the strings `10.7.0` (LIVI) and `0.2.0` (OpenP2000) and the fork commit date
   `2026-12-10`, which About shows; the About page itself was not looked at (no simulator run here).
2. `webui/build-armv7.sh` (web server and `openp2000-testsignal`, both changed by `ee93dff`).
3. `k612/build.sh` was rerun, because comments of six kernel sources and `inner.sh` changed since r4
   (licensing wording only): it gave the same `zImage-spike` `38cf5bb0…` (339 ok, VERIFIED).
4. `MCU_TX=1 NAND=1 install/build.sh`, twice, all seven files identical, and byte-identical to r4's
   (the kernel did not change at all): install 316 ok, NAND 692 ok, both VERIFIED; kernel ids as r4.
5. `rootfs/rebin.sh` on the pinned stick root `d6c4ed38…` (7 renames, 5 binaries, overlay files incl.
   the new `openp2000-carplay` with `LIVI_AUDIO_PROMOTE_THREADS=0`, web server and test signal),
   with `OPENP2000_BINS` and the UI binary from `artifacts-ffb2794d`; `rootfs/check-image.sh`: 276
   ok, 0 failed, the same 2 warnings as r3/r4 (rebuild with `rootfs/build.sh` before giving an image
   to anyone).
6. `rootfs-nand/build.sh`, twice with the same hashes, with r3's and r4's settings (`SRC_SQSH` and
   `SRC_SHA256` = the rebinned root, `MCU_READY=1 STATE_FLASH=1 DSP_EQ=1`,
   `GST_REGISTRY=…/gst-registry-unit/registry.armv8l.bin`, `AP_PASSPHRASE_FILE=<the same private
   file as r3/r4>`, `CHECK_INSIDE=1`): trim guards 0 failures, `check-ubi.py` 51 ok, module trees 51
   ok, `check-inside.sh` 275 ok, 0 failed, the same 2 warnings. (A first run without
   `OPENP2000_BINS` compared the image with r4's old binaries and warned four times; it built the
   same image.) **Built with `AP_PASSPHRASE_FILE`: this `rootfs.img` is for the owner's unit only and
   must not be shared.**

| File (`kernel-boot/build/k612/…`) | Bytes | SHA-256 | Note |
| --- | ---: | --- | --- |
| `install-openp2000-r5/nand/zImage-install-nand-mcutx` | 3,960,821 | `e7ccffd675ad90d7430f29517fd2c139b461506cd094bd2822c1ad9a01bb98c7` | **the kernel for the unit**; kernel id `a663880a5004efc783f72f2d833ca6367b8a606f94454eac4246d897732ca8d4`; 102,411 bytes under 0x3E0000; MCU port gated; byte-identical to r4's |
| `install-openp2000-r5/nand/zImage-install-nand` | 3,960,783 | `612effac1c9d15f83b1d3526d6fd033651ad3e3ec8f76b86f2cffb50bf19498a` | same kernel and id; receive-only |
| `install-openp2000-r5/nand/p2000-modules-nand.sqsh` | 1,515,520 | `be9eac9274ba4fd9373f85ce3ddf7ba9a961e6fcc06efd06ee1508655baf9eb5` | modules for id `a663880a…`; stick fallback only |
| `install-openp2000-r5/nand/p2000-kmod-nand.tar` | 2,109,440 | `3e4d1236f08603b78e5ad826e56df81e1ffa87f37603a74d32c658af742f9aed` | the same tree for the root image |
| `install-openp2000-r5/zImage-install` | 3,613,355 | `0f74b11c9666e967c232981ca3c635129447c1db163a40d47981953f31e51278` | kernel id `3bae974b0ae5089cce87745494d8d32495412344552ac55d0e0cc306ad1fc069`; root from the stick |
| `install-openp2000-r5/zImage-install-mcutx` | 3,613,393 | `7c91113b27fc8adfd43ba66cdb90c9c3be5ddfa6f051d996c5c983101871add9` | same kernel and id; MCU port gated |
| `install-openp2000-r5/p2000-modules.sqsh` | 2,449,408 | `8eb929dacb50afbccaf90e30827dc1cc6e1efaef58531adf96e2d43c45953f66` | modules for id `3bae974b…` |
| `rootfs-nand-openp2000-r5/rootfs.img` (**for the owner's unit only**) | 81,133,568 (619 PEBs of the 688 cap) | `c66828e017f196d6a328b2c631122d09848bd65fee059066bdd2ffde9eb66126` | static volume `rootfs`, 617 LEBs (limit 664); module trees for both ids; `mcu-ready.enable`, `state-flash.enable`, `dsp-eq.enable`; the same unit-made GStreamer registry `2e9879b5…` |
| `rootfs-nand-openp2000-r5/p2000-root-nand.sqsh` | 78,311,424 | `fc41572dd0c07705f37dc341b408d21c985fd5cf8a6cde4161e54c9daa5debe0` | the squashfs inside that `rootfs.img`; 32,768 bytes of the 617th LEB are left |
| `rootfs-openp2000-r5/p2000-root.sqsh` (stick root) | 134,926,336 | `f43796fe072c0566190fc3249dbe94f9ee87c7a3d803b9468cb7063b4c5bf9b3` | the source of the NAND root |
| `/opt/openp2000/openp2000-ui` | 16,715,972 | `a5ba870c99252d3241540d91b3add66aed39d08c6dc69127c9fdbc55e1b7f38a` | fork `ffb2794d`, armv7 static musl |
| `/opt/openp2000/livi-core` | 11,104,812 | `fef85c1df9e1a79c19160f57f1206b4d5a09cb26c8380dcf8de562d6fd2c9e60` | fork `ffb2794d`, armhf |
| `/opt/openp2000/livi-helperd` | 6,320,408 | `ee3c902e9dd59851a24b88943d8d95b77c1351a09c992f5860fcff485194f67c` | |
| `/opt/openp2000/livi-gst-host` | 1,117,556 | `b73f3689f5b4d5f95e7e3a48753049c40ac23e27c37a7d22e4b494e7a0dc5860` | built from `livi-output`, copied under the old name |
| `/opt/openp2000/openp2000-keys` | 1,051,888 | `a7b07b7fa8261debb8429e62256bd96c3f3f9733a6bdfabaa92860a4e15760ad` | |
| `/usr/lib/openp2000/openp2000-webui` | 132,532 | `e4b7cf1658689fde6eb22ce64c3248ee5e35affe5458abf2d093bf3671f57896` | static musl armv7 |
| `/usr/lib/openp2000/openp2000-testsignal` | 50,404 | `30b0e1ea0dea8ec3a6663ee556003e15fc54671f8833a3a6060962cb07f061fe` | static musl armv7 |

Other offline checks, all with 0 failed: `bootlog-test.sh` 18 ok, `wifi-test.sh` 50 ok,
`nand-test.sh` 131 ok, `init-test.sh` 22 ok, `autostart-test.sh` 48 ok, `ssh-access-test.sh`
40 ok, `test-webui-outside.sh` 49 ok (real mode, `--cap-add SYS_NICE` as r4: without it the
player-policy check cannot pass and reports 1 failure, an environment limit), `test-carplay-config.sh`
35 ok (real mode), `openp2000-dsp-test.py` 127 ok; `install/nandsim-test.sh` 14 scenarios done,
the result lines equal r4's apart from timings; `rootfs-nand/nandsim-test.sh` on this `rootfs.img`:
attached read-only, mounted, both module trees, manifest and stock copy ok, the block device equals
the squashfs; `python3 -m unittest discover -s tests`: 50 tests, OK (1 skipped). `make-stick.sh`
itself was not run; its `install-root` payload gates were run with the script's own code: kernel
size and magic, kernel id and zImage hash from the device tree (all four kernels also name their
modules image's hash), `check-ubi.py --kmod-id a663880a… --max-pebs 688` 50 ok, 619 of 688 PEBs,
volume 617 of 664.

Not done: nothing was sent to the unit, and no stick was written. The Rust cargo tests, the
simulator and the About page are the rebase note's, not repeated here. The fork's audio, video and
reverse paths, the changed web equaliser and sweep, and the `LIVI_AUDIO_PROMOTE_THREADS=0` start
script are untested on the car. No OTA package was built: `ota/make-package.py` makes signed
addon overlays (`opt/openp2000/` etc., at most 154 LEBs), not a root update, needs the owner's
private signing key (outside Git) and a root built with `OTA_PUBKEY`, which this one has not.

## OpenP2000 r4 (built 2026-12-09; offline only, NOT run on the unit)

Chain as r3 (worktree at `aa3a1c7`; no script needed a change):

1. Fork `a5d7dc4b` (`.local/mrlivi`, clean; all six reverse rows on the Car page, ui-0037):
   `platform/p2000/build.sh ui`. `app` was not rebuilt: the commit touches only `livi-ui` and
   `livi-ui-model`, which no application crate depends on; r3's four binaries are reused.
2. `webui/build-armv7.sh` (web server and the new `openp2000-testsignal`).
3. `k612/build.sh` was not run: no input of the base changed (`zImage-spike` `38cf5bb0…`, `BASE`
   unchanged).
4. `MCU_TX=1 NAND=1 install/build.sh`, twice, all seven files identical: install 316 ok, NAND
   692 ok, both VERIFIED. `openp2000-dsp` (`--json`, `eec77a93…`) is in the module image and
   the root's module trees, not in the zImage: both kernel ids change, the module image grows by
   16,384 bytes and the NAND zImage keeps about 100 KB spare.
5. `rootfs/rebin.sh` on the pinned stick root `d6c4ed38…` (7 renames, 5 binaries, 14 overlay
   files incl. web server and test signal), `rootfs/check-image.sh`: 276 ok, 0 failed, the same
   2 warnings as r3 (rebuild with `rootfs/build.sh` before giving an image to anyone).
6. `rootfs-nand/build.sh` with r3's settings: trim guards 0 failures, `check-ubi.py` 51 ok,
   module trees 51 ok, `check-inside.sh` 275 ok, 0 failed, the same 2 warnings. **Built with
   `AP_PASSPHRASE_FILE`: this `rootfs.img` is for the owner's unit only and must not be
   shared.**

| File (`kernel-boot/build/k612/…`) | Bytes | SHA-256 | Note |
| --- | ---: | --- | --- |
| `install-openp2000-r4/nand/zImage-install-nand-mcutx` | 3,960,821 | `e7ccffd675ad90d7430f29517fd2c139b461506cd094bd2822c1ad9a01bb98c7` | **the kernel for the unit**; kernel id `a663880a5004efc783f72f2d833ca6367b8a606f94454eac4246d897732ca8d4`; 102,411 bytes under 0x3E0000; MCU port gated |
| `install-openp2000-r4/nand/zImage-install-nand` | 3,960,783 | `612effac1c9d15f83b1d3526d6fd033651ad3e3ec8f76b86f2cffb50bf19498a` | same kernel and id; receive-only |
| `install-openp2000-r4/nand/p2000-modules-nand.sqsh` | 1,515,520 | `be9eac9274ba4fd9373f85ce3ddf7ba9a961e6fcc06efd06ee1508655baf9eb5` | modules for id `a663880a…`; stick fallback only |
| `install-openp2000-r4/nand/p2000-kmod-nand.tar` | 2,109,440 | `3e4d1236f08603b78e5ad826e56df81e1ffa87f37603a74d32c658af742f9aed` | the same tree for the root image |
| `install-openp2000-r4/zImage-install` | 3,613,355 | `0f74b11c9666e967c232981ca3c635129447c1db163a40d47981953f31e51278` | kernel id `3bae974b0ae5089cce87745494d8d32495412344552ac55d0e0cc306ad1fc069`; root from the stick |
| `install-openp2000-r4/zImage-install-mcutx` | 3,613,393 | `7c91113b27fc8adfd43ba66cdb90c9c3be5ddfa6f051d996c5c983101871add9` | same kernel and id; MCU port gated |
| `install-openp2000-r4/p2000-modules.sqsh` | 2,449,408 | `8eb929dacb50afbccaf90e30827dc1cc6e1efaef58531adf96e2d43c45953f66` | modules for id `3bae974b…` |
| `rootfs-nand-openp2000-r4/rootfs.img` (**for the owner's unit only**) | 81,526,784 (622 PEBs of the 688 cap) | `a1a48e9bcec1368f65905b9b6aaa59893cf0261fa473f6664256b94404b4d385` | static volume `rootfs`, 620 LEBs (limit 664); module trees for both ids; `mcu-ready.enable`, `state-flash.enable`, `dsp-eq.enable`; the same unit-made GStreamer registry `2e9879b5…` (39 plugin files, all present) |
| `rootfs-nand-openp2000-r4/p2000-root-nand.sqsh` | 78,721,024 | `caac80c7e4b4d1e24658eaae5fb3dca9a340e3641abef1cc1540e7f6f10ff11c` | the squashfs inside that `rootfs.img`; 4,096 bytes of the 620th LEB are left, so a little growth adds a PEB |
| `rootfs-openp2000-r4/p2000-root.sqsh` (stick root) | 135,192,576 | `3558f41349167de7689f8bfd9279c088d873b56d78060482c758159f691ea6e3` | the source of the NAND root |
| `/opt/openp2000/openp2000-ui` | 18,419,900 | `1846c9d7dcd4a832f95f2be9a836767e46b9604f385b3f8ee0a39bb007c204ae` | fork `a5d7dc4b`, armv7 static musl |
| `/usr/lib/openp2000/openp2000-webui` | 116,148 | `31a9efc4b2419f1987367877eabfebf0ca4c4c37b2ebc2ad70519bfd4a9a89a9` | static musl armv7 |
| `/usr/lib/openp2000/openp2000-testsignal` | 46,268 | `a94457128e6341b62c86db45bdcad2679ba921ff94bdef1650bf74a05999bc4c` | static musl armv7 |

Other offline checks, all with 0 failed: `bootlog-test.sh` 18 ok, `wifi-test.sh` 50 ok,
`nand-test.sh` 131 ok, `init-test.sh` 22 ok, `autostart-test.sh` 48 ok, `ssh-access-test.sh`
40 ok, `test-webui-outside.sh` 49 ok (real mode), `test-carplay-config.sh` 35 ok (real mode),
`openp2000-dsp-test.py` 127 ok; `install/nandsim-test.sh` 14 scenarios done;
`rootfs-nand/nandsim-test.sh` on this `rootfs.img`: attached read-only, mounted, both module
trees, manifest and stock copy ok; `python3 -m unittest discover -s tests`: 50 tests, OK
(1 skipped). `make-stick.sh` itself was not run; its payload gates were run with the script's
own code (kernel size, magic, id and zImage hash; `check-ubi.py` 50 ok; 622 of 688 PEBs).

## OpenP2000 r3 (built 2026-12-09; offline only, NOT run on the unit)

The first build after both changes in the note above: it holds the new names and no vendor
file. Everything below this section describes the 2026-12-06 build and is kept for reference.

Chain (worktree at `871665c`; outputs in the ignored `kernel-boot/build/k612/`):

1. Fork `2514fb6a` (`.local/mrlivi`, clean): `platform/p2000/build.sh ui` and `app` in
   `mrlivi-builder:0.1`. The three `id6-*.svg` pins of `svg-sources.sha256` do not match
   (`art`/`art-check` would stop); `ui` and `app` do not read them and built.
2. `webui/build-armv7.sh`.
3. `k612/build.sh`: base `zImage-spike` `38cf5bb0…` (was `c443e8a0…`; hostapd with
   `CONFIG_DEBUG_FILE`), 339 ok, VERIFIED; `BASE` in `install/build.sh` follows it.
4. `MCU_TX=1 NAND=1 install/build.sh`, twice, all seven files identical: install 316 ok, NAND
   691 ok, both VERIFIED. (`install/build.sh` now mounts `kernel-boot/k419` at `/k419`:
   without it `wifi-test.sh`'s hostapd logging check could not read `hostapd.config` in the
   container and the NAND variant ended NOT VERIFIED.)
5. `rootfs/rebin.sh` on the pinned stick root `d6c4ed38…` (7 renames, 5 binaries, 13 overlay
   files incl. the web server), `rootfs/check-image.sh`: 264 ok, 0 failed, 2 warnings (no
   Debian copyright files and no `/usr/share/doc/openp2000` notices: the pinned root predates
   them; rebuild with `rootfs/build.sh` before giving an image to anyone).
6. `rootfs-nand/build.sh` with `SRC_SQSH`/`SRC_SHA256` = that stick root, `MCU_READY=1
   STATE_FLASH=1 DSP_EQ=1 GST_REGISTRY=…/gst-registry-unit/registry.armv8l.bin
   AP_PASSPHRASE_FILE=<private file> CHECK_INSIDE=1`: trim guards 0 failures, `check-ubi.py`
   51 ok, module trees 51 ok, `check-inside.sh` 263 ok, 0 failed, the same 2 warnings.
   **Built with `AP_PASSPHRASE_FILE`: this `rootfs.img` is for the owner's unit only and must
   not be shared.** The passphrase is in the image's access point template and nowhere else
   (no log, no build-info; the template's hash is not recorded).

| File (`kernel-boot/build/k612/…`) | Bytes | SHA-256 | Note |
| --- | ---: | --- | --- |
| `install-openp2000-r3/nand/zImage-install-nand-mcutx` | 3,960,877 | `cd44002ecbd66b4b2c54b759bb81bc6707aebfbea33f6f2cf55042336423201d` | **the kernel for the unit**; kernel id `8d4e4b4fdbe6165e394ebbdb9c5cd2844ac6c4a190f6bb48b6f58d3159c7c8e2`; 102,355 bytes under 0x3E0000; MCU port gated |
| `install-openp2000-r3/nand/zImage-install-nand` | 3,960,839 | `d14ea29a4dd41a9d059fa72ed878ddc57861c4a22d6dffd84457f12b2dc80611` | same kernel and id; receive-only; 102,393 bytes under the cap |
| `install-openp2000-r3/nand/p2000-modules-nand.sqsh` | 1,499,136 | `0475128197025f1533ab675fdb6828d34d65d38733eb9b766e26e7c617658c0b` | modules for id `8d4e4b4f…`; stick fallback only |
| `install-openp2000-r3/nand/p2000-kmod-nand.tar` | 2,088,960 | `152b24d0eb076a271a08d3a8128b1787eeb75e4a9f88e6f9e00721c8608a6a4d` | the same tree for the root image |
| `install-openp2000-r3/zImage-install` | 3,613,579 | `e9ecc89cfb72f43dac4181ef36f96f6cf3a33714f9ea366973ffa3327ea91723` | kernel id `a7973f0eafda22ea83429f5bd536b966f97ff8dfa7fb317c5e084df1b80ab25c`; root from the stick; 449,653 bytes under the cap |
| `install-openp2000-r3/zImage-install-mcutx` | 3,613,617 | `829a884691397d3daa1cf7ae612b16b18de5b8f78ede097a759ea9bea08c6bb2` | same kernel and id; MCU port gated |
| `install-openp2000-r3/p2000-modules.sqsh` | 2,433,024 | `048ac0c9a488b2297ecba684c07ca99e70162c06bad4d376fcba2cc65a8818c4` | modules for id `a7973f0e…` |
| `rootfs-nand-openp2000-r3/rootfs.img` (**for the owner's unit only**) | 81,526,784 (622 PEBs of the 688 cap) | `9a89052f3ad0d1e6d88e4575554a8fcdf8bade12f7439d2cbd37714c3edd8920` | UBI image for mtd6: static volume `rootfs`, 620 LEBs (limit 664), skip-check; module trees for both ids; `/usr/share/p2000-stock/` (the project's Dropbear `f254f80c…`, `ap/hostapd.conf` + the owner's passphrase line, `ap/udhcpd.conf`); `mcu-ready.enable`, `state-flash.enable`, `dsp-eq.enable`; the unit-made GStreamer registry `2e9879b5…` (39 plugin files, all present, byte-identical to r2's) |
| `rootfs-nand-openp2000-r3/p2000-root-nand.sqsh` | 78,671,872 | `51aa9d87e83cff5f73249c1905fbc0c25a4ca5e701e07b6d890f919b0537391c` | the squashfs inside that `rootfs.img` |
| `rootfs-openp2000-r3/p2000-root.sqsh` (stick root) | 135,151,616 | `c89fec37fdb2e5c0181ec6a14cc00335ede0c28475ae5c563636c17ecf3e4ee8` | the source of the NAND root; no `/usr/share/p2000-stock`, no flags |
| `/opt/openp2000/openp2000-ui` | 18,419,900 | `88bfa986aad680c2b56cabb477909a535c2568b3d839fc2de2050e21520266c9` | fork `2514fb6a`, armv7 static musl |
| `/opt/openp2000/livi-core`, `livi-helperd`, `livi-gst-host`, `openp2000-keys` | | `3f7d6c62…`, `a45839bb…`, `5252abf9…`, `a323b603…` | byte-identical to r2's (fork `62c13755`) |
| `/usr/lib/openp2000/openp2000-webui` | 116,148 | `7809f6f3347bda1f57db7193e6750315eea63891f93bd867216b365d8658d489` | static musl armv7 |

Other offline checks on this build: `bootlog-test.sh` 18 ok, `wifi-test.sh` 50 ok,
`nand-test.sh` 130 ok, `init-test.sh` 22 ok, `autostart-test.sh` 48 ok, `ssh-access-test.sh`
40 ok (with the Dropbear end-to-end part), `rootfs/test-webui-outside.sh` 34 ok (real mode),
`rootfs/test-carplay-config.sh` 35 ok (real mode), all with 0 failed, in `p2000-k419:0.3`;
`install/nandsim-test.sh` 14 scenarios done, no failure line; `rootfs-nand/nandsim-test.sh` on
this `rootfs.img`: attached read-only, mounted, both module trees, the manifest and the stock
copy ok, the block device equals the squashfs; `python3 -m unittest discover -s tests`: 50
tests, OK (1 skipped). `make-stick.sh` itself was not run (every mode needs a volume); its
payload gates were run by hand with the script's own code: kernel size and magic, kernel id
and zImage hash from the device tree, `check-ubi.py --kmod-id 8d4e4b4f… --max-pebs 688` (50
ok), fit 622 of 688 PEBs, volume 620 of 664.

Previous build (r2, the one `docs/KERNEL_612.md` records on the unit; r3 is not installed): kernel `c61883e1…` (id
`bb4da9c8…`), `rootfs.img` `7ab37c69…` (634 PEBs), fork `62c13755`.

## The 2026-12-06 build

Built offline by `MCU_TX=1 NAND=1 rtk proxy sh kernel-boot/k612/install/build.sh` (all four kernels,
both module images), then `MCU_READY=1 rtk proxy sh kernel-boot/k612/rootfs-nand/build.sh` (the
root image for this unit) and, for comparison, the default root image with
`OUT=…/build/k612/rootfs-nand-default`. Output is in the ignored `kernel-boot/build/k612/`. Two
consecutive full rounds gave identical hashes for every file below (and for the four DTBs); verify:
install 313 checks, NAND 499 checks, both VERIFIED.

**NAND state partition, writing OFF by default** (latest, 2026-12-06, `research/persistent-state.md`;
NOT run on the unit). **Only the two NAND zImages changed** (`MCU_TX=1 NAND=1 … build.sh` twice,
identical; NAND verify 515 checks): kernel id `f5577820…`, both module images, the kmod tar, the
default kernels and so `rootfs.img` `a854ba16…` are byte-identical. The driver gains a write path for
`p2000-state` (mtd12, 0x7c60000, 25 blocks; the tail's last 4 blocks are mtd13 `stock-bbt`) that is
**closed at every boot**: all 14 partitions are registered read-only and the guard is shut; only
root, at run time, through `/sys/module/ark_nand_ro/parameters/state_write` (0600, a command-line
value is refused, every change logged) makes mtd12 writeable. Init does that, then runs the new
`/bin/p2000-statefs` (10.7 KB), only with an opt-in: `p2000-state-flash.on` on a stick (first line
`switch-only`: switch only, for `p2000-statefs blocktest`) or `/etc/openp2000/state-flash.enable` in
the root (`rootfs-nand/build.sh STATE_FLASH=1`, default 0; the images above do not have it);
`p2000-state-flash.off` overrides both. Without an opt-in nothing changes: state in RAM, the log
says "no opt-in … NAND writing stays off".

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `install/nand/zImage-install-nand` | 3,802,323 | `d9c9789e783469e71e8889a3602cff2c915585cebebee8e67810511ce17d442e` |
| `install/nand/zImage-install-nand-mcutx` | 3,802,361 | `7700620324448653751cc8ace53f7f762fb1804d12a8deedc451a91ead97ac85` (**the kernel for the unit** once approved; kernel-only flash) |

The table further down keeps the previous NAND zImages (`4329990d…`, `94d6cd1d…`): the recovery kernels
if this one is not wanted.

**OpenP2000 boot splash** (latest, `research/boot-branding.md`, `branding/`). **All four zImages
changed; nothing else did** (kernel ids `0e61b9b2…`/`f5577820…`, both module images, the kmod
tar and so `rootfs.img` `a854ba16…` are byte-identical; the spike and perf outputs too). For the
unit this is again a **kernel-only flash**: `zImage-install-nand-mcutx` `94d6cd1d…` with
`update` = `kernel`; mtd6 stays.

- Device trees (all four): `/coldboot` draws `branding/splash.oms` (OMS1, 9,404 bytes, SHA-256
  `ffc16e37…`, the `ring` proposal until the user chooses) into 0x0B400000 before the blocks
  switch to OSD1, so it replaces U-Boot's logo; the console (simplefb) moves to 0x0B658000 and
  stays hidden until init asks (`p2000-diag.on`, autostart off, no root at ~18 s), a panic (red
  band if the console has not drawn yet), the LCD driver failing, or 60 s without the LCD
  driver; the green stripe is gone. Device tree 18,775 / 19,059 bytes (+9.4 KiB).
- Kernel: `src/ark1668-coldboot.c` splash, flip, panic notifier, platform-bus notifier, timer,
  `/sys/module/coldboot/parameters/splash` (`console`, `redraw`); W=1 clean.
- Initramfs: `install/init.patch` (`splash_console`), `install/p2000-autostart` (the LCD start
  under the splash: console quiet, start, fbcon unbound, `redraw`, `prep` without its clear;
  `ui failed`/`lcd failed` bring the console back), the NAND autostart's `mark()` hook.
- Command line, `loglevel`, `fbcon=` unchanged: with `p2000-diag.on` the console looks as before.
- The U-Boot logo is separate: `make-stick.sh logo VOL` (`branding/bootlogo.jpg`, 9,921 bytes,
  `c037df81…`, `update` = `bootlogo`), `logo-stock VOL <mtd8 dump>` to go back. Not written yet.

**Wi-Fi self-recovery, diagnostic record, L2** (the build before, `research/wifi-recovery-and-diag.md`,
`research/l2-cache-cold-boot.md`). **All four zImages changed; nothing else did** (kernel ids,
module images, kmod tar, `rootfs.img` `a854ba16…` and the default `451ada62…` are byte-identical
to the previous build). For the unit this is a **kernel-only flash**: `zImage-install-nand-mcutx`
`f8b3611e…` with `update` = `kernel`; mtd6 stays. `make-stick.sh install VOL
zImage-install-nand-mcutx` with `p2000-modules-nand.sqsh` (`1e29b4dc…`, unchanged) copied as a
runtime file named `p2000-modules.sqsh` (gate 4 wants the image named in the zImage's device tree;
the NAND root's own modules are used anyway).

- NAND kernels' initramfs: the access point's watcher (`wifi-watch.sh`: deadline 30 s, steps
  hostapd → network step → rtw88 rebind → usb1 musb-hdrc rebind (VBUS cycle by the glue), at
  most 6 steps and 2 usb1 resets per boot, a check every 10 s afterwards, LIVI started late if
  the autostart had skipped it); the RAM record (`diag.sh`) saved, masked, to any FAT stick
  plugged in while the unit runs (`p2000-diag/runN/`, then the stick is read-only); init quiet
  as soon as the network has a status when a root is in use (was ~135 s without a stick); the
  flash carry waits 150 s for wlan0 (was 60 s) and records why it failed;
  `p2000-autostart livi-late`.
- All four device trees (`ark1668-p2000-install.dts`): the PL310 as stock 3.4 sets it
  (instruction prefetch, offset 0, tag/data latency 1 cycle, clock gating and standby).
  Expected on a cold start: `L2C-310 I prefetch enabled, offset 1 lines`, `AUX_CTRL 0x26020000`.
  The default install kernels change only by this.

**MCU ready frame without a stick** (later on 2026-12-06, `research/stick-free-install.md`
section 8): the install autostart (default and NAND) now sends the MCU ready frame when the
stick has `p2000-mcu-ready.enable` **or** the root has `/etc/openp2000/mcu-ready.enable`; a stick
`p2000-mcu-ready.off` vetoes both; the status names the source. This is in the initramfs of all
four install kernels, so **all four zImages changed** (kernel ids, modules images and kmod tar
did not). `MCU_READY=1` puts the empty flag (root:root 0644) into the root image; the user
approved the frame for this unit, so **`rootfs.img` `a854ba16…` (MCU_READY=1) is the one for the
unit**; the default build `451ada62…` has no flag.
Nothing here has run on the unit. Plan for the unit: `research/stick-free-install.md`.

Every install kernel carries the MCU transmit gate (`patches/install-mcu-tx-gate.patch`,
`research/mcu-ready-and-restart.md` section 8). Only the `-mcutx` device trees give the MCU port
a gate (`p2000,tx-gate`). Every device tree keeps `p2000,rx-only`.

**What changed in this build** (`research/stick-free-install.md`):

- **Root image** (retired 2026-12-08, see the note at the top): `rootfs-nand/build.sh` copied, at build time, the non-identity files the
  cold-start carry needs from the root the unit runs today (the 2026-11-19 r10 package
  `P2000-SSH2-USB-Free.zip` `d733cb00…`, no longer in the repository, its `rootfs.img`
  `54ba3d1c…`, both pinned) into `/usr/share/p2000-stock/` at the stock paths, root-only
  (directories 0700, files 0600, Dropbear 0700) with a `SHA256SUMS`: `etc/hostapd/hostapd.conf`
  (the access point template with the vendor-default passphrase; 640 bytes, hash in
  `build-info.txt` only), `etc/udhcpd.conf` (2,927 bytes, `710b5889…`), `usr/sbin/dropbear`
  (248,016 bytes, `f254f80c…`, static ARM, needs nothing else). The image has no
  `etc/p2000-ssh/authorized_keys`, so none is copied. The trimmed squashfs therefore changes
  (`p2000-root-nand.sqsh`, `rootfs.img`); the stick image `rootfs/p2000-root.sqsh` does not.
- **NAND kernels** (initramfs only; kernel id, modules and kmod tar unchanged):
  `flash-carry.sh` takes Dropbear, the template and the DHCP settings from the stock root in
  mtd6 if it is one and usable, else from the root in use's `/usr/share/p2000-stock/` (checked
  against its `SHA256SUMS`); the init mounts the root at the stick mount **before** anything
  else and writes the boot logs to the stick only with `p2000-diag.on` or once the autostart is
  done; the stick wait polls every 0.25 s and gives up after 3 s on a USB disk without FAT; the
  update rule also renames `kernel`+`filesystem` once the NAND volume is the stick's
  `rootfs.img`.
- `make-stick.sh`: `install-root` and `recovery-root` (both need `--allow-rootfs`).
- `zImage-install`, `-mcutx`, `p2000-modules.sqsh`, `p2000-modules-nand.sqsh`,
  `p2000-kmod-nand.tar` are byte-identical to the previous build.

| File (`kernel-boot/build/k612/…`) | Bytes | SHA-256 | Kernel id / note |
| --- | ---: | --- | --- |
| `install/zImage-install` | 3,607,079 | `5a2971e9b3ecdbcde012b3dd7618aee668476bdcc81a4422d7f0d96b9b7bcbaf` | `0e61b9b29021d78d5761b8265017dc558b32ba8994b37cee3780e12e4920c7d2`; root from the stick; MCU port receive-only, no gate |
| `install/zImage-install-mcutx` | 3,607,117 | `0d2c9a3255e49da51c2529df99d2ddd9f1fad8d970d624b957f7b72d5bcd4677` | same kernel and id; MCU port gated |
| `install/p2000-modules.sqsh` | 2,072,576 | `094d546d732d8238d8daf10c7603669a95cb2f9243f093b6e8a2b41183936971` | modules for id `0e61b9b2…` (unchanged) |
| `install/nand/zImage-install-nand` | 3,788,203 | `4329990dbe132a634819a369ec09d8a623ad6e24880c52239bf4e8bdc6f8ed3c` | `f5577820cf3030788a080c09a176ef78547c75049b9df1c51ff2e9a3d9fbb707`; root from NAND, stick fallback; carry from userdata + stock root or our root's copy; Wi-Fi watcher, RAM record; receive-only, no gate; 275,029 bytes under 0x3E0000; boot splash |
| `install/nand/zImage-install-nand-mcutx` | 3,788,241 | `94d6cd1db7632684604296af785888c197562bf8c1fe1ce04ed9109a7becd6bf` | same kernel and id; MCU port gated: **the kernel for the unit** (kernel-only flash now; `install-root` for a fresh unit) |
| `install/nand/p2000-modules-nand.sqsh` | 2,072,576 | `1e29b4dc9e03e21f0c5c22b9f34cf79d8303b42e6e8187da95bf5357bff6bd15` | modules for id `f5577820…`; stick fallback only (unchanged) |
| `install/nand/p2000-kmod-nand.tar` | 3,522,560 | `5250f917bb48fa6118fcf603b8a205c28e74e180559a9bf031ed063ed6e426f5` | the same tree for the root image (unchanged) |
| `rootfs-nand/rootfs.img` (**MCU_READY=1, for the unit**) | 83,099,648 (634 PEBs) | `a854ba16ff9bdd8094a8241ed39146412a04aaf8b08df14c719384b35b9c8c36` | UBI image for mtd6 (static volume `rootfs`, 632 LEBs, skip-check; 192 PEBs spare with the 20-PEB reserve); module trees for **both** ids; `/usr/share/p2000-stock/`; `/etc/openp2000/mcu-ready.enable` |
| `rootfs-nand/p2000-root-nand.sqsh` (MCU_READY=1) | 80,166,912 | `91adc6077317126de2073770f605068a9ebe95bd7148e5cb4174605246493664` | the squashfs inside that `rootfs.img` |
| `rootfs-nand-default/rootfs.img` (default) | 83,099,648 | `451ada62a2959c7b9577221651c77a0d78026a4f5a63dc56b365ed2a1503b457` | the same without the MCU flag (not for this unit's stick-free boot: no keys without a stick file) |
| `rootfs-nand-default/p2000-root-nand.sqsh` (default) | 80,166,912 | `edaf5d48b804f9322d55d479c5e41fc46f199fabd60fc26ef402a634d5ab94a9` | its squashfs |
| `rootfs/p2000-root.sqsh` (stick root, unchanged) | 135,065,600 | `d6c4ed38726943ad0cf26fa0d84ef30c4ca0151a97f9d6d2f87be2fe001cb0ea` | for `zImage-install*`, and the NAND kernels' fallback; has no `/usr/share/p2000-stock` and no MCU flag |

Installed on the unit today (`docs/KERNEL_612.md`, the L2 flash; not checked here): `zImage-install-nand-mcutx` `f8b3611e…`
(the build before the splash, same kernel id `f5577820…`) in mtd5 and `rootfs.img` `a854ba16…` in mtd6.
Superseded files of these ids: `zImage-install` `1f83c5b2…`, `435eadd8…`, `9ca5df1b…` and `3cae2f7d…`, `-mcutx`
`fd844d64…`, `21b9227e…`, `59ef7cfc…` and `436b4ee7…`, `zImage-install-nand` `08851700…`, `2571dca1…`, `bf02e12c…`, `8c8aaf48…` and `f78fc994…`,
`-nand-mcutx` `59d65691…` (an intermediate splash build, named in `research/knob-fix-build.md`), `f8b3611e…` (installed), `0c3e49cc…`, `b1c395ac…` and `dc21568e…`, `rootfs.img` `da80772f…` and `2a6832cd…`,
`p2000-root-nand.sqsh` `5637618e…` and `9a04df08…` (the trimmed root tested from the stick on
2026-12-06). They differ from the new ones only in the points above.

## What goes on the stick

- **`install-root`** (our root into mtd6, the stick-free step;
  `make-stick.sh --allow-rootfs install-root VOL zImage-install-nand-mcutx rootfs.img`):
  `zImage` = `zImage-install-nand-mcutx` (`94d6cd1d…`), `rootfs.img` (`a854ba16…`, MCU_READY=1), `update` =
  `kernel\r\nfilesystem\r\n` (20 bytes, written by the script), optionally an empty
  `p2000-diag.on` for the first boot. Nothing else is needed: the modules, the settings and the
  stock files come from the root image. No `p2000-carry.cpio`, no `p2000-nand-root.off`.
- **`recovery-root`** (back to today's system): stock `zImage` `04dc369f…`, the r10 `rootfs.img`
  `54ba3d1c…` (102,367,232 bytes), `msn_factory_configs/` (3 files), the same 20-byte `update`.
- **Boot logo** (`logo`, `research/boot-branding.md`): `bootlogo` (`branding/bootlogo.jpg`,
  9,921 bytes, `c037df81…`) + `update` = `bootlogo\r\n` (10 bytes); `logo-stock` writes the
  vendor's JPEG cut from an mtd8 dump (15,155 bytes, `3220d3cc…`). Independent of the kernel.
- **Kernel only** (`install`): `zImage` + `update` = `kernel`. With the stock root still in mtd6
  the modules come from the stick (`p2000-modules-nand.sqsh` `1e29b4dc…`, under that name or as
  `p2000-modules.sqsh`) and the root from `p2000-root.sqsh` or the trimmed
  `p2000-root-nand.sqsh` copied as `p2000-root.sqsh`. `recovery`: the stock kernel only.

What goes with what:

- `zImage-install` or `-mcutx`: the stick needs `p2000-root.sqsh` and this build's
  `p2000-modules.sqsh` (`094d546d…`). `make-stick.sh` gate 4 checks this through the DTB's
  `p2000,modules-sha256`.
- `zImage-install-nand` or `-nand-mcutx`: our `rootfs.img` in mtd6 (`install-root`), or the
  stick fallback (`p2000-root.sqsh` plus `p2000-modules-nand.sqsh`, or the trimmed root, which
  carries the modules). The cold-start carry reads the stock root while mtd6 holds it and our
  root's `/usr/share/p2000-stock/` otherwise (so with the old full stick root and our root in
  mtd6 forced off with `p2000-nand-root.off`, there is no Wi-Fi or SSH unless
  `p2000-carry.cpio` is on the stick).
- A kernel only loads modules whose directory name, `p2000-kernel-id` and four `SHA256SUMS` match
  its own. Any rebuild that changes the id needs a new modules image and a new `rootfs.img`;
  `make-stick.sh install-root` refuses a `rootfs.img` without the zImage's id.

## The stage 1 kernel rehearsed on the unit

The kernel rehearsed on the unit on 2026-12-06 by kboot (`REHEARSAL.md`, commit f0b2287) was
`zImage-install` **`eeb5286a45198d534e508e9e9810a5b1e95060c7a7c75d343571f251d13610b3`**, with
`p2000-modules.sqsh` `a75c05a8…` and `-mcutx` `b780debd…`. All three are kept in
`kernel-boot/build/k612/install-stage1/` (not touched).

What differs between it and the new default `zImage-install` `3cae2f7d…`. Checked by unpacking
both zImages (xz → Image, initramfs cpio, appended DTB) and both module images:

1. **Kernel code**: only the transmit gate patch in `drivers/tty/serial/amba-pl011.c`. The
   configuration inputs are unchanged since commit 0629ccc: `config.fragment`, `src/`, the
   install and spike DTS, `initramfs/`. The NAND symbols are invisible without MTD. On this
   kernel's default device tree the MCU port has `p2000,rx-only` and no `p2000,tx-gate`, so
   `pl011_tx_room()` is 0 and transmit data is discarded exactly as patch 0002 did. There is no
   gate attribute, and the boot log line is the same "receive-only" one.
2. **Initramfs**: exactly two files differ.
   - `/bin/p2000-autostart`: the exit-3 message now reads "port cannot transmit: receive-only or
     no transmit gate in the device tree"; exit 4 is new ("gate reports a wrong byte count"); the
     header comment is updated.
   - `/etc/p2000-kernel-id`, which follows from item 3.
3. **Module image**: only `bin/p2000-mcu-ready` (the gate-aware tool) and `p2000-kernel-id`
   differ. All `.ko` files, the firmware and hostapd are byte-identical. On a port without a
   gate the tool still refuses with exit 3, as stage 1 did.
4. **Device tree**: only `p2000,zimage-sha256` and `p2000,modules-sha256` differ (the hashes of
   the new files).

So on the default kernel nothing changes at the MCU wire, and the only behaviour change is the
autostart's wording.
