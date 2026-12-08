# CarPlay bring-up as one command (6.12)

Date 2026-11-22. Everything here was written and checked offline; **nothing in it has run on the unit**.
Labels: **[built]** built or run in this session on the host (scripts, mock ssh, BusyBox, armhf container
under qemu); **[read]** read in a file; **[inferred]** reasoning that only the unit can settle;
**[unit]** needs the unit, not tested.

## The command for the next session

```
WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh up-612 --confirm
```

It runs `jump-612 --confirm`, waits (at most `UP_WAIT`, 300 s) until SSH answers under 6.12, then
`carplay-612`. If the unit is back but the control socket `~/.ssh/p2000-ctl` died with the jump, it
says so once and keeps waiting: log in again as before and it carries on. On a unit that already runs
6.12: `sh kernel-boot/unit.sh carplay-612`. [built, unit]

## What each command does

| Command | Does | Skipped when |
| --- | --- | --- |
| `up-612 --confirm` | `jump-612 --confirm`, bounded wait for 6.12 over SSH, `exec carplay-612` | - (needs `WIFI_COUNTRY`, `FB` like `jump-612`) |
| `carplay-612` | 8 numbered steps below | per step |
| `carplay-status-612` | read-only: `openp2000-carplay status` (processes with pid/uptime/RSS, last `active session`, `SETUP screen`, `MFi auth` lines with addresses masked, Bluetooth power/discoverable, memory), then on the unit: decoded pictures per second over 5 s from the `vdec` interrupt count (one interrupt per picture: [inferred]), UDP drops (the `drops` column summed over `/proc/net/udp` and `udp6`, plus `RcvbufErrors`), UART lines of `/proc/tty/driver` (the `oe:` overrun count), MemAvailable | - |
| `carplay-stop-612` | `openp2000-carplay stop`: key bridge, core, helper, GStreamer host; Bluetooth back to not discoverable/pairable; services keep running | - |

`carplay-612` steps (progress lines `[n/8]`; each fails fast with a message; the existing single commands
`lcd-612`, `hantro-612`, `audio-612`, `bt-612`, `i2c-612` still work and share the same code):

1. 6.12 running, stick root mounted (waits up to 30 s for `/newroot`).
2. Module groups lcd, hantro, audio, bt, i2c, in the manual order. A group is skipped when its device
   exists: `fb0` named `*lcd*`, `hantro_vpu` in `/proc/modules`, `SDDAC` in `/proc/asound/cards`,
   `/sys/class/bluetooth/hci0`, `/dev/i2c-0`. After loading, it waits up to 10 s for the device.
3. `outer/carplay-outer.sh prep` on the unit: `dmesg -n 1`; fbcon unbound; `fb0` zeroed (once, or again
   when a console was unbound); `rmem_default`/`rmem_max` 4194304, `tcp_rmem 4096 2097152 6291456`
   (harmless to repeat; the kernel side may also set them); hostname `openp2000`.
4. `openp2000-services start` in the stick root, skipped when `openp2000-services status` reports nothing
   "not running".
5. LIVI binaries: used from the image's `/opt/openp2000` when all four are there (the manifest hashes are
   printed and compared with the local build; a difference is only a note). Missing ones are uploaded
   from the local build (`kernel-boot/k612/rootfs/find-bins.sh`) with a read-back hash, written to a
   temporary name and renamed. `LIVI_UPLOAD=1` uploads all four over the image's (overlay copy in RAM,
   about 16.6 MB of the 48 MB overlay).
6. Config: `outer/carplay-config.sh` runs on the unit and writes `/newroot/root/.config/LIVI/config.json`
   (keys as in the manual session: `wirelessCpEnabled` true, `wirelessAaEnabled` false, `wifiInterface`
   wlan0, `carPlayMfiI2cBus` 0, `carPlayMfiPowerGpio` -1, `btAdapter` hci0, `carName` "OpenP2000",
   `projectionFps` 60, `audioInputDevice` "ark_adc"). `wifiPassword` is taken from the access point's own
   `/carry/hostapd.conf` (fallback `/tmp/hostapd-essential.conf`), `wpa_passphrase=` line. The passphrase
   is never in a shell variable, argument, environment variable, echo or log: it goes through
   `sed | head | tr | sed` into a umask-077 temp file and is concatenated into the config with `cat`; the
   temp file is removed on exit; the config is mode 600 in a 700 directory. Skipped when `livi-core`
   runs and a config exists (core rewrites the file with every key). [built: the writer was run on the host
   against a test file with `"`, `\`, `$`, backtick, space and CR in the passphrase; the JSON parsed and
   the value round-tripped; no file contained it elsewhere.] The test passphrase was a dummy.
7. `outer/carplay-outer.sh keys`: the outer FIFO `/run/p2000-keys` is bind-mounted into the root (only
   if `/proc/mounts` does not show it); the running `p2000-mculisten` has its `map=` read from
   `/proc/<pid>/cmdline` and is restarted (receive-only, same device and arguments, appending to
   `/var/log/mcu.log`) only when it differs from
   `03:RotateLeft,04:RotateRight,01:Up,02:Down,0c:Left,0d:Right,05:Enter,06:Back,09:Next,08:Previous,17:Voice`;
   with no listener it finds the `e8000000` UART as init does.
8. `p2000-root openp2000-carplay start`, then `status`.

### `openp2000-carplay` (in the image, `/usr/local/sbin`)

`start|stop|restart|status|logs [core|keys|all] [LINES]`, run as `p2000-root openp2000-carplay ...`.
`start` refuses without `/root/.config/LIVI/config.json` (it never writes or prints it), starts
`openp2000-services` if the session bus or PulseAudio socket is missing, starts `livi-core` detached
(`setsid`) with exactly the environment of the manual session, log `/tmp/livi-core.log`, then waits up to
20 s for core's socket and starts `openp2000-keys --fifo /run/p2000-keys --bind-rotation` (log
`/tmp/openp2000-keys.log`; skipped with a warning when the FIFO is not in the root). Idempotent: running
processes are left alone (found by exact process name, no pid files). Optional extra environment for core
from `/etc/openp2000/carplay.env` (`NAME=value` lines, parsed, not sourced; example file next to it; for
`LIVI_AUDIO_REALTIME_SINK_ARGS`, `GST_DEBUG`). `status` and `logs` mask IPv4, link-local IPv6 and
IPv6/MAC-like groups and drop lines containing pass/psk/secret/private; the IPv6 masking is best effort
(a short address such as `::1` is not masked), so do not paste raw `logs` output into chats. [built:
under qemu in `check-inside.sh` with fake binaries: usage, status with nothing running, refusal without
config, start, the exact environment, env file, argument of the key bridge, idempotence, masking, stop.]
[unit]: that the real binaries behave the same, that `setsid` under the chroot detaches cleanly from an
SSH session, that core's socket is `/run/user/0/livi/core.sock` ([read] in `livi-services-build.md` 1.1).

### Timeouts

Every ssh call goes through `tmo`: a perl `alarm` around the ssh client (macOS has no `timeout`; perl
ships with it), 90 s for remote commands (`R_TIMEOUT`), 300 s for uploads (`UP_TIMEOUT`), 10 s for the
control-socket check, 8 s polls in `up-612`; plus `-o ServerAliveInterval=5 -o ServerAliveCountMax=3`
(which do not act on calls riding on an existing control master, hence the alarm). A timeout prints
`ssh call timed out`. Without perl the calls are unbounded as before. [built: wrapper only exercised
against a mock ssh; the alarm exit status 142 is the shell's 128+SIGALRM.]

## Image

`kernel-boot/k612/rootfs/build.sh` now also installs the binaries found by `find-bins.sh`
(`$OPENP2000_BINS`, else `.local/mrlivi-build/artifacts/openp2000-app` in the worktree or the main
checkout) into `/opt/openp2000` with `/opt/openp2000/MANIFEST.sha256` (copied next to the image as
`openp2000-binaries.sha256`), plus `openp2000-carplay` and `/etc/openp2000/carplay.env.example`. Without
binaries it still builds (and says so). **To put new LIVI binaries into the image: rebuild them in the fork
(`platform/p2000/build.sh app`), then run `sh kernel-boot/k612/rootfs/build.sh` (one command), copy the new
`p2000-root.sqsh` to the stick.** `check-image.sh` verifies the manifest, the NEEDED libraries of all four
binaries and warns when the image differs from the local build.

Built image (this session): 78,405,632 bytes, sha256
`4bbca584eaf143c5ed9c0ee1e20bf7ead26aff424e89636cc9c499f71c23a81c` (was 72,224,768 bytes, `c1024211`;
+6.2 MB compressed for the 16.6 MB of binaries). Binaries in it: `livi-core` `44df58eb`,
`livi-helperd` `3b4acb1c`, `livi-gst-host` `d281e2dd`, `openp2000-keys` `8166fe79` (a newer
`livi-gst-host` than the `41fa41d2` in `livi-services-build.md`). Putting them in the image saves the
upload and the overlay RAM on every boot. [built]

## What could not be tested offline

Everything on the unit: the module-group sentinels, `fbcon` unbinding and the fb clear, the FIFO bind
mount of a FIFO onto a regular file and the listener restart (BusyBox ash, the `/proc/<pid>/cmdline`
parse was tried in a BusyBox container), that `pidof p2000-mculisten` exists on the unit's BusyBox
(`livi-612` already uses `pidof`), the `vdec` interrupt name and one interrupt per picture, the UART line
format, `bluetoothctl` in `stop`, the real `livi-core` start, and the whole of `up-612`'s wait (the
`nc` probe, a dead control master). The ssh wrapper and the command strings were run against a mock `ssh`
(all remote strings and both unit-side scripts pass `sh -n` in BusyBox; module-loading, skip and
already-running paths were walked). Remote strings are single-quoted or double-quoted without the
passphrase; no remote string contains it.

## Bluetooth bond persistence (design only, not enabled)

Today the bond lives in the stick root's RAM overlay and is lost at every boot, so the phone must be
paired again (and on the phone the old "OpenP2000" entry should be forgotten first, or it tries a link key
the car no longer has) [read: `docs/KERNEL_612.md`]. What would have to persist:

- `/var/lib/bluetooth/<adapter address>/` (BlueZ: `settings`, `cache/`, and `<phone address>/info`
  holding the link key) [read: BlueZ layout, not looked at on the unit; [unit]: confirm the path after a
  pairing]. The key is valid only for the same adapter address, so first confirm the RTL8761B address is
  stable across boots (`bluetoothctl show`) [inferred; if it changes, BlueZ starts with a new directory
  and the old keys are useless].
- LIVI: `/root/.config/LIVI` holds `config.json` (regenerated at each start; it carries the Wi-Fi
  passphrase, so it must **not** be saved) and possibly pairing/identity files LIVI creates ([unit]:
  `ls -la /newroot/root/.config/LIVI` after a session shows which; nothing else is assumed).

These are link keys: whoever holds them can impersonate the car to the paired phone. So it needs the
owner's approval and is an opt-in:

- Recommended: keep the state on the owner's Mac, as AGENTS.md does for private input. `PERSIST_BONDS=1`
  would make `carplay-612` restore `.local/carplay-state/bluetooth.tar` (ignored by Git, mode 600) into
  `/newroot/var/lib/bluetooth` through encrypted SSH stdin **before** step 4 starts `bluetoothd`, and a new
  explicit `carplay-save-612` would pull the tar back after a pairing. Nothing is written to the stick or
  to NAND, nothing is saved automatically, the key never sits on removable media.
- Alternative: a file on the stick (FAT: no permissions, the stick can be lost) restored by init before
  the services start; rejected unless encrypted, which needs a key on the unit.
- Either way: `p2000-root` tar restore must run with bluetoothd stopped, with ownership root and mode
  0700 on the directories (BlueZ refuses group/other-readable key files? [inferred: it does not check,
  keep 0700 anyway]).

Not implemented; no flag exists.

## Open points

- Whether the vdec interrupt count equals decoded pictures (compare once with LIVI's own counters).
- `carplay-612` leaves `livi-core` running with the helper making Bluetooth discoverable and pairable
  by itself, as in the manual session; `carplay-stop-612` turns both off.
- The kernel side is moving the network sysctls and the key-listener map into init; the steps here repeat
  them harmlessly.
- Soft-reboot to 6.12 repeats everything from scratch: services, config and bond are RAM only.
