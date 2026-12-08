# SSH server build and operator keys

How SSH works on OpenP2000, and how to pin a unit's host key, is in
[docs/SSH.md](../docs/SSH.md). This directory builds the Dropbear server the
root image carries and prepares an operator's client key.

- `build-dropbear.sh`: downloads Dropbear 2026.94 and musl 1.2.6, checks their
  SHA-256 values, and builds a static ARM `dropbear` and `dropbearkey` with
  public-key authentication only. It also keeps the sources and
  `localoptions.h` in `ssh/build/` for the owner build.
- `Dockerfile.dropbear`: the musl toolchain image used by that build
  (`p2000-dropbear-musl:1.2.6`), on top of the earlier compiler image.
- `Dockerfile.toolchain`: the same tool image from a public Ubuntu 22.04
  base, for a checkout without the earlier compiler image. Untested; see
  "Toolchain and the pinned hash" below.
- `verify_dropbear.py`: checks the source archives and audits the built
  binaries (static ARM, PTY support). `--sources-only` checks the archives
  alone.
- `owner/`: the password-capable server that OpenP2000 ships. See
  [owner/README.md](owner/README.md).
- `setup.py`: makes a dedicated operator Ed25519 key, or imports a public
  key. Tests: `tests/test_ssh_setup.py`.

Local files, all ignored by Git:

- `ssh/build/`: build output and downloaded sources.
- `ssh/config/known_hosts`: the verified host key of the operator's own unit.
- `ssh/config/authorized_keys`: the operator's public key, written by
  `setup.py`.
- `.local/ssh/id_ed25519` at the repository root: the operator's private key.
  It never goes into an image.

Build order: `sh ssh/build-dropbear.sh`, then `sh ssh/owner/build.sh`. The
NAND root build (`kernel-boot/k612/rootfs-nand/build.sh`) takes
`ssh/owner/build/dropbear` and stops if it is missing.

## Toolchain and the pinned hash

`build-dropbear.sh` needs the emulator image `p2000-emulation:0.1`, built
from `docker_build/Dockerfile.emulation`, and an ARM compiler. The compiler
comes from one of two places:

- The earlier compiler image `p2000-launcher-qt474:0.1`, when it is present
  locally. The script refuses one whose ID differs from the reviewed one,
  then builds `Dockerfile.dropbear` on it without network access. The
  Dockerfile of that image is no longer in this repository, so only a
  machine that already has the image can take this path.
- Otherwise `Dockerfile.toolchain`, which builds the same kind of toolchain
  from public parts: Ubuntu 22.04, its `arm-linux-gnueabihf` GCC 11.4.0 and
  binutils 2.38 packages, and musl 1.2.6 built static into
  `/opt/p2000-musl`. This is what the earlier image contained, read from the
  image itself. The recipe has not been built yet. It needs the network, and
  Ubuntu may have replaced a pinned package version; the header of the file
  says how to pass a newer one.

The Dropbear hash that the root image build pins (`DROPBEAR_SHA256` in
`kernel-boot/k612/rootfs-nand/build.sh`, the SHA-256 of
`ssh/owner/build/dropbear`) and the tool image ID that `owner/build.sh`
expects were both produced with the earlier compiler image. A toolchain
built from `Dockerfile.toolchain` can produce a different binary. That
binary is equally valid: it comes from the same pinned sources and options,
and `verify_dropbear.py` audits it the same way. Only the recorded hash
changes. To build with a fresh toolchain:

1. `sh ssh/build-dropbear.sh`. It builds the tool image and writes the image
   IDs, compiler version and binary hashes to
   `ssh/build/build-provenance.json`.
2. `DROPBEAR_TOOLCHAIN_ID=any sh ssh/owner/build.sh`, or give the new image
   ID from step 1 in place of `any`.
3. `sha256sum ssh/owner/build/dropbear` (`shasum -a 256` on macOS).
4. Build the root image with `DROPBEAR_SHA256=any`, or with the hash from
   step 3.

To make the new build the reference, record the hash from step 3 as the
default `DROPBEAR_SHA256` in `kernel-boot/k612/rootfs-nand/build.sh`, the
new image ID as the default `DROPBEAR_TOOLCHAIN_ID` in `owner/build.sh`,
and the package versions and base digest actually used in
`Dockerfile.toolchain`. Then remove the "untested" note from that file and
from this section.

No private key, host key or password is built into anything here. Do not copy
one unit's private state to another unit or into an image.
