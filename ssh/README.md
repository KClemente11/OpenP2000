# SSH server build and operator keys

How SSH works on OpenP2000, and how to pin a unit's host key, is in
[docs/SSH.md](../docs/SSH.md). This directory builds the Dropbear server the
root image carries and prepares an operator's client key.

- `build-dropbear.sh`: downloads Dropbear 2026.94 and musl 1.2.6, checks their
  SHA-256 values, and builds a static ARM `dropbear` and `dropbearkey` with
  public-key authentication only. It also keeps the sources and
  `localoptions.h` in `ssh/build/` for the owner build.
- `Dockerfile.toolchain`: the musl toolchain image used by that build
  (`p2000-dropbear-musl:1.2.6`), from a digest-pinned Debian bookworm base
  and a snapshot.debian.org package pin. See "Toolchain and the pinned hash".
- `Dockerfile.dropbear`: the earlier toolchain image, on top of a local
  compiler image whose Dockerfile is not here (`DROPBEAR_TOOLCHAIN=legacy`).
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

`build-dropbear.sh` takes its ARM compiler from one of two places
(`DROPBEAR_TOOLCHAIN`):

- `toolchain` (the default): `Dockerfile.toolchain`. Debian bookworm's
  `arm-linux-gnueabihf` GCC 12.2.0 and binutils 2.40, from a base pinned by
  digest and packages pinned by a snapshot.debian.org time, and musl 1.2.6
  (SHA-256 pinned) built static into `/opt/p2000-musl`. Two builds of the
  owner Dropbear with it gave the same binary.
- `legacy`: the earlier compiler image `p2000-launcher-qt474:0.1`, when it is
  present locally (its ID is checked), with `Dockerfile.dropbear` on top. Its
  Dockerfile is not in this repository and Ubuntu has since replaced its
  package versions, so it cannot be rebuilt from public parts.

The PTY probe runs the built `openpty-probe` in a digest-pinned Debian armhf
image under emulation (Docker needs ARM emulation, as for the rest of the
build).

Hashes of the owner build (`ssh/owner/build/dropbear`, the binary the NAND root
carries; `DROPBEAR_SHA256` in `kernel-boot/k612/rootfs-nand/build.sh`):

| Toolchain | SHA-256 | Status |
|---|---|---|
| `Dockerfile.toolchain` (2026-12-12, the default pin) | `e09fa9fb98d26610427e529e01bb5acc777661e89855fde1f61b30bdee4ab326` | built, not confirmed on the car |
| legacy image (since 2026-11) | `f254f80cfb9174f7ba92fdae40824696d89a9ac3e1cb47ab9b76f5e9edb6798a` | ran on the car |

Both come from the same pinned sources, patch and options, and
`verify_dropbear.py` audits them the same way. To build with the legacy image,
pass `DROPBEAR_TOOLCHAIN=legacy` here and `DROPBEAR_SHA256=f254f80c...` (in
full) to the root image build.

`owner/build.sh` checks the tool image ID against the reviewed legacy one.
A Docker image ID differs between two builds of the same Dockerfile, so with
`Dockerfile.toolchain` pass `DROPBEAR_TOOLCHAIN_ID=any` (as
`release/build-release.sh` does) or the ID that `build-dropbear.sh` wrote to
`ssh/build/build-provenance.json`.

No private key, host key or password is built into anything here. Do not copy
one unit's private state to another unit or into an image.
