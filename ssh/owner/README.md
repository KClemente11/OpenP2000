# Password-capable Dropbear

`sh ssh/owner/build.sh` builds the SSH server that OpenP2000 ships: upstream
Dropbear 2026.94 with `dropbear-owner.patch` and `credential.h`, static ARM,
linked against musl. Run `sh ssh/build-dropbear.sh` first; this build uses
the sources and `localoptions.h` it leaves in `ssh/build/`.

Output goes to `ssh/owner/build/` (ignored by Git), or to a new directory
given as the only argument. The script refuses an existing output directory.
It writes `dropbear`, its `readelf` report, the build logs, `config.h`,
`localoptions.h` and `SHA256SUMS`. The NAND root build
(`kernel-boot/k612/rootfs-nand/build.sh`) puts that `dropbear` into the root
image.

## What the patch changes

- Only `root` can authenticate.
- The server never uses the system password database. For every
  authentication request, public-key requests included, it reads
  `/data/p2000-ssh/owner.credential`. Removing that file therefore rejects new
  logins at once, also on connections that are already open.
- The credential file must be a regular file owned by root with mode 0600 and
  one link, inside a root-owned 0700 directory. It holds either one SHA-512
  crypt hash in the fixed form
  `$6$rounds=10000$<16 salt characters>$<86 characters>`, or a single `!`,
  which allows keys only. A missing, malformed or untrusted file disables
  both password and key authentication.
- Password authentication is compiled in; PAM stays out.

## How it is used

The helper `/bin/p2000-ssh` writes the credential and starts this server when
the owner turns SSH on in **Settings > System > SSH access**. The page makes
the password on the unit and shows it once; only the hash is stored. The host
key stays the same when the password is replaced. Use the fingerprint shown
on the page to verify the first login.

See [docs/SSH.md](../../docs/SSH.md) for the page, the status on hardware and
host-key pinning, and
[ssh-access.md](../../kernel-boot/k612/research/ssh-access.md) for the design
and tests.
