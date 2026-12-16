# Building and installing

Read the whole of
[kernel-boot/k612/install/README-stick.md](../kernel-boot/k612/install/README-stick.md)
and [SAFETY.md](SAFETY.md) before you touch a unit.

In short:

1. **Build.** The kernel, the initramfs, the root images and the tools are
   built in Docker from [kernel-boot/](../kernel-boot/README.md). The kernel
   is Linux 6.12 from kernel.org plus the patches and drivers in
   `kernel-boot/k612/`. The UI and the CarPlay stack are built from LIVI plus
   the patch series in `kernel-boot/k612/research/patches-proposed/`.
   See [kernel-boot/k612/README.md](../kernel-boot/k612/README.md).
2. **Make the installer stick.** `kernel-boot/k612/install/make-stick.sh`
   writes the kernel, the root image and an `update` file to a FAT32 USB
   stick.
3. **Install.** At a cold start the unit's own U-Boot reads `update` and
   writes the kernel partition (mtd5) and, if asked, the root partition
   (mtd6). The boot loaders, the U-Boot environment and the user data
   partition are never written.
4. **Go back.** A recovery stick made from the vendor's update package puts
   the original kernel, or kernel and root, back. You supply that package.
   See [RECOVERY.md](RECOVERY.md).

The history of the port, with dated results from the unit, is in
[KERNEL_612.md](KERNEL_612.md). The earlier Linux 4.19 stage is in
[KERNEL_419.md](KERNEL_419.md).

If you pass a built image on to anyone, [SOURCE.md](../SOURCE.md) says what
source and records you have to keep with it.

## Release build

One command builds a release from a clean checkout, with Docker (with ARM
emulation for armhf containers: Docker Desktop has it; on Linux install
`qemu-user-static`/binfmt), `git`, `curl`, `make` and `python3`, and the
public internet:

```sh
sh release/build-release.sh
```

It builds the committed `HEAD` (uncommitted changes are not built) in a fresh
clone under `release/work/` and writes `release/out/`:

| File | What it is |
| --- | --- |
| `zImage` | The NAND install kernel with the MCU port gated (`zImage-install-nand-mcutx`) |
| `rootfs.img` | The NAND root, a UBI image for mtd6 |
| `update` | Exactly `kernel\r\nfilesystem\r\n`, the tokens the unit's updater reads |
| `openp2000-<version>-src.tar.gz` | `git archive` of this repository at the built commit |
| `openp2000-livi-<version>-src.tar.gz` | The patched LIVI tree the UI and CarPlay binaries come from |
| `packages.txt`, `packages-source.txt` | The Debian packages in the root, binary and source versions |
| `BUILDINFO` | Version, commits, every pinned input, build image ids, output hashes, gate results |
| `SHA256SUMS` | Of all the files above |

The version is `VERSION`, plus `-<stage>` while `release/STAGE` is not empty
(for example `0.3.0-alpha`). It goes into the About page and into the root's
`/etc/p2000-root-nand`.

What the script does, in order: builds every build image from its committed
Dockerfile (bases pinned by digest, Debian packages by a snapshot.debian.org
time); the kernel (`kernel-boot/k612/build.sh`, whose `zImage-spike` must equal
the `BASE` pinned in `install/build.sh`, then `MCU_TX=1 NAND=1
install/build.sh`); Dropbear, the web interface, the echo canceller (checked
against its pin) and the slim FFmpeg; a first Debian root; the LIVI fork
(upstream `f-io/LIVI` at the commit in
`kernel-boot/k612/research/patches-proposed/README.md` plus the
`openp2000-*.patch` series, applied with `git am`) against that root; the root
again with the LIVI binaries; the NAND root (`rootfs-nand/build.sh`) with
`MCU_READY=1 STATE_FLASH=1 DSP_EQ=1`, no access point passphrase, no GStreamer
registry and wired CarPlay on (`release/check-wired.sh`); then the install-root gates of `make-stick.sh`
(`release/check-payload.py`: kernel size and id, `check-ubi.py --max-pebs
688`, the `update` file). Any failed check stops the build; nothing is weakened
to get an image out. Per-step times are in `release/work/times.txt`, logs in
`release/work/logs/`.

`release/cache/` keeps downloads only (source archives, the Rust toolchain and
crates, the LIVI upstream commit); every image and output is rebuilt each run.
The build images are tagged with the names the scripts use
(`p2000-k419:0.3`, `mrlivi-builder:0.1`, ...), replacing local images of those
names. Nothing here touches a unit.

**Reproducibility (2026-12-12): partly checked.** Two builds of one commit gave the same `zImage`
(and the `zImage-spike` the install build pins), package lists, source archives and built programs
(kernel modules, LIVI and UI binaries, Dropbear, web interface, echo canceller). The root image
(`rootfs.img`) still differs between two builds: the build-time machine id, ldconfig's cache and
the FFmpeg archive times were found and fixed, and some difference inside the root remains, not yet
identified. Compare a release's `BUILDINFO` with your own build; see
[kernel-boot/k612/install/ARTIFACTS.md](../kernel-boot/k612/install/ARTIFACTS.md).

To make a stick from a release, see [INSTALL.md](INSTALL.md).

### What CI does

`.github/workflows/release.yml` runs on every push to `main` and by hand.
A push that changes only documentation starts no run: `docs/**`,
`README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `AGENTS.md` and the notes
in `kernel-boot/k612/research/*.md`. Markdown files that the build or the
tests read (`SOURCE.md`, `LICENSING.md`, `THIRD-PARTY-NOTICES.md`,
`kernel-boot/PROVENANCE.md`) still start one.

1. **tests** (`ubuntu-latest`): the Python unit tests, `make -C
   kernel-boot/k612/webui test`, and the offline shell suites that need no
   build image (install `init`, `bootlog`, `wifi`, `nand`, `wifi-country`, `autostart`; the
   initramfs `autostart`; the root's web service, web outside the root and
   CarPlay config tests; the call-audio settings test). A shell suite that
   fails is run once more; passing on the second try counts, with a warning
   on the run's page that names the suite (a timing flake to fix). Left out: the QEMU
   NAND-simulator tests (`install/nandsim-test.sh`, `nand/state-nandsim-test.sh`,
   `ota/addon-nandsim-test.sh`, `rootfs-nand/nandsim-test.sh`; each builds a
   test kernel), `ota/ota-host-test.sh` and `install/ssh-access-test.sh`
   (need the `p2000-k419` image and a kernel source volume), `release/check-wired-test.sh`
   (needs the `p2000-k419` image), the call-aec
   PipeWire tests (armhf PipeWire under emulation), and
   `nand/write-path-test.sh` (needs flash dumps from a unit).
2. **build** (`ubuntu-24.04-arm`, the same architecture as an Apple Silicon
   Mac): `sh release/build-release.sh`, then uploads `release/out/` and the
   build records as workflow artifacts. Two GitHub Actions caches carry
   over between runs: `release/cache` (downloads, the Rust toolchain and
   crates, and the slim FFmpeg build, which is reused while
   `ffmpeg-slim/build.sh` and the root's Debian snapshot stay the same;
   `BUILDINFO` says when it was) and `release/image-cache` (`docker save`
   archives of the build images, keyed by their Dockerfiles, loaded instead
   of built). Everything else, the kernel, the roots and LIVI included, is
   built from source on every run.
3. **publish** (`main` only): if the tag `v<version>` does not exist, it tags
   the commit and publishes the release "OpenP2000 <version>" with the
   CHANGELOG section of `VERSION`, the checksums and the files above; a
   pre-release while `release/STAGE` is set. If the tag exists, it updates the
   rolling pre-release `main-latest` (tag moved to the commit, assets
   replaced, notes from the Unreleased section). A versioned release is never
   changed or deleted.

### Release flow

- Work goes to `main` with a line under "Unreleased" in `CHANGELOG.md`. Each
  push refreshes `main-latest`: built, not run on a unit.
- A push that changes only documentation starts no run (see above). Any
  other push that should not rebuild `main-latest` (a typo in a script
  comment) puts `[skip release]` in the message of its last commit: the tests run, build
  and publish are skipped. Only the last commit of a push counts. GitHub's
  own `[skip ci]` (also `[ci skip]`, `[no ci]`, `[skip actions]`,
  `[actions skip]`) skips the whole run, tests included, and counts in the
  message of any commit of the push: do not quote those markers in a commit
  message by accident. A version bump pushed with `[skip release]` is not
  published until the next push without it.
- To release, run `python3 release/bump-version.py patch|minor|major|X.Y.Z` (it moves the
  Unreleased notes under the new version) and set `release/STAGE` (`alpha`,
  `beta`, or empty for a final release). The push publishes `vX.Y.Z[-stage]`.
- Releases carry "built, not confirmed on the car" in `BUILDINFO`. Which build
  ran on the car is recorded in the release notes and in
  [kernel-boot/k612/install/ARTIFACTS.md](../kernel-boot/k612/install/ARTIFACTS.md).

## Tests

```sh
python3 -m unittest discover -s tests -q
```

The operating system parts have their own shell test suites under
`kernel-boot/k612/` (for example `install/nand-test.sh` and
`install/autostart-test.sh`); most of them run in the project's Docker
images. The web interface can be run on a computer against a mock unit with
`kernel-boot/k612/webui/run-mock.sh`. See
[CONTRIBUTING.md](../CONTRIBUTING.md).

## Repository layout

| Path | Contents |
| --- | --- |
| [`kernel-boot/`](../kernel-boot/README.md) | The operating system: Linux 6.12 kernel patches and drivers, BusyBox initramfs, root images, installer stick, OTA tool, web interface, branding, and the dated research notes. |
| `kernel-boot/k612/research/patches-proposed/` | The OpenP2000 fork of LIVI, kept as a patch series. |
| [`docs/`](README.md) | Status, safety, recovery, history of the port, SSH, and research on the original system. |
| [`audio/aec3-spa/`](../audio/aec3-spa/README.md) | Call echo cancellation as a PipeWire module. |
| [`ssh/`](../ssh/README.md) | Dropbear build and operator key setup. |
| `scripts/`, `ghidra_scripts/` | Analysis tools: MCU package decoders, kernel image inspection, Ghidra export scripts. They work on files you supply. |
| `docker_build/` | Container definitions for the root file system tools, emulation and the LIVI build base. |
| `release/` | Version stage, the release build (`build-release.sh`), its payload check, version bump and changelog tools. |
| `tests/` | Python tests for the scripts. |

Build output, credentials and vendor firmware are ignored by Git and are
never committed.
