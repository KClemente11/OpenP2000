# LIVI services on the 6.12 unit: runtime map, dependencies, cross-build, bring-up

Date 2026-11-22. Offline work only: nothing here touched the unit. Fork:
`.local/mrlivi`, branch `codex/mrlivi-p2000` at `ac11a714` (clean). Code paths are
relative to the fork's `native/crates/` unless stated.

Labels on every claim:

- **[R]** read in the named source or file.
- **[B]** done in this session by building or by inspecting a built artifact.
- **[I]** inferred; only the unit (or a phone) can settle it.

Nothing in this file is a statement about behaviour on hardware.

## 0. Summary

| Question | Answer |
| --- | --- |
| Which processes make a running LIVI on Linux? | `livi-core` (session brain, CarPlay/AirPlay stack, HTTP/state server), `livi-helperd` (root: BlueZ, iAP2, MFi, Bonjour, Wi-Fi AP), `livi-gst-host` (GStreamer video and audio), optionally `livi-compositor` (Wayland, needs EGL) and the UI `LIVI` (winit/Wayland/femtovg) [R]. `livid`, `livi-mdns`, `livi-wifid`, `livi-btd`, `livi-accessoryd` are LIVI Link dongle firmware, not used on a Linux host [R]. |
| Did the real application build for the unit? | Yes for the three service binaries (`livi-core` with `p2000`, `livi-helperd`, `livi-gst-host`), dynamically linked against the stick root's own armhf libraries [B]. Core and helper resolve every NEEDED library from the stick root; gst-host lacks only `libgstcontroller-1.0.so.0` (section 4). The real UI was not built (Wayland/GL only). |
| Hard kernel blocker | `CONFIG_IPV6` is explicitly disabled in `inner.sh` [R]. `livi-core` opens its CarPlay listener as an AF_INET6 dual-stack socket and the helper sends the phone the AP's fe80 address; with no IPv6 the listener fails and no session is offered [R+I]. |
| Hard stick-root blockers | No `avahi-daemon`/`avahi-utils` (Bonjour is done by shelling out to `avahi-publish-service`), no `sudo` (core always starts the helper with `sudo -n -E`), and `libgstcontroller-1.0.so.0` was deleted by the image trim although `livi-gst-host` needs it [R][B]. |
| Display/input | The real `LIVI` UI cannot run on `/dev/fb0` today: it has no non-winit path. The simulator example has the framebuffer platform but fakes the model and does not talk to core [R]. A headless first session is possible (core starts with the projection in front by default) [R+I]. |

## 1. Runtime map

### 1.1 Processes and who starts whom [R]

| Process | Started by | How it is found | Privilege |
| --- | --- | --- | --- |
| `livi-core` | the operator (on Linux the UI never spawns core; that is macOS only, `livi-ui/src/core_process.rs:20-66`, `livi-ui/src/main.rs:308-329`) | - | user (root on the unit) |
| `livi-helperd` | core, `HelperSupervisor` with `use_sudo: cfg!(target_os = "linux")` (`livi-core/src/services.rs:156`); command `sudo -n -E <bin>` (`livi-core/src/helper.rs:228-229`); stale copies killed with `sudo -n pkill -f` (`helper.rs:182-183`) | `$LIVI_HELPER_BIN`, else `$LIVI_RESOURCES/driver/livi-helperd`, else `<repo>/out/bin/livi-helperd` (`livi-core/src/resources.rs:47-98`) | root |
| `livi-gst-host` | core, lazily, `GstHost::new(runtime/gst.sock)` (`services.rs:178`); env adds `GST_GL_WINDOW=surfaceless`, `GST_GL_PLATFORM=egl`, `LD_PRELOAD=$LIVI_GST_PRELOAD` (`services.rs:96-117`) | `$LIVI_GST_HOST_BIN`, else `$LIVI_RESOURCES/gst-host/livi-gst-host` | user |
| `livi-compositor` | core on Linux (`services.rs:161-174`); "running without the compositor" when it is missing or `LIVI_NO_COMPOSITOR=1` | `$LIVI_COMPOSITOR_BIN` | user; needs DRM+EGL (smithay), not usable here |
| UI | core, `UiSupervisor` (`livi-core/src/ui.rs`), command `$LIVI_UI_CMD` (shell) or the layout default; `LIVI_NO_UI=1` disables it (`resources.rs:59-64`); "running without a UI" (`services.rs:186-188`) | - | user |

Core paths [R] (`livi-core/src/paths.rs`, `livi-core-proto/src/runtime.rs`): `HOME` is mandatory;
config `$XDG_CONFIG_HOME|$HOME/.config/LIVI/config.json`; runtime dir `$XDG_RUNTIME_DIR/livi` or
`/tmp/livi-<uid>` (holds `core.sock`, `core.lock`, `compositor.ctrl`, `gst.sock`); `LIVI_CORE_SOCKET`
overrides the socket. The helper reads the same `config.json`, located from `SUDO_USER`/`USER`/`HOME`
(`livi-helperd/src/linux_main.rs:32-42`); as root with `HOME=/root` both agree. **JSON keys in
`config.json` win over the `LIVI_*` environment variables** in the helper (`linux_main.rs:51-80`), and core
writes every key, defaults included (`livi-core/src/config_file.rs`), so configure through `config.json`.

Helper sockets, all mode 0666 under `/tmp` [R]: `/tmp/cp-bt.sock` (CarPlay iAP2 bridge to core,
`livi-runtime/src/livi_sock.rs:25`), `/tmp/aa-bt.sock`, `/tmp/livi-shared.sock`, `/tmp/aa-sco.mic`.

### 1.2 Bluetooth [R]

- BlueZ over D-Bus (zbus, **system bus**, `livi-runtime/src/bt.rs:296`). No own host stack on Linux
  (`livi-bt-host` is a macOS-only dependency of the helper, `livi-helperd/Cargo.toml`).
- Order in `bt::start` (`bt.rs:289-345`): export `org.bluez.Agent1` (auto-accept), `ProfileManager1.RegisterProfile`,
  `AgentManager1.RegisterAgent("KeyboardDisplay")` + `RequestDefaultAgent` (`bt.rs:312`), wait up to 20 s for
  `/org/bluez/<adapter>` (`bt.rs:36`), set `Alias`, `DiscoverableTimeout=0`, run `rfkill unblock bluetooth`
  (`bt.rs:337`), `Powered`, `Discoverable`, `Pairable`.
- Profiles: iAP2 server UUID `00000000-deca-fade-deca-deafdecacaff` on RFCOMM channel 3, iAP2 client UUID `...cafe`,
  CarPlay service `ec884348-cd41-40a2-9727-575d50bf1fd3` on channel 4 (`bt.rs:31-34`, SDP records `:40-72`). Wireless
  Android Auto adds channel 8, a BLE advertisement (`LEAdvertisingManager1`), HFP-HF (SCO sockets) and MPRIS.
- The CarPlay profile is registered only if `LIVI_CP_WIRELESS=1`, which core derives from `wirelessCpEnabled`
  (`linux_main.rs:424-427`, `livi-core/src/helper.rs:96-100`); **`wirelessCpEnabled` defaults to false**
  (`livi-core-proto/src/config.rs:438`) and the p2000 profile does not change it.
- bluetoothd handling (`livi-runtime/src/bluetoothd.rs`): writes `Class = 0x200418` into `/etc/bluetooth/main.conf`
  (`:5`, `:77`), a systemd drop-in with `--noplugin=midi[,sap]` (`:159-170`), then `systemctl daemon-reload` and
  `systemctl restart bluetooth` (`:249`). In the stick root nothing runs systemd as PID 1, so this restart cannot
  happen [I]: bluetoothd must be started by hand, already with that class and `--noplugin`.
- Pairing is phone-initiated classic pairing to a discoverable adapter; then iAP2 runs over the RFCOMM fd [R].

### 1.3 Wi-Fi AP [R]

- Core wants its own AP whenever `wirelessCpEnabled` is on (`livi-core/src/wifi_ap.rs:28-31`): it renders
  `livi-wifi-ap.service.template` and a sudoers template from the resources directory, installs them with
  `sudo livi-helperd --install-wifi-ap` and runs `systemctl start livi-wifi-ap.service`; that unit runs hostapd +
  dnsmasq (`livi-runtime/src/wifi_ap.rs`). If the templates are absent, `render` logs and returns
  (`livi-core/src/wifi_ap.rs:63-72`): **ship no templates on the unit**, so the initramfs's existing hostapd +
  udhcpd AP (`kernel-boot/k612/initramfs/init:72-93`) stays the only one.
- The CarPlay bring-up does not need LIVI's own AP: `wait_for_ap` (`livi-runtime/src/bringup.rs:375-405`) polls the
  live SSID and channel over nl80211 generic netlink (`livi-wifi/src/lib.rs`) for up to 30 s. The **passphrase sent
  to the phone is always `wifiPassword` from config** (default `"12345678"`, `config.rs:439`), so it must equal the
  unit's hostapd PSK (owner-provided; not written here).
- Interface `wifiInterface`, default `wlan0` (`config.rs:441`).
- Sent to the phone over iAP2: identification with a `WirelessCarPlayTransportComponent` (`livi-runtime/src/ident.rs:186-196`);
  `AccessoryWiFiConfigurationInformation {ssid, passphrase, security, channel}` on request 0x5702; on
  `CarPlayAvailability` 0x4300, `CarPlayStartSession` with the AP's **IPv6 link-local** address and the AirPlay port
  (`bringup.rs:311-337`, `:555-577`). The address comes from `ip -6 -o addr show dev <if> scope link`
  (`livi-runtime/src/net.rs:54-63`); with none, the session start is not sent ("no link-local on ...", `bringup.rs:617-618`).

### 1.4 Discovery, ports [R]

- Bonjour: no built-in responder on a Linux host. The helper runs `avahi-publish-service <name> _airplay._tcp <port>
  deviceid=... features=... pk=...` and `avahi-browse -r -p -k _carplay-ctrl._tcp` (`livi-runtime/src/bonjour.rs:20-21`,
  `:131`, `:241`). Needs `avahi-daemon` on the system bus and on the AP interface.
- Ports: the AirPlay control listener is `Socket::new(Domain::IPV6)`, `set_only_v6(false)`, bound to `[::]:0`
  (ephemeral) (`livi-cp/src/net.rs:11-23`), opened at core start (`livi-core/src/services.rs:282-293`). Event, timing,
  keep-alive and media sockets are ephemeral too (`udp_socket()` is the same IPv6 dual-stack helper). No fixed 7000.
- TLS/crypto in `livi-cp` uses the system OpenSSL (`livi-cp/Cargo.toml:18-19`; vendored only on macOS).

### 1.5 MFi [R]

- `iap2-mfi` opens `/dev/i2c-<bus>` (`iap2-mfi/src/linux.rs:113`) and probes 7-bit addresses 0x10 then 0x11
  (`iap2-mfi/src/lib.rs:24`, `linux.rs:138`). Bus from `carPlayMfiI2cBus`, **default 2** (`config.rs:448`); power GPIO
  `carPlayMfiPowerGpio`, default -1 = none (`config.rs:449`), otherwise a GPIO v2 line on `/dev/gpiochip0`.
- On this unit: `"carPlayMfiI2cBus": 0` and keep the GPIO at -1 (the reset line gpio95 is held high by the DT hog,
  `bt-mfi-integration.md` section 7). The chip at 0x11 is in the probe list.
- Imported certificate/identity files under `~/.config/LIVI/mfi/` take priority over the chip (feature `files`).

### 1.6 Video, audio, input [R]

- Video is decoded in `livi-gst-host`: `create_plane` -> `Player::new` (`livi-gst-host/src/gst.rs:122-125`,
  `livi-video-player/src/lib.rs:315-358`). Pipeline (`livi-video/src/codec.rs:165-179`): `appsrc ! h264parse ! queue !
  <decoder> name=dec ! queue leaky ! <sink>`. First H.264 candidate on Linux is `v4l2slh264dec` (`codec.rs:82`), counted
  as hardware; no `videoconvert` is inserted for it (`codec.rs:387`). Sink from `sink_chain` (`codec.rs:126-139`):
  `$LIVI_GST_SINK` verbatim, else `waylandsink`, named `sink`.
- Audio in `livi-gst-host`: `... ! audioconvert ! volume ! audioresample ! pulsesink` (`livi-audio/src/player.rs:47-82`),
  mic `pulsesrc` (`livi-audio/src/uplink.rs`). PulseAudio protocol only: PipeWire's `pipewire-pulse` socket fits.
  Core also runs `pactl` and `gst-device-monitor-1.0` (`livi-core/src/system_volume/pactl.rs`, `audio_devices.rs:182`).
  Volume fades use `gstreamer-controller` (`livi-audio/src/player.rs:12-13`, `:154-156`).
- Keys: the UI sends `ToCore::Input { Input::Key { code, down } }` over `core.sock` (`livi-ui/src/keys_ui.rs:408-413`);
  core routes it to the active CarPlay session's knob HID (`livi-core/src/projection/input.rs:18-26`, `:98`).
- Projection in front: default `startPage` is `"/"` (`config.rs:531`), which makes the main screen want the projection
  from start (`livi-core/src/projection.rs:363-373`); it becomes front when a session has video (`projection/screens.rs:8-22`).
  So a core with no UI should still put CarPlay video into the GStreamer sink [I].
- p2000 feature: only changes defaults (`livi-core/src/config_file.rs:11-22`, `livi-core-proto/src/config.rs:578-591`):
  no nav tile, dashboards off, 1280x480 at 30 fps, no HLS, H.264 only, knob primary input.

## 2. Configuration for a first wireless session (proposed, [I])

`/root/.config/LIVI/config.json` (keys from `livi-core-proto/src/config.rs`; everything else from the p2000 profile):

```json
{
  "wirelessCpEnabled": true,
  "wirelessAaEnabled": false,
  "wifiInterface": "wlan0",
  "wifiPassword": "<the unit's hostapd PSK, entered on the unit by the owner>",
  "carPlayMfiI2cBus": 0,
  "carPlayMfiPowerGpio": -1,
  "btAdapter": "hci0"
}
```

Environment for core: `HOME=/root`, `XDG_RUNTIME_DIR=/run/user/0` (shared with PipeWire so `pulsesink` finds the
socket), `LIVI_HELPER_BIN`, `LIVI_GST_HOST_BIN`, `LIVI_NO_COMPOSITOR=1`, `LIVI_NO_UI=1` (first session) or
`LIVI_UI_CMD`, `LIVI_GST_SINK` (see section 5), `LIVI_AA_WIRELESS=0`, `LIVI_CP_WIRED=0`, `LIVI_AA_USB=0`.
Do not set `LIVI_RESOURCES` to a directory with the Linux templates (section 1.3).

## 3. Dependency table

Stick root: `kernel-boot/build/k612/rootfs/p2000-root.sqsh` (sha256 in `p2000-root.sqsh.sha256`), file list read from
the extracted image in this session [B]; package versions from `packages.txt` [R]. Note that `packages.txt` lists
packages whose files `trim.sh` may have deleted, so presence below is by file. Kernel: `kernel-boot/build/k612/config`,
assembled by `inner.sh` [R].

### 3.1 Stick root

| Dependency | Needed by | State |
| --- | --- | --- |
| glibc 2.41 (`libc6 2.41-12+deb13u4`) | all three binaries | present |
| `libssl.so.3`, `libcrypto.so.3` (OpenSSL 3.5.9) | core (`livi-cp`) | present |
| `libgstreamer-1.0`, `-base`, `-app`, `-audio`, `-video`, `-pbutils` 1.26.2, GLib 2.84.4 | gst-host | present |
| **`libgstcontroller-1.0.so.0`** | gst-host (volume fades) | **missing** (package installed, file trimmed) |
| GStreamer plugins `coreelements app videoparsersbad v4l2codecs audioconvert audioresample volume pulseaudio opus rtp rtpmanager audioparsers faad` | gst-host pipelines | present |
| GStreamer plugin for a framebuffer sink (`fbdevsink`, in `fbdevsink`) | gst-host without Wayland | **missing** (not in `GST_KEEP_PLUGINS`); `kms` is kept but there is no DRM device |
| `gst-device-monitor-1.0` | core audio device list | missing (non-fatal [I]) |
| `bluetoothd` 5.82 (`/usr/libexec/bluetooth/bluetoothd`), `btmgmt`, `bluetoothctl` | helper via D-Bus | present, never started |
| system `dbus-daemon` | BlueZ, avahi, helper | present (only a session bus was started so far) |
| **`avahi-daemon`, `avahi-publish-service`, `avahi-browse`** | Bonjour | **missing** (only `libavahi-client/common` libraries) |
| **`sudo`** | core -> helper (`sudo -n -E`) | **missing**; a root-only shim that drops `-n -E` would do [I] |
| `rfkill` binary | helper (`rfkill unblock bluetooth`, return ignored) | missing (non-fatal [I]; `/dev/rfkill` path via `CONFIG_RFKILL=y`) |
| `ip` (iproute2 6.15), `pkill`/`pgrep`, `sysctl` (procps), `busctl`, `bash`, `date`, `pactl`, `i2cget` | helper/core | present |
| `iw`, `hostapd`, `hostapd_cli`, `dnsmasq` | LIVI's own AP only | missing; not needed with the initramfs AP |
| `systemctl` / systemd as PID 1 | bluetoothd restart, AP unit | binary present, systemd not running: those steps fail [I] |
| PipeWire 1.4.2 + `pipewire-pulse` + WirePlumber | `pulsesink`/`pulsesrc`, `pactl` | present (started by hand before) |
| `regulatory.db` | `regdbdump` in core's Wi-Fi options | missing in the chroot (in the initramfs); non-fatal [I] |
| fontconfig, `fc-list` | core font list | present |
| `/etc/bluetooth/main.conf` | class edit | present |

### 3.2 Kernel (`kernel-boot/build/k612/config`)

| Feature | Needed by | State |
| --- | --- | --- |
| **`CONFIG_IPV6`** | AirPlay listener (AF_INET6), fe80 for the phone, mDNS over IPv6 | **missing** (`--disable IPV6` in `inner.sh`) |
| **`CONFIG_IP_MULTICAST`** | mDNS on IPv4 (avahi joins 224.0.0.251) | **missing**; whether avahi works IPv6-only for CarPlay is unknown [I] |
| `CONFIG_INET`, `UNIX`, `PACKET` | sockets | present |
| `BT=m`, `BT_BREDR`, `BT_LE`, `BT_RFCOMM=m` (L2CAP and SCO are in `bluetooth.ko`) | BlueZ, iAP2 over RFCOMM | present as modules (`modules/bt`) |
| `CRYPTO_USER_API_HASH`, `_SKCIPHER` (=m) | bluetoothd AF_ALG | present as config, **modules not copied** to `/out/modules/bt` (`inner.sh` copies only the ten in `load-order.txt`) |
| `RFKILL=y` | `/dev/rfkill` | present |
| nl80211 generic netlink (`CFG80211=y`) | live SSID/channel | present |
| `I2C=y`, `I2C_CHARDEV=m`, `I2C_DESIGNWARE_*=m` | MFi | present as modules (`modules/i2c`) |
| `GPIO_CDEV=y` | MFi power GPIO (unused, -1) | present |
| `EPOLL`, `EVENTFD`, `SIGNALFD`, `TIMERFD`, `FUTEX`, `SHMEM`, `MEMFD_CREATE`, `INOTIFY_USER`, `FILE_LOCKING`, `TMPFS` | tokio, GLib, PipeWire, flock of `core.lock` | present |
| `TUN`, uinput, `INPUT_EVDEV` | wired/dongle paths only; no uinput use found | missing, not needed for wireless [R] |
| `NETFILTER` | none (no firewall means nothing to open) | missing, fine |
| `VIDEO_HANTRO=m`, `FB_ARK1668LCD=y` | decode, display | present |
| `DMABUF_HEAPS` | not needed by LIVI itself | missing; matters only to the zero-copy path |

## 4. Cross-build

### 4.1 Result [B]

`build.sh app` (new mode, appendix A) builds `livi-core --features livi-core/p2000`, `livi-helperd` and
`livi-gst-host` for `armv7-unknown-linux-gnueabihf`, profile `embedded` (opt 3, LTO, stripped, panic=abort),
`-C target-cpu=cortex-a5`, offline, `--network none`, in `mrlivi-builder:0.1` with toolchain `beta-2026-10-18`.
All 330 crates of the three dependency trees were already in the offline cargo cache (checked against `Cargo.lock`).
Build succeeded; artifacts in `.local/mrlivi-build/artifacts/openp2000-app/`:

| File | Bytes | sha256 |
| --- | --- | --- |
| `livi-core` | 9,335,284 | `44df58eb840f77938665d8147434cd8f15353061e48bedcaf2e3491058ee7ef4` |
| `livi-helperd` | 5,861,656 | `3b4acb1cef2ab253060d38c3bdffdd09d8fd34de914e140c4bb2019ff105fe77` |
| `livi-gst-host` | 920,896 | `41fa41d26ce4811ae379dc5a03f52a039bdf70b979230f59f458c0203f346481` |

ELF attributes (all three): interpreter `/lib/ld-linux-armhf.so.3`, `Tag_CPU_name 7-A`, `Tag_FP_arch VFPv4`,
`Tag_Advanced_SIMD_arch NEONv1 with Fused-MAC`, `Tag_ABI_VFP_args VFP registers` (hard-float). Highest glibc symbol
version needed: `GLIBC_2.39` (core, helper), `GLIBC_2.34` (gst-host); the stick root has 2.41.

`readelf -d` NEEDED, checked against the stick root's `/usr/lib/arm-linux-gnueabihf`:

| Binary | NEEDED | Stick root |
| --- | --- | --- |
| `livi-core` | `libssl.so.3 libcrypto.so.3 libgcc_s.so.1 libm.so.6 libc.so.6` | all present |
| `livi-helperd` | `libgcc_s.so.1 libm.so.6 libc.so.6` | all present (zbus is pure Rust; no libdbus) |
| `livi-gst-host` | `libglib-2.0.so.0 libgstcontroller-1.0.so.0 libgstreamer-1.0.so.0 libgobject-2.0.so.0 libgstaudio-1.0.so.0 libgstbase-1.0.so.0 libgstapp-1.0.so.0 libgio-2.0.so.0 libgcc_s.so.1 libm.so.6 libc.so.6` | all present **except `libgstcontroller-1.0.so.0`** |

Execution under `qemu-arm-static -cpu cortex-a7` through the stick root's own loader and libraries (host, not unit) [B]:
`ld.so --list livi-core` resolves every library; `livi-core --bogus` and `livi-helperd --help` run and print their
argument errors; `livi-gst-host --probe` fails at load with `libgstcontroller-1.0.so.0: cannot open shared object
file`. With the link stub placed temporarily on the library path (only to see GStreamer start, not a fix), the probe
initialises GStreamer from the stick root's plugin directory and prints all codecs `false` (no media device on the
host, expected).

### 4.2 Linkage choice

Dynamic glibc linkage against the stick root's own libraries, because `livi-gst-host` must load the same GStreamer
1.26 plugins (`v4l2codecs`, `pulseaudio`, `opus`, `faad`) the root already has, and a static or musl process cannot
`dlopen` glibc plugins (`platform/p2000/README.md` makes the same point for the vendor libraries). Core and helper
could be static, but the only extra library is OpenSSL, which the root has.

How the sysroot is made (`platform/p2000/app-sysroot.sh`, appendix A): libraries from the stick root image (extracted
with `unsquashfs` from `p2000-k419:0.3`, keyed by the image's sha256 `b8ca0266...ec8d6`), unversioned link names, the
builder's arm64 `.pc` files of the same Debian versions with the triplet changed, and the arm64 OpenSSL headers with
`configuration.h` set to the 32-bit word size (used only by `openssl-sys`'s preprocessor probe). Linker: the builder's
`arm-linux-gnueabihf-gcc` 14.2 with its glibc 2.41 cross libc (same release as the stick root), plus
`-rpath-link` into the sysroot.

**Workaround to remove:** the sysroot holds a link-only stub `libgstcontroller-1.0.so` (soname `.so.0`, the arm64
library's exported function names, empty bodies), recorded in `.local/mrlivi-build/sysroot/STUBS`. It is never
copied to the unit. The real fix is in `kernel-boot/k612/rootfs/build.sh`/`trim.sh`: keep
`libgstcontroller-1.0.so.0` (package `libgstreamer1.0-0`, already installed) when trimming, e.g. by installing the
LIVI binaries before the library analysis or a keep-list. Once the rebuilt root has it, `app-sysroot.sh` links
against the real file automatically.

### 4.3 Not built, and why

- `LIVI` (the real UI): `required-features = ["desktop"]` pulls winit, Wayland and femtovg (GL); no fbdev path exists
  (section 5). Building it would need libwayland/xkbcommon/EGL link names and would still not run on `/dev/fb0`.
- `livi-compositor`: smithay DRM/EGL/libinput/libseat; no DRM device and `libinput`/`libseat` are not in the root.
- Tests: `cargo test` for `livi-core`/`livi-cp` were not run for armv7 (host-architecture tests are a separate step).

## 5. Display and input glue gaps

### 5.1 What the simulator example does that the real app does not [R]

| Concern | Simulator example (`livi-ui/examples/openp2000_simulator.rs`) | Real `LIVI` (`livi-ui/src/main.rs`) |
| --- | --- | --- |
| Platform | own `FramebufferPlatform` + `MinimalSoftwareWindow` (`:134-142`, `:1324-1329`), hand-driven `draw_if_needed` (`:994-1075`) | winit + Wayland + femtovg, `required-features = ["desktop"]` (`livi-ui/Cargo.toml`) |
| Framebuffer | `LinuxFramebuffer` (`:1496-1757`): two read-only ioctls, `pwrite` per dirty row, 32 bpp fast path writes alpha 0xFF (`:1667-1692`) because the ARK OSD blends per-pixel alpha | none |
| Input | JSON lines on stdin (`:1420-1485`), names mapped in `key_text()` (`:947-958`) | winit `KeyboardInput` only (`livi-ui/src/keys_ui.rs:495-533`); `cursor_ui.rs`, `touch_ui.rs`, `secondary.rs` also use winit |
| Core | none; model faked (`:557`, `:1338-1351`) | `livi-core-client` over `core.sock` (`main.rs:308-329`, `:497`) |

### 5.2 What is needed (not implemented here)

1. **Framebuffer UI as a core client.** A new feature (e.g. `fbdev`, without `desktop`) in `livi-ui` that gates
   `keys_ui`/`cursor_ui`/`touch_ui`/`secondary` and moves the example's `FramebufferPlatform`/`LinuxFramebuffer` and
   render loop into a shared module, driven by a real event loop (`slint::platform::update_timers_and_animations`
   plus a poll on the key source and the core socket). Slint's `backend-linuxkms` needs DRM, so it does not fit a
   bare `fbdev` [I]. This is upstream-shaped work in `livi-ui`, behind a feature, not a few lines.
2. **Keys.** The FIFO is `/run/p2000-keys`, JSON lines from `p2000-mculisten` (`kernel-boot/k612/initramfs/init:137-150`).
   The chroot mounts its own tmpfs on `/run` (`init:131`), so the FIFO is **not visible inside `/newroot`** unless it
   is bind-mounted (or created under `/newroot/run`) [R]. Key names `Left/Right/Up/Down/Enter/Back` must be mapped to
   the web codes `decide()` expects (`ArrowLeft`, `Enter`, `Escape`, ...), as `key_code()` does in the example (`:925-945`),
   then sent as `ToCore::Input { Input::Key }`. For a headless first session, a small client (a few dozen lines on
   `livi-core-client`, under `platform/p2000/`) could forward FIFO keys to core without any UI [I].
3. **Video sink.** No Wayland, so `waylandsink` cannot work. Plug-in points, in order:
   - `LIVI_GST_SINK` (read at `livi-video-player/src/lib.rs:396`, used by `sink_chain`, `livi-video/src/codec.rs:126-139`):
     any element description, which must keep `name=sink` (the player looks it up at `lib.rs:354-358`). `fakesink` proves
     decode with no display; `appsink name=sink` is where the zero-copy path attaches.
   - The appsink's `new-sample` handler belongs in `livi-video-player`'s `Player::new` (`lib.rs:315-358`), right after the
     pipeline is parsed and `sink` is fetched, in the `livi-gst-host` process, behind a cfg/feature gate; it would pull
     each sample's dmabuf fd (`gst_allocators` dmabuf memory from `v4l2slh264dec`'s capture queue) and call the LCD driver
     ioctl. Caps between `dec` and the sink are NV12 from the Hantro G1 [I]; no `videoconvert` is inserted for
     `v4l2slh264dec` (`codec.rs:141-160`).
   - The UI is a separate fbdev layer; video must go to the other LCD layer, or UI pixels where video shows must be fully
     transparent. The example forces alpha 0xFF everywhere (`:1667-1692`), so a CarPlay page needs a transparent hole [I].
   - `url_player.rs:206-219` (HLS/URL playback) reads the same variable; HLS is off in the p2000 profile.

## 6. On-unit bring-up, cheapest first

None of this has been run. **[STATE]** = changes unit state (needs the usual go-ahead); **[OWNER]** = pairs a phone,
transmits or puts credentials on the unit, needs the owner's explicit approval. Everything runs inside `p2000-root`
unless noted.

Prerequisites off the unit (none touches it): a kernel with `CONFIG_IPV6` (module is enough) and preferably
`CONFIG_IP_MULTICAST`, plus the AF_ALG modules; a stick root rebuilt with `avahi-daemon avahi-utils`, `libgstcontroller`
kept (trim keep-list), the `fbdevsink` plugin if a GStreamer framebuffer test is wanted, and either `sudo` or a root-only
`sudo` shim; the three binaries from section 4 copied to the stick.

1. Read-only: `ldd` on the three binaries inside the chroot; every NEEDED library resolves (section 4 lists them).
2. Read-only: `livi-gst-host --probe` prints `h264.hw=true` with `v4l2slh264dec` (needs the hantro modules loaded first: **[STATE]**, the existing media module group).
3. **[STATE]** `ip -6 addr show dev wlan0` shows a `fe80::` address after loading `ipv6.ko` (if modular) and setting
   `disable_ipv6=0`.
4. **[STATE]** Start the system bus: `dbus-daemon --system --fork` (needs `/run/dbus`).
5. **[STATE]** Load the bt module group, then `bluetoothd -n --noplugin=midi,sap` with `Class = 0x200418` in
   `/etc/bluetooth/main.conf` (overlay, RAM only). Read-only check: `btmgmt info`. Powering the adapter on is
   **[STATE]**; making it discoverable is **[OWNER]** (radio transmits).
6. **[STATE]** Load the i2c module group; read-only `i2cget -y 0 0x11 0x00 b` (bus traffic, no chip-state write).
7. **[STATE]** Start `avahi-daemon` (multicast traffic on the AP: **[OWNER]**).
8. **[STATE]** PipeWire, WirePlumber, `pipewire-pulse` as before, with `XDG_RUNTIME_DIR=/run/user/0`.
9. **[OWNER]** Owner writes `config.json` (section 2) including `wifiPassword` on the unit; never in this repository.
10. **[STATE][OWNER]** Start `livi-core` with the section 2 environment, `LIVI_GST_SINK=fakesink`, `LIVI_NO_UI=1`.
    Expected log lines [R]: `[core] CarPlay listening on :<port> (dual-stack)`, `[core] running without the compositor`,
    `[core] running without a UI`, `[helperd] starting BlueZ profile on hci0 (wireless CarPlay on, ...)`.
11. **[OWNER]** Pair the iPhone from its Bluetooth settings; watch for iAP2 identification, the MFi challenge,
    `[cp] access point up: <ssid> on channel <n>`, the phone joining `wlan0` (udhcpd lease), avahi publication, the
    AirPlay connection to the port, `SETUP` and `[gst_video] ... decoder=v4l2slh264dec (hw)`.
12. **[STATE]** Repeat with a display sink (the zero-copy appsink when ready), then with a framebuffer UI client.

## 7. What is most likely to fail first (ranked, [I] unless marked)

1. **No IPv6** in the kernel [R]: core cannot open its listener; nothing is announced; no session.
2. **No avahi** in the stick root [R]: the phone gets `CarPlayStartSession` but cannot resolve the `_airplay._tcp`
   service; `avahi-publish-service` spawn errors.
3. **`sudo -n -E`** absent [R]: the helper never starts, so no Bluetooth, no iAP2, no MFi.
4. **`libgstcontroller-1.0.so.0`** missing [B]: `livi-gst-host` fails to start (dynamic loader), so no probe, no video, no audio.
5. bluetoothd configuration without systemd: wrong class or MIDI/SAP plugins active if started by hand without them;
   the helper's `systemctl restart` fails silently.
6. Memory: core + helper + gst-host + PipeWire trio + bluetoothd + avahi + dbus on 180 MiB with a 48 MiB RAM overlay;
   PipeWire alone was ~23 MB resident [R: `docs/KERNEL_612.md`].
7. `wifiPassword` not equal to the hostapd PSK: phone fails to join after pairing.
8. MFi: bus 0 / 0x11 found, but the coprocessor protocol version or timing (100 kHz, chip reset state) [I].
9. First real use of `imx.c` on the BT UART at 1.5 Mbaud under iAP2 load (`bt-mfi-integration.md` section 11).
10. Video: `v4l2slh264dec` output to a non-Wayland sink, and the CarPlay stream's P-frame errors already seen with mainline
    Hantro (`hantro-mainline-pframe-errors.md`).

## 8. Not determined

- Whether core and helper start cleanly with no systemd, no session bus, no `/etc/sudoers` (only read, not run).
- Whether avahi on an IPv6-only link (no `IP_MULTICAST`) is enough for an iPhone.
- Whether the iPhone accepts the knob-only display declaration (see `livi-p2000-carplay-profile.md`).
- The exact caps and memory type `v4l2slh264dec` offers an `appsink` on this kernel.
- Runtime behaviour of the binaries beyond argument parsing and the GStreamer probe under qemu-arm on the host
  (section 4.1): nothing about Bluetooth, sockets, D-Bus or the session was exercised.

## Appendix A: fork change (`platform/p2000/`, not applied to the fork)

A session guard refused writes to `.local/mrlivi` from this worktree, so the change was made and built in a
scratch clone of the fork at `ac11a714` (`OPENP2000_SOURCE` = the clone; the cargo/rustup cache, `target/` and
`artifacts/` are the usual `.local/mrlivi-build`). Apply with `git apply` in `.local/mrlivi`. Build:
`OPENP2000_STICK_ROOT=<.../kernel-boot/build/k612/rootfs/p2000-root.sqsh> sh platform/p2000/build.sh app`.

```diff
diff --git a/platform/p2000/app-sysroot.sh b/platform/p2000/app-sysroot.sh
new file mode 100644
--- /dev/null
+++ b/platform/p2000/app-sysroot.sh
@@ -0,0 +1,64 @@
+#!/bin/sh
+# Link-time sysroot for the dynamically linked P2000 application binaries
+# (`build.sh app`), made from the libraries of the unit's own stick root
+# (Debian trixie armhf), so every NEEDED library and symbol version matches
+# what the unit loads. Runs inside mrlivi-builder; reads /stickroot (the
+# extracted stick root, read-only) and rewrites /sysroot.
+#
+# The stick root is a runtime image: it has the shared libraries but no
+# development files. The -sys crates need only pkg-config metadata and the
+# unversioned link names, plus OpenSSL's headers for openssl-sys's version
+# probe. Those are taken from the builder's arm64 packages of the same Debian
+# release (GStreamer 1.26.2, GLib 2.84.4, OpenSSL 3.5) and pointed at the armhf
+# libraries. Nothing from here is copied to the unit.
+set -eu
+SR=/stickroot
+SYS=/sysroot
+ARM=arm-linux-gnueabihf
+HOST=aarch64-linux-gnu
+L=$SYS/usr/lib/$ARM
+test -f "$SR/etc/p2000-root" || { echo "no stick root at $SR" >&2; exit 1; }
+rm -rf "${SYS:?}/"*
+mkdir -p "$L/pkgconfig" "$SYS/usr/include"
+cp -a "$SR/usr/lib/$ARM/"*.so* "$L/"
+
+# Unversioned link names for what the -sys crates pass to the linker.
+for lib in glib-2.0 gobject-2.0 gio-2.0 gmodule-2.0 gstreamer-1.0 gstbase-1.0 gstapp-1.0 \
+           gstaudio-1.0 gstvideo-1.0 gstallocators-1.0 gstpbutils-1.0 gsttag-1.0 ssl crypto; do
+    real=$(cd "$L" && ls "lib$lib.so."* 2>/dev/null | sort | head -n 1)
+    test -n "$real" || { echo "stick root lacks lib$lib.so.*" >&2; exit 1; }
+    ln -sf "$real" "$L/lib$lib.so"
+done
+
+# libgstcontroller-1.0 (package libgstreamer1.0-0) is installed in the stick
+# root but its file was removed by the image trim, because no ELF file in the
+# image needed it. livi-audio (volume fades) does. For LINKING ONLY, a stub
+# with the same soname and the arm64 library's exported function names; the
+# stick root must regain the real library before livi-gst-host can start.
+if ls "$L"/libgstcontroller-1.0.so.0* >/dev/null 2>&1; then
+    ln -sf "$(cd "$L" && ls libgstcontroller-1.0.so.0* | sort | head -n 1)" "$L/libgstcontroller-1.0.so"
+else
+    nm -D --defined-only "/usr/lib/$HOST/libgstcontroller-1.0.so.0" |
+        awk '$2 == "T" { printf "void %s(void) {}\n", $3 }' > /tmp/gstcontroller-stub.c
+    $ARM-gcc -shared -fPIC -nostdlib -Wl,-soname,libgstcontroller-1.0.so.0 \
+        -o "$L/libgstcontroller-1.0.so" /tmp/gstcontroller-stub.c
+    echo "link-only stub: libgstcontroller-1.0.so.0 (missing from the stick root)" > "$SYS/STUBS"
+fi
+
+# pkg-config files of the same versions, moved to the armhf library directory.
+# All of them, so that pkg-config can resolve the Requires.private chains; only
+# the public Libs of the modules above reach the linker.
+for pc in /usr/lib/$HOST/pkgconfig/*.pc /usr/share/pkgconfig/*.pc; do
+    sed "s/$HOST/$ARM/g" "$pc" > "$L/pkgconfig/${pc##*/}"
+done
+
+# OpenSSL headers for openssl-sys's preprocessor probe (version and OPENSSL_NO_*
+# options, which Debian configures identically on both architectures). The
+# word-size part of configuration.h is set to the 32-bit ARM form.
+cp -a /usr/include/openssl "$SYS/usr/include/"
+cp "/usr/include/$HOST/openssl/opensslconf.h" "$SYS/usr/include/openssl/"
+sed -e 's/^\(# *\)define SIXTY_FOUR_BIT_LONG$/\1define BN_LLONG/' -e 's/^\(# *\)undef THIRTY_TWO_BIT$/\1define THIRTY_TWO_BIT/' \
+    "/usr/include/$HOST/openssl/configuration.h" > "$SYS/usr/include/openssl/configuration.h"
+grep -q 'define THIRTY_TWO_BIT' "$SYS/usr/include/openssl/configuration.h" ||
+    { echo "configuration.h layout changed; check the 32-bit edit" >&2; exit 1; }
+echo "sysroot ready: $(ls "$L" | wc -l) entries in $L"
diff --git a/platform/p2000/build.sh b/platform/p2000/build.sh
--- a/platform/p2000/build.sh
+++ b/platform/p2000/build.sh
@@ -53,10 +53,44 @@ case "$mode" in
                 cargo +beta-2026-10-18 build --offline --manifest-path native/Cargo.toml -p openp2000-ark-video --bin openp2000-h264 --target armv7-unknown-linux-gnueabihf --profile embedded
                 cp /target/armv7-unknown-linux-gnueabihf/embedded/openp2000-h264 /artifacts/openp2000-h264-armv7'
         ;;
+    app)
+        # The real application processes (core with the P2000 profile, the
+        # root helper, the GStreamer host), dynamically linked for the stick
+        # root's Debian trixie armhf userspace; see app-sysroot.sh. The UI
+        # stays `ui` (the LIVI binary needs Wayland and GL).
+        sqsh=${OPENP2000_STICK_ROOT:-$repo/kernel-boot/build/k612/rootfs/p2000-root.sqsh}
+        test -f "$sqsh" || { echo "no stick root image at $sqsh (set OPENP2000_STICK_ROOT)" >&2; exit 1; }
+        sum=$(shasum -a 256 "$sqsh" | cut -d' ' -f1)
+        if [ "$(cat "$cache/stickroot/.sqsh-sha256" 2>/dev/null)" != "$sum" ]; then
+            rm -rf "$cache/stickroot" && mkdir -p "$cache/stickroot"
+            # unsquashfs comes from the kernel builder image (k419/build.sh).
+            docker run --rm --network none -v "$sqsh:/in.sqsh:ro" -v "$cache/stickroot:/out" p2000-k419:0.3 sh -ec '
+                unsquashfs -q -n -no-xattrs -d /tmp/r /in.sqsh usr/lib/arm-linux-gnueabihf etc/p2000-root >/dev/null
+                tar -C /tmp/r -cf - . | tar -C /out -xf -'
+            echo "$sum" > "$cache/stickroot/.sqsh-sha256"
+        fi
+        mkdir -p "$cache/sysroot"
+        lib=/sysroot/usr/lib/arm-linux-gnueabihf
+        "$@" -v "$cache/stickroot:/stickroot:ro" -v "$cache/sysroot:/sysroot" \
+            -e CC_armv7_unknown_linux_gnueabihf=arm-linux-gnueabihf-gcc \
+            -e CXX_armv7_unknown_linux_gnueabihf=arm-linux-gnueabihf-g++ \
+            -e CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER=arm-linux-gnueabihf-gcc \
+            -e "CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_RUSTFLAGS=-C target-cpu=cortex-a5 -C link-arg=-Wl,-rpath-link,$lib" \
+            -e PKG_CONFIG_ALLOW_CROSS=1 -e PKG_CONFIG_SYSROOT_DIR=/sysroot -e "PKG_CONFIG_LIBDIR=$lib/pkgconfig" \
+            -e "ARMV7_UNKNOWN_LINUX_GNUEABIHF_OPENSSL_LIB_DIR=$lib" \
+            -e ARMV7_UNKNOWN_LINUX_GNUEABIHF_OPENSSL_INCLUDE_DIR=/sysroot/usr/include \
+            mrlivi-builder:0.1 sh -c 'set -e
+                sh /port/app-sysroot.sh
+                cargo +beta-2026-10-18 build --offline --manifest-path native/Cargo.toml --target armv7-unknown-linux-gnueabihf --profile embedded \
+                    -p livi-core --features livi-core/p2000 -p livi-helperd -p livi-gst-host
+                mkdir -p /artifacts/openp2000-app
+                for b in livi-core livi-helperd livi-gst-host; do cp /target/armv7-unknown-linux-gnueabihf/embedded/$b /artifacts/openp2000-app/; done
+                cd /artifacts/openp2000-app && sha256sum livi-core livi-helperd livi-gst-host > SHA256SUMS && cat SHA256SUMS'
+        ;;
     tests)
         "$@" mrlivi-builder:0.1 sh -c 'set -e
             cargo +beta-2026-10-18 test --offline --manifest-path native/Cargo.toml -p openp2000-ark-video
             cargo +beta-2026-10-18 test --offline --manifest-path native/Cargo.toml -p livi-ui --example openp2000_simulator --no-default-features'
         ;;
-    *) echo "usage: $0 ui|art|art-check|video|tests" >&2; exit 2 ;;
+    *) echo "usage: $0 ui|art|art-check|video|app|tests" >&2; exit 2 ;;
 esac
```
