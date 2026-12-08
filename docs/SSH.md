# SSH access

OpenP2000 images ship with SSH **off** and with no password. The owner turns
it on from the unit's screen. The full design, threat notes and test list are
in [ssh-access.md](../kernel-boot/k612/research/ssh-access.md).

## Status

- The helper, the host-key tool and the settings page pass their offline
  tests (helper under the unit's ARM BusyBox, real logins against the
  patched Dropbear with strict host-key checking).
- A build that contains the SSH access page has booted on the car.
- The page itself is **not yet confirmed working on the car**: turning SSH on
  and off there, generating a password, the first host-key generation and a
  power cycle with saved state are still to be checked.

## What exists

| Part | Where |
| --- | --- |
| Settings page (**Settings > System > SSH access**) | the OpenP2000 fork of LIVI |
| Root helper, the only program that starts Dropbear | `kernel-boot/k612/install/p2000-ssh`, installed as `/bin/p2000-ssh` |
| Ed25519 host-key tool | `kernel-boot/k612/install/p2000-sshkey.c`, installed as `/bin/p2000-sshkey` |
| Dropbear 2026.94 server with the owner patch | `ssh/build-dropbear.sh`, then `ssh/owner/build.sh`; see [ssh/README.md](../ssh/README.md) |
| Offline tests | `kernel-boot/k612/install/ssh-access-test.sh` |
| Operator key setup | `ssh/setup.py`, tested by `tests/test_ssh_setup.py` |

The page offers:

- an On/Off switch. Turning it on with no login at all makes a password
  first;
- **Generate**: a 16-character password shown as `xxxx-xxxx-xxxx-xxxx`
  (80 bits, without `0 o 1 l`), made on the unit from the kernel random
  source. Only its SHA-512 crypt hash is stored. The password is shown right
  after it is made, can be hidden and shown again while the page is open, and
  is forgotten when the page is left. A lost password means generating a new
  one;
- the login (`root@192.168.43.1`) and the host key's SHA256 fingerprint.

The helper takes one fixed word (`status`, `on`, `off`, `newpass`; the init
script and the Wi-Fi watcher use `boot` and `ensure`) and reads no input. It
never prints the hash or the private key, and prints a new password once, to
the page.

Dropbear listens on the access point address only, port 22. Port forwarding
is off and each connection gets three authentication attempts. There is no
SFTP server; files can be copied through an SSH stream with `cat`. Turning SSH
off stops the server and its open sessions.

## Where the state lives

- The saved choice, the password hash and a host key made on the unit are in
  the unit's flash state, outside the Debian root and never in an image.
  Without a writable flash state they live in RAM and last until the next
  start; the page then says the key is not saved.
- If the unit's `userdata` partition already holds a Dropbear host key, that
  key is used and never copied elsewhere. Otherwise the unit makes an Ed25519
  key at the first **On** and keeps it.
- A unit whose `userdata` already held an SSH login before the page existed
  keeps SSH on until its owner chooses on the page. Keys that come with an
  image never turn SSH on.
- Without a screen: an empty file `p2000-ssh.on` on a USB stick present at
  start turns SSH on for that start, with the existing logins only. An empty
  `p2000-ssh.off` turns it off for that start.

## Operator key setup

`ssh/setup.py` makes a dedicated client identity for work on a unit. Run it
from the repository root:

```sh
python3 ssh/setup.py
```

It asks for a passphrase through `ssh-keygen`, stores the private key at
`.local/ssh/id_ed25519` and writes the public key to
`ssh/config/authorized_keys`. Both paths are ignored by Git. It refuses to
overwrite an existing key pair and checks that an existing pair matches
before reusing it. There is no bundled key and no fallback to a personal key.

Options:

- `--public-key FILE` imports one existing Ed25519 public key and creates no
  private key;
- `--replace-authorized-key` is required before a different key replaces the
  one already in `ssh/config/authorized_keys`;
- `--no-passphrase` makes an unencrypted key, for bench automation only.

With a passphrase, load the key into `ssh-agent` before batch use:

```sh
ssh-add .local/ssh/id_ed25519
```

The setup only prepares local files. It does not change a running unit, and
the SSH access page has no key enrolment yet: the page's password is the way
in. Never commit private keys, authorised-key files or host-key files.

## Host-key pinning

Never bypass host-key checking. Do not use `StrictHostKeyChecking=no`, and do
not accept a changed key to get past a warning.

1. Read the fingerprint from the SSH access page on the unit's own screen.
2. Join the unit's Wi-Fi access point and compare the key the unit offers
   with that fingerprint. A network key scan alone does not establish
   identity.
3. Store the verified public host key in `ssh/config/known_hosts`. The file
   is local to one checkout and one unit, and is ignored by Git.

Then connect with the pin enforced:

```sh
ssh -F /dev/null -o StrictHostKeyChecking=yes \
  -o UserKnownHostsFile=ssh/config/known_hosts root@192.168.43.1
```

If the unit shows a different key, find out why before connecting. A key kept
only in RAM changes at every start, and a unit that lost its saved state
makes a new key. In both cases read the new fingerprint from the screen and
replace the pin deliberately.

A host key or its pin belongs to one unit. Do not copy private state from one
unit to another, and do not put private keys, password hashes or host keys in
images, logs or chat.
