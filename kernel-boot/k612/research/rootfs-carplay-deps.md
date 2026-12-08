# Stick root: what LIVI's CarPlay services need at run time

Date 2026-11-22. Offline build work; nothing here touched the unit and nothing is a statement about behaviour
on hardware. Follows `livi-services-build.md` (sections 1, 3.1, 6). Labels: **[R]** read in a file or source,
**[B]** built or run in this session (armhf container under qemu, no real hardware), **[I]** inferred.

## Result

| | before | after |
|---|---|---|
| `p2000-root.sqsh` | 71,995,392 B, sha256 `b8ca0266...ec8d6` | 72,224,768 B (+229,376 B), sha256 `c10242118a751a29ac350f5ecf8cafdb4909e4cbfeaae0df66d10c71440b9cbb` |
| inodes | 10,524 | 10,621 |
| GStreamer plugin files | 37 | 38 (`fbdevsink`) |

Image checks (`check-image.sh`): 131 ok, 0 failed (previous image: all existing checks pass unchanged). [B]

## What was added, why, and what it cost

Sizes: "installed" is the Debian `Installed-Size` of the package [R, apt-cache]; the image total above is the
measured delta (xz-compressed, after the existing trim) [B]. The per-item compressed cost was not measured separately.

| Item | Why | Installed size |
|---|---|---|
| `libgstcontroller-1.0.so.0` kept (`trim.sh` ALWAYS_KEEP) | `livi-gst-host` links it for volume fades; no installed ELF lists it, so the trim removed it [R: `readelf -d`, trim.sh] | ~100 KB (package was already installed) |
| `avahi-daemon`, `avahi-utils` (+ `libavahi-core7`, `libdaemon0`, `libavahi-client3`, `libgdbm6t64`, `adduser`) | Bonjour: helper shells out to `avahi-publish-service` / `avahi-browse` [R: livi-services-build.md 1.4] | ~1.5 MB for the set |
| `/etc/avahi/avahi-daemon.conf` | `wlan0` only, IPv4 + IPv6, D-Bus on, no workstation/HINFO/domain records | 1 KB |
| `/usr/local/bin/sudo` (shim, see below) | core starts the helper with `sudo -n -E` | under 1 KB |
| `rfkill` | the helper runs `rfkill unblock bluetooth`, result ignored [R] | 126 KB |
| `wireless-regdb` | `/lib/firmware/regulatory.db` for core's `regdbdump` use; trivially available | 39 KB |
| `gstreamer1.0-plugins-base-apps` | `gst-device-monitor-1.0`, which core runs for the audio device list [R] | small |
| `fbdevsink` plugin in `GST_KEEP_PLUGINS` | a framebuffer sink for a GStreamer-only test on `/dev/fb0`; only libs already present [R: build.sh] | ~30 KB |
| `/etc/bluetooth/main.conf` | `Class = 0x200418` (the class LIVI's `bluetoothd.rs` writes), never discoverable by default, `AutoEnable=false` | 1 KB |
| `/etc/pipewire/pipewire.conf.d/50-p2000-ark.conf`, `/etc/wireplumber/wireplumber.conf.d/50-p2000.conf` | ALSA nodes for the ARK DAC/ADC and WirePlumber without ALSA/v4l2/libcamera monitors, copied from `audio-port.md` section 6 | 2 KB |
| `/usr/local/sbin/openp2000-services` | ordered, idempotent bring-up without systemd | 5 KB |

Source of the files: `kernel-boot/k612/rootfs/files/`, copied into the image by `build.sh` after the trim.

### sudo: shim chosen over the package

The real `sudo` package is 6.5 MB installed (`Installed-Size` 6524 KB [R]), is setuid root, pulls PAM/audit-style
plumbing and `/etc/sudoers` policy, and would make every command in the image pass through a policy engine whose
only possible answer is "root may do anything". There is no non-root user on the unit. The shim
(`/usr/local/bin/sudo`, a 20-line `sh` script) refuses to run unless `id -u` is 0, drops `-n -E -H -S -b -k -P` and
`--preserve-env`, accepts `-u root`/`-u 0`, refuses every other option and any other user, then `exec`s the command.
Not setuid, no policy, no file to misconfigure. Checked: `sudo -n -E echo`, `sudo -E env` keeps the environment,
`-u root` works, `-u nobody` is refused, no command is refused, and a non-root caller is refused [B].
Limits [I]: real sudo resets `PATH` and checks `secure_path`; the shim keeps the caller's environment (which
`-E` asks for anyway). The helper's `sudo livi-helperd --install-wifi-ap` path is not needed when no AP templates
ship (livi-services-build.md 1.3).

### avahi configuration

Started by hand as `avahi-daemon --no-chroot --no-rlimits -f /etc/avahi/avahi-daemon.conf`, in the foreground,
backgrounded by the helper script, log `/tmp/avahi-daemon.log`. It still drops to the `avahi` user (present in the
image [B]) and needs `/run/avahi-daemon` owned by it, which the script creates. Reasons for the flags [I]: the
default chroot to `/run/avahi-daemon/chroot` needs `/etc/localtime`/`resolv.conf` copies and adds nothing in a chroot
that is already a RAM appliance; the `[rlimits]` section is present but unused (`--no-rlimits`). `-D` is not used
because it logs to syslog and there is no syslog daemon. `host-name=openp2000` is set so avahi does not depend on the
kernel hostname. `enable-wide-area` appears only under `[wide-area]` (an earlier draft had it under `[server]` and
avahi rejected the file: caught by the check, fixed) [B]. Not run against a real `wlan0`: whether the phone resolves
the published AirPlay service is untested [I].

## Start commands

Inside the stick root (`p2000-root openp2000-services start`, or `p2000-root sh` then):

    openp2000-services start      # idempotent; logs in /tmp
    openp2000-services status
    openp2000-services pairable on    # EXPLICIT: powers the adapter, pairable + discoverable (the radio transmits)
    openp2000-services pairable off
    openp2000-services stop

`start` does, in order, each only if not already running [B for the logic, no hardware]:

1. `/run/dbus`, `/etc/machine-id` (`dbus-uuidgen --ensure`), `dbus-daemon --system --fork`
2. `/usr/libexec/bluetooth/bluetoothd -n --noplugin=midi,sap` (log `/tmp/bluetoothd.log`; adapter not powered,
   not discoverable)
3. `avahi-daemon --no-chroot --no-rlimits -f /etc/avahi/avahi-daemon.conf` (log `/tmp/avahi-daemon.log`); it
   announces nothing until something runs `avahi-publish-service`
4. session bus: `dbus-daemon --session --address=unix:path=/run/user/0/bus --fork --nopidfile`
5. `pipewire`, `wireplumber`, `pipewire-pulse` with `XDG_RUNTIME_DIR=/run/user/0`,
   `DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/0/bus`; PulseAudio socket `/run/user/0/pulse/native`

PIDs are kept in `/run/openp2000-services/*.pid` (tmpfs, cleared per boot). LIVI itself is not started.
A component that dies right after start is reported ("exited right after start, see <log>") and not left in the
pid files. `pairable` refuses a missing/invalid argument first and then needs a running bluetoothd.
The LIVI helper also runs `rfkill unblock bluetooth` and sets Powered/Discoverable/Pairable over D-Bus on its own
once it starts [R]; `pairable on` is for manual pairing tests without it.

## Checks added (`check-image.sh` / `check-inside.sh`)

- Every `NEEDED` entry from `readelf -d` of `livi-core`, `livi-helperd`, `livi-gst-host` in
  `.local/mrlivi-build/artifacts/openp2000-app/` (19 entries; looked up in the main checkout when run from a
  worktree, or set `OPENP2000_BINS`) exists in the image; skipped if the binaries are absent. [B, passes]
- `libgstcontroller-1.0.so.0`, `fbdevsink`, `gst-device-monitor-1.0`, avahi/rfkill tools, `avahi` and `messagebus`
  users, D-Bus policy files for avahi and BlueZ, the config files and their key settings, `regulatory.db`,
  the sudo shim behaviour (6 cases), script syntax. [B]
- Smoke start/stop of `openp2000-services` in the armhf container: with no Bluetooth adapter bluetoothd exits
  ("Failed to access management interface", expected and not a failure), and the ARK ALSA nodes are moved aside so
  the PipeWire trio can run without a sound card (`pactl info` then answers through `pipewire-pulse`, default sink
  `auto_null`). Idempotence (a second `start` leaves every running component alone), `pairable` argument check
  and `stop` are asserted. The ARK node configuration itself was parsed by PipeWire (it reached the ALSA open and
  failed on the missing device, as expected in a container) but is not exercised against the real card. [B]

## Skipped (and why)

- `iw`, `hostapd`, `hostapd_cli`, `dnsmasq`: only for LIVI's own AP; the initramfs hostapd + udhcpd AP stays the
  only one (livi-services-build.md 1.3).
- A real `sudo`, `systemctl` workarounds (bluetoothd restart, AP unit): not needed; see above.
- `libnss-mdns` (`.local` resolution for the unit itself): LIVI publishes, it does not resolve names [I].
- `rtkit`: PipeWire warns "RTKit error ... ServiceUnknown" and runs without it; root may use SCHED_FIFO
  (audio-port.md 6).

## Still missing on the stick-root side for CarPlay

- Kernel: `CONFIG_IPV6` (core's dual-stack AirPlay listener and the phone's link-local session address) and
  preferably `CONFIG_IP_MULTICAST` for avahi: not the stick root's job, but nothing here works without them [R].
- The three binaries are not in the image (they are copied to the stick separately); `config.json` (including
  `wifiPassword`, equal to the hostapd PSK) is owner-provided and not written here [R].
- Starting avahi under multicast on the live AP, bluetoothd with a real adapter, and the helper's use of the
  `sudo` shim are untested on hardware [I].
- Display path: the real LIVI UI has no framebuffer platform; only the GStreamer `fbdevsink`/`kmssink` test path
  exists (livi-services-build.md 5).
- The bluetoothd/avahi/PipeWire memory footprint on 180 MiB RAM with a 48 MiB overlay is not measured [I].
