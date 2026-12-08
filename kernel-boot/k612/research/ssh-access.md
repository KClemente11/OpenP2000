# SSH access as a Settings page (NAND kernel, 2026-12-08)

Owner goal: images ship with SSH **off** and with **no password**. The user turns
SSH on in Settings > System > SSH access and generates (or regenerates) a password
there, shown on screen. Offline work only: nothing here has run on the unit.

## Summary

| Part | File | Where it runs |
| --- | --- | --- |
| Privileged helper, the only starter of Dropbear | `install/p2000-ssh` -> `/bin/p2000-ssh` | initramfs, as root, outside the Debian root |
| Host key maker (Ed25519, Monocypher, nolibc, ~13 KB) | `install/p2000-sshkey.c` -> `/bin/p2000-sshkey` | initramfs |
| Network start calls `p2000-ssh boot` instead of Dropbear | `install/init-nand.patch` (net_up) | init |
| Watcher restarts Dropbear only while SSH is on (`p2000-ssh ensure`) | `install/wifi-watch.sh` | init's watcher |
| Access point no longer needs an SSH identity in userdata | `install/flash-carry.sh` | init |
| `== ssh:` line in the RAM diagnostic summary (no secrets) | `install/diag.sh` | init |
| Build and checks | `install/inner.sh`, `install/verify.sh` | shared build (not run here) |
| Offline tests | `install/ssh-access-test.sh`, `nand-test.sh`, `wifi-test.sh` | `p2000-k419:0.3` |
| UI page and wiring | `patches-proposed/ui-0026-…`, `ui-0027-…` | openp2000-ui (outside the root, as root) |

## The helper's interface

`/bin/p2000-ssh` takes exactly one word and reads no input. Paths are fixed (test
hooks only with `P2000_SSH_TEST=1`; the UI runs as root, so this is hygiene, not
a privilege boundary).

| Command | Caller | Effect | Exit |
| --- | --- | --- | --- |
| `status` | UI | `key=value` lines: `enabled running reason choice saved password keys password_login hostkey fingerprint address available`; also `/run/p2000-ssh/status` (0644). No secret. | 0 |
| `on` | UI | saves `enabled=on`; host key made if there is none; Dropbear started | 0; 3 no login at all; 4 no carry (Dropbear or address) |
| `off` | UI | saves `enabled=off`; RAM credential removed; Dropbear **and its sessions** stopped | 0 |
| `newpass` | UI | new password from `/dev/random`, its hash saved, the running Dropbear's credential replaced at once; the password printed **once** on stdout | 0; 1 RNG/hash/save failure |
| `boot` | init's `net_up` | the start decision (below) | 0 |
| `ensure` | Wi-Fi watcher | Dropbear again only if SSH is on and it died | 0/1 |

Every command except `status` takes a lock (`/run/p2000-ssh/lock`, a stale holder
is taken over). Exit 5 = busy, 2 = usage (any extra or unknown word).

Password: 16 characters from `abcdefghijkmnpqrstuvwxyz23456789` (32 symbols, no
`0 o 1 l`, a byte modulo 32 is unbiased), shown as `xxxx-xxxx-xxxx-xxxx` (the
dashes are typed too): 80 bits. Hash: BusyBox `mkpasswd -m sha512 -S
'rounds=10000$<16 salt chars>' -P 0` (password through a pipe, never in argv) =
exactly the owner Dropbear credential format (`ssh/owner/credential.h`,
`$6$rounds=10000$` + 16 + `$` + 86 = 119 bytes), checked before it is stored.

## Where the state lives

| Path | Content | Notes |
| --- | --- | --- |
| `/r/state/ssh/` (0700) | `enabled` (`on`/`off`), `password.hash` (0600), `hostkey` (0600, only if made on the unit) | flash state (UBIFS on mtd12, `nand-root.sh`), **outside** `/r/state/root/`, so never bound or copied into the Debian root (`state_path_ok` refuses `*ssh*` anyway); never in an image |
| `/run/p2000-ssh/` (0700, RAM) | `want` (SSH should run), `reason`, `status` (0644), `lock`; without a flash state also `password.hash`, `hostkey` | gone at restart |
| `/data/p2000-ssh/owner.credential` (RAM) | the hash Dropbear checks at every auth | present only while SSH is on |
| `/carry/` (RAM, from userdata read-only) | userdata host key, owner credential, owner + image keys, `ssh-provisioned` marker | unchanged sources; the marker is new |

Writes: `.new`, `sync`, rename, `sync` (the flash state is mounted `-o sync`).

## Start decision (`p2000-ssh boot`, first match wins)

1. `p2000-ssh.off` on the stick present at start: off for this start.
2. `p2000-ssh.on` on the stick present at start: on for this start (recovery
   without a screen; only existing logins work, nothing new is authorised; the
   saved choice is untouched). The stick must be mounted at `/mnt`.
3. `enabled` saved in the flash state: the user's choice.
4. **Legacy**: the unit's own userdata held an SSH login before the page
   (`/carry/ssh-provisioned`, written by the flash carry when userdata has
   `owner.credential` or `owner-keys`), or a kboot/stick carry brings an owner
   credential: **on, as before**, until the user chooses. Keys that come with
   an image (`etc/p2000-ssh/authorized_keys`) never count.
5. Otherwise off (every new unit, every image).

Login while on: the page's password if there is one, else the userdata owner
credential, else keys only (`!`). Owner keys (userdata `owner-keys`) and any
image keys stay honoured while SSH is on. Dropbear keeps the stock options
(`-E -j -k -T 3`: no port forwarding, three auth attempts) and listens on the
access point's address only (`192.168.43.1:22`), so password login is reachable
only over the hotspot.

## Host key

1. userdata's `p2000-ssh/dropbear_ed25519_host_key` (the stock key, the one the
   owner's client pins) whenever present: always wins, never copied anywhere;
2. else `/r/state/ssh/hostkey`, checked by `p2000-sshkey check` (seed and
   public half must agree); a damaged one is renamed `.bad` and replaced;
3. else made at the first `on` by `p2000-sshkey gen` (32 bytes from
   `/dev/random`, which on 6.12 blocks until the CRNG is ready) into the flash
   state, or into RAM when there is no flash state (status `hostkey=ram`,
   `saved=no`, the page says it holds until the next start).

The fingerprint is computed from the public half only (bytes 51..82) as
`ssh-keygen -l` prints it (SHA256, base64 without padding), shown on the page.

## Migration on the owner's unit (already provisioned)

- userdata has the stock host key and an owner credential and/or owner keys, so
  the flash carry writes `ssh-provisioned`: **SSH stays on at the next start**
  (reason `legacy`) with the same host key (the pinned one), the same owner
  credential and the same keys. Nothing is written until the owner touches the
  page. Nothing locks the owner out silently.
- Turning it off on the page saves `off`; from then on it stays off (the legacy
  rule no longer applies). Recovery without a screen: `p2000-ssh.on` on a stick.
- Generating a password replaces the old stock password at once (Dropbear
  re-reads the credential at every auth); keys keep working.
- If the owner prefers the strict reading (off by default even on provisioned
  units), set `SSH_LEGACY=off` in `p2000-ssh`; then `p2000-ssh.on` on a stick or
  the page is the way in. **Not decided here; owner to choose.**

## Threat notes

- **Hotspot attacker.** The access point passphrase comes from the stock
  template (the same value the stock UI uses: research/cold-start-credentials.md),
  so treat the hotspot as reachable by others. SSH is off unless the user turns
  it on; when on, the password is 80 random bits, hashed with SHA-512 crypt
  (10,000 rounds); Dropbear allows 3 attempts per connection and limits
  unauthenticated connections per address (MAX_UNAUTH_PER_IP 5, 30 in all).
  Online guessing is not practical.
- **Shoulder surfing.** The password is shown only right after it is made,
  with Hide/Show while the page is open; leaving the page overwrites it in
  memory. It cannot be shown again later (only its hash exists); a lost
  password means generating a new one.
- **Logs and records.** The helper never prints the password except once on
  stdout to the UI; never the hash or the private key. The UI logs only that a
  password was made. The diagnostic dump reads only the status names and masks
  the RAM credential. Tests plant real outputs and grep every log for them.
- **NAND dump / physical access.** Hash and generated host key are in the flash
  state unencrypted, like the stock userdata. An 80-bit random password is not
  crackable from its hash; a stolen host key allows impersonation, as with the
  stock system. Someone with physical access can already reflash the unit; the
  stick switch only turns on logins that already exist.
- **Image hygiene.** No password, hash, host key or seed is in any image;
  keys baked into an image cannot turn SSH on. (Changed 2026-12-08: the
  `/usr/share/p2000-stock` directory of our root image no longer carries image
  keys or an access point passphrase. It holds the project's own Dropbear and
  the access point files of `rootfs-nand/ap/`; the passphrase is per unit, in
  the flash state. Only an image built with the private `AP_PASSPHRASE_FILE`
  holds one, and that image is for one unit.)
- **Sessions.** `off` stops existing sessions too (all Dropbear processes in
  the initramfs are ours).
- **Privilege.** The UI runs as root outside the root; the helper's narrow
  interface protects against UI bugs and odd input, not a compromised UI.

## Tests (2026-12-08, all offline, container `p2000-k419:0.3`)

- `install/ssh-access-test.sh`: 40 checks, 0 failed. The key tool (host and
  ARM nolibc builds; openssl agrees on the public half; no overwrite; damaged
  key refused); the helper under the unit's own ARM BusyBox with a stub
  Dropbear: default off and nothing written, on refused without a password,
  newpass (shape, hash verified with crypt, 0600 in 0700), on (host key made,
  options, address, credential), restart keeps choice/hash/key, regenerate
  replaces the credential at once (old one no longer matches), off, stick on /
  off / both / unmounted, ensure, legacy (credential, keys-only, owner keys
  marker), image keys alone stay off, no flash state, damaged host key, fixed
  interface and paths, stale lock, no secret in any log/status/trace/stderr.
  End to end with Dropbear 2026.94 + `ssh/owner/dropbear-owner.patch` built
  from the pinned source: password login under a strict known_hosts made from
  the reported key, wrong password refused, regenerate (old refused, new works,
  no restart), restart keeps the host key, key login, wrong pin refused by the
  client, nothing after off, no password in Dropbear's log.
- `install/nand-test.sh`: 107 ok (no-identity cases now bring up the access
  point; the provisioned marker; image keys alone are not provisioned).
- `install/wifi-test.sh`: all ok (SSH off is healthy; step 2 calls `ensure`
  only while on; Dropbear started only by p2000-ssh).
- UI fork: `cargo test -p livi-ui-model` 119 passed (6 new);
  `cargo test -p livi-ui --example openp2000_simulator --no-default-features`
  44 passed; clippy clean for the new code.

Not run: the shared builds (`install/build.sh`, `rootfs-nand/build.sh`,
`verify.sh`), anything on the unit.

## Open questions and risks

1. **Legacy default** (above): on for provisioned units until the owner
   chooses. Owner to confirm or switch to `SSH_LEGACY=off`.
2. **Flash state opt-in.** Choice, hash and a generated host key persist only
   with the flash state (`STATE_FLASH=1` image or `p2000-state-flash.on`).
   Without it everything is per start and a generated host key changes at
   every start (the page says "not saved"). Check that the owner's image has it.
3. **Which Dropbear.** Dropbear comes from the stock root in mtd6 or our
   image's `/usr/share/p2000-stock` copy (since 2026-12-08 always the owner
   build from `ssh/owner/build`). Password login needs the owner build
   (`owner.credential` support); the status says `password_login=no` otherwise
   and the page shows a note. A generic image must ship the owner build.
4. **Shared images.** Closed 2026-12-08: nothing is copied from a vendor or
   owner root any more (`rootfs-nand/build.sh`); a default image holds no
   passphrase and no keys.
5. **No SFTP, no key enrollment on the page.** Keys can only come from userdata
   (or the image). Adding a key over SSH (as the stock-era `p2000-ssh-enroll
   add-key`) would be a follow-up.
6. Unit validation pending: first `on` timing (key generation, CRNG), the page
   on the real screen, the stick switch, a power cycle with the flash state.
