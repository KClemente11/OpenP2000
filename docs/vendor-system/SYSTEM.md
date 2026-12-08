# System reference

This describes the unit's original firmware, as examined on one unit. It is kept
as research for reference. It does not describe OpenP2000, which contains no
vendor software.

The examined unit is a Mr12volt Box-P260/P2000.
Configuration options and packaged drivers do not prove that every advertised
peripheral or vehicle profile is fitted or functional.

## Established platform

| Component | Current finding |
| --- | --- |
| Linux | Physical unit reports Linux 3.4.0, ARM32; the working added binaries use ARMv7 hard-float. |
| SoC | Recorded board inspection identifies an ARK1668-family part. Vendor modules and strings also use ARK1680 names; those names are not independent chip identification. |
| Memory | Boot configuration reserves 180M; the observed kernel reported MemTotal 176,304 KiB. Simulator memory is larger and does not qualify device memory use. |
| UI | `MsnCoreApp -qws`, Qt 4.7.4/Embedded, vendor shared-library plugins and native controllers. |
| Display | The vendor configuration uses DirectFB/ARK display integration. The simulator uses Qt LinuxFB on virtio-gpu at 800×480. |
| Storage | NAND-backed UBI/UBIFS rootfs and separate userdata. Physical rootfs is read-only; `/data` is mounted writable with sync. |
| Temporary state | `/tmp`, `/var` and `/media` are RAM filesystems on the examined unit. They do not survive reboot. |
| Vehicle MCU | A separate GD32F105RBT6 vehicle-interface MCU is recorded; see [MCU](MCU.md). |
| Audio | ALSA and vendor audio adapters; board inspection records an ADAU1701 DSP. Kernel codec/DAI labels alone do not establish the fitted chip or complete sample path. |

## Startup and persistence

BusyBox init runs `/etc/rc.d/rcS`. The native login/profile path performs important
application, D-Bus and environment initialization. `/etc/profile` must not be
replayed for each remote shell, or it launches another UI.

Native writable settings and calibration live beneath `/data`; packaged defaults
and resources are under `/msnprofile` and related system paths. Their exact
controls and side effects are described in [Settings](SETTINGS.md).
Do not treat a configured default as a hardware observation.

Networking is managed by the native software, which brings up the Wi-Fi access
point and assigns its address.

## Application and phone integration

`MsnCoreApp` coordinates launcher, Settings, local media, Bluetooth, camera and
projection plugins. The packaged resources/configuration include multiple display
profiles, languages and phone-link types; not every profile was hardware-tested.

The image configures CarPlay at 30 FPS and software echo cancellation. CarLife and Android Auto
must not be treated as the same protocol simply because they share an Android
phone selector in some product configurations.

WLAN/Bluetooth/USB and touch/MCU drivers are present. Refer to the [application](APPLICATIONS.md)
and [vehicle](VEHICLE.md) references for native
controls, conditions and known uncertainty.

## CarPlay microphone processing

The original CarPlay path captures ALSA PCM, applies a direct legacy WebRTC
echo canceller, then WebRTC noise suppression and gain control before the
phone callback. The vendor `speex_*` wrapper names do not identify the DSP
implementation. Native capture runs in the separate `carplay` process and sends
one 320-sample (20 ms) batch, containing two 10 ms DSP frames. The wrapper
ignores DSP return codes. This finding does not establish identical processing
for Android Auto or standalone Bluetooth.

Other compiled WebRTC features include VAD, an RMS level estimator, echo/delay
metrics, transient suppression, beamforming and render-side intelligibility
enhancement; the mono path cannot use beamforming. Neural or AEC3-class
processing was tried on the vendor stack as LD_PRELOAD experiments. It was too
heavy for the SoC: one trial reached 96% CPU with choppy video. That work is
retired; OpenP2000 handles audio on its own stack.

## BusyBox

The hardware's BusyBox 1.25 applet set is small. Common desktop tools such as
`id`, `pidof`, `awk` and `sha256sum` are absent. Some compiled applets have no
PATH symlink; use an explicit `/bin/busybox` invocation when the native command
is required.

The unit's native Wi-Fi access point address was observed as 192.168.43.1.
That is an observed address, not a universal factory promise. See
[SSH](../SSH.md) for how OpenP2000 handles remote access.
