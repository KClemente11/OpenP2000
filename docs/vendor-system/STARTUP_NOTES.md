# Vendor UI start-up and controller input notes

This describes the unit's original firmware, as examined on one unit. It is kept as research for reference. OpenP2000 contains no vendor software.

These findings come from profiling the vendor UI (`MsnCoreApp`, Qt 4) in an
emulator and from timed boots of one unit in a car. The experimental changes
used to take the measurements are no longer in this repository. Times are
seconds since kernel start and mostly come from one boot each, so treat them
as indications. The interfaces named here are described in
[LAUNCHER_CONTRACT.md](LAUNCHER_CONTRACT.md), [SYSTEM.md](SYSTEM.md) and
[MCU.md](MCU.md).

## Why the vendor UI is unresponsive after the home screen appears

- The unit has one CPU core. Qt 4 widgets, plugin windows and skins are all
  created on the UI thread, which also handles input. Controller input
  arrives through the MCU plugin, so nothing is handled while that thread is
  busy. In the car this showed as a freeze of roughly 5 s.
- After the first paint the UI still constructs its plugins (Settings, Sound,
  MCU, CAN, Bluetooth; about 0.77 s in the emulator), makes a blocking D-Bus
  call that starts the CarPlay service (0.35 to 0.5 s), and 750 ms after the
  event loop starts loads the skins of the hidden Bluetooth (353 ms) and
  Settings (115 ms) windows.
  [Profile](../evidence/launcher-startup-profile.json).
- The UI writes about 4.5 KB to the console during start-up. The console is
  `ttyS0` at 115200 baud, so a full transmit buffer can block the UI thread.
- The kernel arguments `loglevel=3 lpj=2285568` were set in the U-Boot
  environment and booted on the unit; the saving before user space was not
  measured. [Record](../evidence/ssh-supervisor-live-update.json).

## What paces wireless CarPlay

- The first skin load of the Bluetooth window starts the Bluetooth service
  (`/usr/bin/blueware`; product setting `BlueToothType` 5 selects `bw121`, 6
  selects `bw123`). The UI starts the Wi-Fi access point only after Bluetooth
  has reported its local address. Anything that delays that window delays
  CarPlay by the same amount.
- `blueware` reads AT commands from standard input in a loop that does not
  stop at end of input. Started with `/dev/null` as input it spins instead of
  blocking. [Record](../evidence/startup-diagnostics-r6.json).
- The UI waits 2 s before auto-connecting to the last phone. After the first
  access point start it stops and restarts the access point once
  (`MsnCoreApp::timerEvent`).
- After the phone connects over Bluetooth, the vendor stack waits for the
  phone to open the iAP2 channel. That took 5.0 s in every measured boot.
  `blueware` supports `AT+IAPCONN=<phone address>`, which no vendor component
  sends. Sending it when the phone connects cut the wait to 0.07 s. iAP2
  identification and MFi authentication then take about 0.5 s, and Wi-Fi
  handover, Bonjour, pairing and AirPlay set-up about 1.5 s.
  [Trace](../evidence/carplay-handshake-trace.json).
- The Wi-Fi driver load is CPU-bound (about 2 to 2.8 s) and paces the access
  point. The driver chain starts from the UI: `onSecondInit` runs
  `/etc/all.sh`, then `/etc/hostapd.sh`, which generates `/tmp/hostapd.conf`
  from a template at every start. [Record](../evidence/wifi-startup-r3.json).
- The unit's BusyBox `modprobe` is the small variant. Without its own cache
  file `modules.dep.bb` it reads all 23 modules (12.9 MB) from NAND for every
  lookup, and it cannot write the cache on the read-only root. Any
  `ifconfig wlan0` before the driver is loaded makes the kernel run it; one
  such request cost about 3 s of CPU during UI start-up.
  [Record](../evidence/release-20261115.json).

## Measured times on the unit

| Milestone | Vendor behaviour | With the changes above |
| --- | --- | --- |
| Home screen shown | about 11 to 12 s | 8.4 s |
| Bluetooth local address known | 19.1 to 19.3 s | 13.3 to 16.2 s |
| CarPlay linked | about 31 s | 21 to 25 s |

The phone's own Bluetooth and Wi-Fi join times vary by several seconds
between boots and are the largest remaining variable.

## Controller input

- The MCU reports controller rotation to the UI as key codes 03 and 04, each
  as a press and release pair. The UI maps them to Qt Left and Right. Rotation
  is therefore the main navigation input, and the vendor screens expect
  Left/Right to move focus. [Capture](../evidence/mcu-uart-capture.json).
- Injected keys take the same route as MCU keys when sent through
  `MsnApplication::simulateKey` (input simulation, then the Qt windowing
  server, then the vendor dispatcher). Plain Qt key events skip the vendor
  translation and do not reproduce controller behaviour.
- Vendor dialogs (`MsnDialog`) are frameless child widgets, not Qt modal
  windows. Their arrow-key handler uses Qt focus traversal, which can leave
  the dialog and reach controls of the window underneath.
- `MsnDialog::showModel` is the modal path: it disables the parent. The
  loading notice of the mirroring window is shown with `setVisible` only and
  does not block input.
- Full application windows such as Factory Mode are also child widgets under
  one shared window manager, so focus can stay in a covered page.
