# Cold-start credentials: Wi-Fi, SSH and LIVI from the unit's own flash, read-only

> **Changed 2026-12-08.** This note records the design as built on its date. Since then the root image carries no vendor file and no vendor archive is a build input. `/usr/share/p2000-stock/` (the name is kept because installed kernels read it) holds the project's own files: Dropbear from `ssh/owner/build` and the access point files `rootfs-nand/ap/hostapd.conf` and `udhcpd.conf`, written for this hardware, with no passphrase. The access point passphrase is per unit: `/r/state/wifi/passphrase` in the flash state, else 16 characters from the kernel RNG saved there, never printed (optional private build input `AP_PASSPHRASE_FILE`). The UBI geometry is checked against constants recorded in `check-ubi.py` (`STOCK_GEOMETRY`); `STOCK_ZIP` is only an optional cross-check. Vendor packages come only from the user (`P2000_STOCK_ZIP`, `P2000_UNIT_ROOT_ZIP`), to restore or cross-check the user's own unit. Paths under `firmware/` below were removed from the repository. Current description: the headers of `rootfs-nand/build.sh`, `install/flash-carry.sh` and `install/make-stick.sh`.

Date 2026-12-06. Built and checked offline (host harness and QEMU with nandsim); **nothing here
has run on the unit, and nothing was written to any NAND.** Labels: **[V]** verified in a file,
build or test (path:line or command), **[I]** inference, **[U]** unknown until the unit shows it.
Kernel source lines are 6.12.118 (`p2000-k612-src`, `linux-6.12.118/`).

Applies to the NAND install kernels only (`zImage-install-nand`, `-nand-mcutx`). `zImage-install`
and `-mcutx` and their `p2000-modules.sqsh` are byte-identical to before (section 6).

## 1. Problem and result

A kboot jump hands the 6.12 init a carry archive built under stock by `k419/carry.sh`; U-Boot hands
over nothing, so the cold-booted kernel had no access point, no SSH and no LIVI configuration
(`docs/KERNEL_612.md`, "First cold boot from NAND"). The NAND init now builds the same `/carry`
in RAM from the unit's own flash, read-only, and feeds the unchanged consumers (`net_up` in init,
the autostart's LIVI configuration step). New file `install/flash-carry.sh`; wiring in
`install/init-nand.patch`; kernel options and command line in `install/nand.fragment`.

## 2. What the carry holds and where each item comes from

What `k419/carry.sh` puts into `/carry` [V `kernel-boot/k419/carry.sh:31-68,84-96`] and what
consumes it [V init `net_up`, NAND init lines 110-155; `initramfs/p2000-autostart:124-125,187-195`;
`rootfs/outer/carplay-config.sh:11,43-53`]:

| `/carry` item | Stock source (kboot path) | Cold start now | Secret |
| --- | --- | --- | --- |
| `hostkey` | `/data/p2000-ssh/dropbear_ed25519_host_key` | **userdata**, same file [V] | yes |
| `owner.credential` | `/data/p2000-ssh/owner.credential` | **userdata**, same file, if present [V] | yes (salted hash) |
| `authorized_keys` | `/data/p2000-ssh/owner-keys/authorized_keys` + `/etc/p2000-ssh/authorized_keys` | owner keys from **userdata**; the second file from the **stock root** (it is in the root image, not in userdata) [V] | public |
| `dropbear` | `/usr/sbin/dropbear` | **stock root**, same file; not in userdata [V] | no |
| `udhcpd.conf` | `/etc/udhcpd.conf` | **stock root**, same file; not in userdata [V] | no |
| `hostapd.conf` | `/tmp/hostapd.conf`, written at run time by the stock UI | built from the **stock root**'s template `/etc/hostapd/hostapd.conf` with the stock UI's rule (below); **not in userdata** | yes (passphrase) |
| `wlan0.addr` | `ifconfig wlan0` | fixed `192.168.43.1 255.255.255.0`, the address the stock UI sets (`MsnCoreApp` string `ifconfig wlan0 192.168.43.1`) [V strings] | no |
| `p2000-seed`, `seed` | `/usr/sbin/p2000-seed`, 512 fresh bytes of `/dev/urandom` | **never** (below) | seed: yes, single use |

**Why the access point cannot come from userdata.** `MsnCoreApp::enableHostApd(int,int)`
(decompiled from the generic vendor binary `usr/bin/MsnCoreApp` of the original firmware's root,
Ghidra headless, function at 0x35e38) [V]:

- loads `/etc/hostapd/hostapd.conf` (an ini of `key=value` lines), sets `ssid` to `carplay_` +
  the lower-cased right-hand part of tag 0x1101e, sets `wpa_passphrase` to a **string constant
  compiled into the binary**, `preamble=1`; with the 5 GHz flag `hw_mode=a`, `channel=36`,
  `dtim_period=1`, `ht_capab=[SHORT-GI-20][SHORT-GI-40]`, `ieee80211n=1` (else `g`/11);
  `wmm_enabled=1`; in CarPlay mode (1) removes `bssid` and sets
  `vendor_elements=DD0800A0400000020023`; saves `/tmp/hostapd.conf`.
- The constant equals the template's own `wpa_passphrase` value (compared by program, not
  printed) [V]. So the unit's access point passphrase is the vendor default, the same on every
  unit with this firmware, and present in the vendor root file system, **not in userdata**.
- Tag 0x1101e is the Bluetooth local address: the UI logs `BT Local Address: "…"` (reply to
  `AT+ADDR`) and then starts hostapd; the SSID suffix is its last four hex digits [V a stock UI
  log under `validation/` of another worktree, 2026-11; [I] for the tag mapping]. It is not on
  the flash in a form init can read before the Bluetooth stack runs [U whether the Bluetooth
  stack caches it under `/data`].

**Smallest safe alternative, implemented:** while mtd6 still holds the stock root (today's state),
read it the same way as userdata (UBIFS, read-only) and take `usr/sbin/dropbear`,
`etc/udhcpd.conf`, `etc/p2000-ssh/authorized_keys` and the template from it. `hostapd.conf` =
template without comments, blank lines and the keys the UI sets, plus the UI's CarPlay values for
5 GHz (this unit runs 5 GHz channel 36, `kernel-boot/README.md:424`) and
`ssid=carplay_<last four hex digits of wlan0's MAC>` (`flash-carry.sh:45-51,150-166`). Nothing
secret is stored anywhere new; the passphrase stays where stock keeps it.

Differences to the stock access point: **the SSID differs** (`carplay_` + wlan0 MAC instead of
the Bluetooth address, [I] a different suffix), the passphrase is the same. The Mac has to join
that network once (same passphrase); the phone is given SSID and passphrase by LIVI over iAP2
when CarPlay starts (LIVI's configuration takes both from `/carry/hostapd.conf`) [I]. The SSID is
in the boot log (`flash carry: … (ssid carplay_xxxx)`), it is not secret.

**After the stock root is replaced** by our `rootfs.img` (the `filesystem` flash, not done), the
template, Dropbear and `udhcpd.conf` are no longer on the unit; init then says `flash carry: stock
root: volume rootfs on rootfs is static, not a UBIFS volume (the access point passphrase, Dropbear
and the DHCP settings are only in the stock root)` and starts no network. Options for that step,
for the user to decide [not implemented]: (a) put Dropbear (owner build
`f254f80c…` from `ssh/owner/build/`, public) and a default `udhcpd.conf` into the module tree, and
the vendor template (a public vendor file, but it holds the passphrase) into our root image;
(b) keep `p2000-carry.cpio` on the stick for that unit; (c) a per-unit passphrase derived from the
host key: no storage at all, but the operator could not learn it without moving key material,
so it is not proposed.

**The seed is never used.** `p2000-ssh/seed*` in userdata belongs to the stock system's next boot;
crediting it here and again under stock would credit the same bytes twice (`docs/SSH.md`,
"Persistent startup design"). `flash-carry.sh` reads only the three SSH files above. 6.12
initialises its random generator itself (jitter entropy when a reader blocks) [I]; how long
Dropbear waits for it on the unit is [U] (net_up logs the entropy count).

**Login material.** The owner Dropbear accepts nothing unless `/data/p2000-ssh/owner.credential`
is a valid root-owned 0600 file in a 0700 directory (`ssh/owner/credential.h:9-56`); `net_up`
recreates exactly that in RAM. With the credential alone, login is by owner password (the state
recorded on 2026-11-18, `kernel-boot/README.md:417-418`); enrolled keys in
`owner-keys/authorized_keys` and the image's `etc/p2000-ssh/authorized_keys` are copied to
`/root/.ssh/authorized_keys` as today. Whether the operator's key is in one of those two places on
the unit is [U]; if it is in neither, key login fails and password login still works.

## 3. Design

**Kernel** (`install/nand.fragment`):

- `ubi.mtd=userdata,0,0,1` added to the forced command line: UBI attaches mtd7 at boot as
  **ubi1** (fixed number, so it stays ubi1 if the rootfs attach fails; `0,0` = default VID header
  offset and bad-block limit, `ubi/build.c:859-860`). The partition is not writeable, so UBI
  attaches it read-only (`ubi/build.c:754-757`). A failed attach of one partition does not stop
  the other or the boot with UBI built in (`ubi/build.c:1296,1313`).
- `CONFIG_UBIFS_FS=y`, `UBIFS_FS_ADVANCED_COMPR=y`, `UBIFS_FS_LZO=y`; ZLIB, ZSTD, XATTR,
  AUTHENTICATION, ATIME off. Both stock volumes are LZO: superblock `default_compr` = 1 in the
  vendor `userdata.img` and `rootfs.img`, and in the main image [V by reading byte 84 of the
  superblock]; stock mounts `/data` with `-o sync` only (stock `etc/rc.d/rcS:40`), so nothing
  selects another compressor [I: a file chattr'ed to zlib would fail to read; none is expected].
  UBIFS selects CRC16, which is the bt group's `crc16.ko` in the other builds: `inner.sh` now
  leaves a group module out when the kernel builds it in (only `bt/crc16.ko`, checked by
  `verify.sh`).
- **Size:** `zImage-install-nand` 3,678,847 → 3,761,903 bytes (**+83,056**; UBIFS, the LZO
  compressor, CRC16, `flash-carry.sh`); limit 0x3E0000 = 4,063,232, **301,329 bytes to spare**.

**On-flash format of userdata** [V vendor `userdata.img` in the vendor update package
`vendor-update-v20221121.zip`, extracted to a scratch directory and
deleted]: UBI, PEB 128 KiB, VID header at 2048, data at 4096, one **dynamic** volume id 0
`userdata`, flag `autoresize`, UBIFS format 4, LEB 126,976, max 48 LEBs, LZO, free-space-fixup
flag; content of the generic image: one empty file `msndatadef`. Stock attaches it with
`ubiattach -m <mtd>` and mounts `ubi1_0` on `/data` with `-o sync`, and **reformats it if the
mount fails** (rcS:25-58). The ARK partition table names mtd7 `userdata`
(`nand/ark_nand_ro.c:766`).

**init** (`install/init-nand.patch`, `install/flash-carry.sh`):

1. init sources `flash-carry.sh` right after the install init's `carry_start` (NAND init line
   277), so its `carry_start` is used from the first call: at most one network start per boot,
   marked by `/run/p2000-carry.started` (`flash-carry.sh:177-189`).
2. Order of sources: kboot's `/carry` (initrd) → `p2000-carry.cpio` on a stick present at start
   (unchanged `carry_from_stick`, now only before any start: NAND init line 377) → the flash.
   `carry_tick` (main loop, line 417) starts the flash path once no stick is expected (none seen
   within 1 s, or the 15 s wait is over); a stick without the archive starts it right after its
   mount. A stick that comes later changes nothing.
3. `flash_carry` (subshell, `umask 077`): for each of `userdata`/`userdata` and
   `rootfs`/`rootfs` it requires from sysfs: the MTD partition with `MTD_WRITEABLE` clear, the UBI
   device on it with `ro_mode` 1, the volume dynamic (`flash-carry.sh:68-91`); mounts
   `-t ubifs -o ro,nosuid,nodev,noexec ubiN:VOL` on `/run/p2000-flash/v` (0700) (`:94-97`);
   copies only regular files that are not links and are size-bounded into `/carry.flash` (0700)
   (`:102-111`); unmounts at once (`:98`); refuses with a message naming the reason, never the
   content; builds `hostapd.conf` and `wlan0.addr`; checks the passphrase is 8..63 characters
   without printing it (`:150`); waits up to 60 s for wlan0; sets modes (dir 0700, files 0600,
   `dropbear` 0700) and renames the directory to `/carry` (`:167-169`). Then `net_up` runs
   unchanged. If anything fails: no `/carry`, network status `none`, the reason in the kernel
   log.
4. The autostart is unchanged: its LIVI step waits for the network status and takes the
   passphrase from `/carry/hostapd.conf` (`initramfs/p2000-autostart:124-125,187-195`).
5. The private mount namespace and 0700 RAM home rules of `AGENTS.md` concern the stock SSH
   service and are untouched; under 6.12 everything stays in init's RAM as with the kboot carry.

## 4. Read-only guarantee

Three independent layers below the shell, each alone enough; init adds sysfs checks and has no
writing tool.

1. **MTD and driver** (unchanged, `research/install-nand-kernel.md` section 3): `ark_nand_ro` has
   no program/erase path and masks `MTD_WRITEABLE` on all 13 partitions including mtd7
   (`nand/ark_nand_ro.c:755-772`); every MTD write, erase, OOB write and mark-bad returns EROFS
   without that flag (`mtdcore.c:1405,1573,1765,2357,2426`).
2. **UBI in read-only mode** (mtd7 attached the same way as mtd6): `ro_mode` set before the scan
   (`ubi/build.c:754-757`); every I/O write/erase/mark-bad refuses (`ubi/io.c:248,327,547,623`);
   EBA write, unmap, static write and atomic change refuse (`ubi/eba.c:452,1020,1124,1202`); the
   background worker never runs in `ro_mode` (`ubi/wl.c:1689`); the userdata volume's
   **autoresize is skipped** (`ubi/build.c:786-787`, seen in the QEMU test). Note that UBIFS
   opens its volume `UBI_READWRITE` even for a read-only mount (`fs/ubifs/super.c:2192`), so the
   EROFS guards that matter are those in eba.c/io.c, not the descriptor mode
   (`ubi/kapi.c:546`).
3. **UBIFS mounted -o ro on a read-only UBI device**: `init_constants_early` sets `ro_media` for
   a read-only UBI device (`fs/ubifs/super.c:516-519`), and a read-write mount is then refused
   (`:1294-1297`), as is a remount read-write (`:2025-2027`). With `ro_mount`: no background
   (commit) thread (`:1380-1382`); recovery of the index/LPT heads only read-write (`:1403`,
   `recovery.c:958`); LPT opened for reading only (`:1409`); no free-space fixup (`:1413`); the
   master node's dirty flag is not written (`:1419`); orphans are not cleared (`orphan.c:708-723`;
   on an unclean volume `kill_orphans` only edits the in-memory index); size recovery keeps the
   inodes in memory (`super.c:1515-1518`, `recovery.c:1502-1503`); the read-write tail is skipped
   (`super.c:1465-1514`) and the mount ends with **"recovery deferred"** (`:1535-1537`).
   Journal replay on an unclean journal: a damaged LEB is **queued** in memory, not rewritten
   (`recovery.c:505-516`); a recovered master node is kept in memory (`recovery.c:302-308`). Every
   flash write wrapper asserts `!ro_media && !ro_mount` (`fs/ubifs/io.c:110,130,150,169`), a
   commit asserts the same (`commit.c:115`), `sync` does nothing on a read-only super block
   (`fs/sync.c:43`), and unmount writes only when not `ro_mount` (`super.c:1953`).

**Dirty journal:** the mount succeeds read-only with the journal replayed in RAM (QEMU test,
section 5). If a mount ever fails (unrecoverable corruption), `flash_carry` stops with
`userdata: read-only UBIFS mount of ubi1:userdata FAILED (nothing was written; …)`; no retry, no
write, no network; `p2000-carry.cpio` on a stick remains the way round. The stock system finds
userdata exactly as it left it (its own rcS would repair, or reformat, on its next read-write
mount; we never do).

## 5. Tests

All with fake material generated at test time (random strings starting `FAKE-…`, a fake
passphrase, a fake seed; nothing that looks like or is a key), deleted afterwards; never in Git.

**`install/nand-test.sh`** (host, init's main part with stubs; run by `verify.sh` for the NAND
variant): 28 new checks, all pass: cold start without a stick builds `/carry` from fake userdata
and a fake stock root (dir 0700, files 0600, dropbear 0700), contents equal the sources, owner +
image keys concatenated, no seed copied; `hostapd.conf` = template + UI rule (5 GHz ch 36,
`ssid=carplay_eeff` from the fake MAC, the passphrase line kept, no comments/`bssid`/old values);
exactly two UBIFS mounts, both `-o ro,nosuid,nodev,noexec`, both unmounted, no work directory left;
kboot carry wins; stick archive wins; stick without archive → flash after its mount; a later stick
with an archive changes nothing; 15 refusals (UBI not read-only — then nothing is mounted at all —,
MTD writeable, not attached, no partition, mount fails, no/linked host key, no login material,
our root image in mtd6, stock-root mount fails, no Dropbear, no template, short passphrase, no
wlan0), each leaving no `/carry`, status `none`; credential-only and keys-only logins accepted;
**no fake secret in the output** of any scenario.

**`install/init-test.sh`**: one new check, the install (non-NAND) init has no flash path.

**`install/nandsim-test.sh`** (QEMU virt Cortex-A15, nandsim with the unit's chip ID and
partitions all read-only, UBI and UBIFS as modules with the variant's options, the real
`flash-carry.sh`): two new boots.

Each userdata state is prepared on a scratch range (writable alias) and copied raw into mtd7;
then UBI is loaded with `mtd=rootfs,2048 mtd=userdata,2048,0,1 block=0,rootfs` (the command
line's parameters) and `carry_tick` runs [V `kernel-boot/build/k612/install/nandsim/results.txt`,
185 RESULT lines, logs `boot-flash*.log`]:

| Boot | userdata state | Result |
| --- | --- | --- |
| `flash` | attached read-write once (auto-resized), mounted `-o sync`, unmounted cleanly: as after a stock shutdown | `ubi1 … attach in read-only mode`, `ro_mode 1`; carry built, network status 0; `/carry` 0700, files 0600, `dropbear` 0700; host key, credential, owner + image keys, Dropbear, DHCP equal to the sources (cmp), no seed; `hostapd.conf` with the template passphrase, `ssid=carplay_12ab`, 5 GHz ch 36 |
| `flash-dirty` | the same, then the credential replaced and a file added (journal only), raw copy taken **while mounted** (power cut) | `UBIFS (ubi1:0): recovery needed` … `recovery deferred` … `R/O mode`; the carry holds the **credential written after the last commit** (journal replayed in RAM) and the journal-only file is visible; everything else as `flash` |
| `flash-fresh` | the image as `ubinize` made it, never attached read-write | auto-resize skipped (R/O mode), so the volume keeps 13 LEBs; the UBIFS mount fails (`EINVAL`: under 17 LEBs, `fs/ubifs/super.c:540-544`, silent under BusyBox's `MS_SILENT`); `flash carry: userdata: read-only UBIFS mount … FAILED`, no `/carry`, status `none` — the failure path, with nothing written |

In all three: a read-write mount is refused by UBIFS (`cannot mount read-write - read-only
media`; BusyBox then retries read-only by itself, which the test detects from `/proc/mounts`), a
`touch` on the read-only mount and a remount read-write are refused, a write to `/dev/mtd`
(userdata) is refused; after unloading UBIFS and UBI, **mtd6 (848 PEBs) and mtd7 (48 PEBs) are
byte for byte unchanged** (SHA-256 before attach and after detach) and **nandsim counted no erase**
during the read-only phase. Host check: **none of the 7 fake values appears in any of the 11
console logs.** The eight stage-1 boots (NAND root, refusals) give the same results as before.
(A stock-like userdata on the unit has been attached read-write by stock, so it is auto-resized
[I]; a never-resized one would be refused as `flash-fresh` shows.)

**`install/verify.sh`** (both variants, run by `build.sh`): install 283 checks (2 new),
NAND 409 checks (40 new), both VERIFIED; two consecutive builds gave identical hashes for all
seven install files (section 6).

## 6. Artifacts

See `install/ARTIFACTS.md`. Unchanged: `zImage-install` `3cae2f7d…`, `-mcutx` `436b4ee7…`,
`p2000-modules.sqsh` `094d546d…`. New: `zImage-install-nand` `f78fc994…`, `-nand-mcutx`
`dc21568e…`, kernel id `f5577820…` (was `ca60fc59…`: the configuration changed), hence a new
`p2000-modules-nand.sqsh` `1e29b4dc…`, `p2000-kmod-nand.tar` `5250f917…` and `rootfs.img`.

**Re-flashing the kernel with a stick** (`install/README-stick.md`, `make-stick.sh install`):
replace `zImage` (= `zImage-install-nand-mcutx`, `dc21568e…`), `update` (8 bytes, `kernel`), and
**`p2000-modules-nand.sqsh` (`1e29b4dc…`)**: with the stock root still in mtd6 the modules come
from the stick, and the new kernel refuses the old image (`7d9070a8…`, other id). Keep
`p2000-root.sqsh` (`d6c4ed38…`, unchanged). Remove any `p2000-carry.cpio` if the flash path is to
be tested (a stick archive wins). `rootfs.img` matters only for the `filesystem` flash, which
would also remove the stock root this design reads.

## 7. First run on the unit: what to expect, how to judge

Kernel log (`kmsg.log` on the stick, the screen) in order, no secret in any line:

1. `ubi0: attaching mtd6` … `ubi1: attaching mtd7`, `ubi1: MTD device 7 is write-protected,
   attach in read-only mode`, likely `ubi1 warning: cannot reserve enough PEBs for bad PEB
   handling` (as for mtd6, harmless) and possibly `skip auto-resize because of R/O mode`;
   `ubi1: volumes count: 1` and the `userdata` volume. **Bad sign:** `cannot attach mtd7`.
2. After the stick (or ~1 s without one): `no carry archive: reading the unit's flash …`.
3. `UBIFS (ubi1:0): … mounted UBI device 1, volume 0, name "userdata", R/O mode`; if stock was
   powered off uncleanly also `recovery needed` and `recovery deferred` (fine). The same for
   `ubi0:0`, `name "rootfs"`. **Bad sign:** any UBIFS error, `cannot mount`, `corrupt`.
4. `flash carry: SSH identity from userdata, access point (ssid carplay_xxxx), DHCP and Dropbear
   from the stock root, read-only; login: owner credential …` — or a `flash carry: <reason>` line
   that names the missing piece.
5. As after kboot: `wlan0 up as 192.168.43.1`, `access point started`, `owner SSH credential in
   place`, `SSH ready on 192.168.43.1:22`; network status `0` when init goes quiet; the autostart
   status shows the LIVI configuration written.

Judge: join `carplay_xxxx` with the usual passphrase; SSH with the existing pinned
`known_hosts` must connect **without a host-key warning** (same host key) — a warning means stop.
CarPlay: the phone should be told the new SSID by LIVI. Afterwards, under stock, nothing should
have changed (SSH, settings); the kernel cannot have written, but the stock boot is the check.

## 8. Not verified

- Everything on the unit: attach of the real mtd7 (written by 3.4's UBI and the stock UBIFS,
  possibly with bit flips or a dirty journal), mount times, memory, the order of events. [U]
- That the unit's `/data/p2000-ssh` holds the files under these names today (from
  `docs/SSH.md` and the 2026-11-18 read-only check, `kernel-boot/README.md:417-418`). [U]
- Which Dropbear build is in the unit's stock root and whether the operator's key is in
  `owner-keys` or in the image's `authorized_keys`. [U]
- The Bluetooth-address SSID mapping (tag 0x1101e) and whether CarPlay reconnects cleanly with
  the different SSID (LIVI hands SSID and passphrase to the phone). [I]
- UBIFS reading a file stored with a compressor other than LZO (not built). [I none exist]
- nandsim allows sub-page writes and uses software ECC; the ARK controller does neither (as in
  `install-nand-kernel.md` section 6.1). [I]
- Random-number readiness for Dropbear without the carried seed. [U]
