# Documentation

This is the index of the OpenP2000 documentation. Results confirmed on the
tested unit are kept apart from offline checks and from open questions. The
tested unit is my Box-P2000, in my right-hand-drive BMW with CIC.

## OpenP2000

| Document | Scope |
| --- | --- |
| [Why OpenP2000](WHY.md) | Why I started, the comparison with the original firmware, what I did. |
| [Features and status](STATUS.md) | Every feature and its status, known gaps and risks. |
| [Compatibility](COMPATIBILITY.md) | Car platforms and what is known about each. |
| [Safety](SAFETY.md) | What is written to the unit and what never is; flashing, driving, radio, security and privacy. |
| [Legal notices](LEGAL.md) | No warranty, your responsibility, names and trademarks, how the original system was studied, donations. |
| [Building and installing](BUILDING.md) | Build, install, tests, repository layout. |
| [Hardware](HARDWARE.md) | What is inside the unit. |
| [Porting](PORTING.md) | Reusing the kernel work on other ARK1668 units: what carries over, what is P2000-only, where to start. |
| [Roadmap](ROADMAP.md) | What comes next. |
| [Testers](TESTERS.md) | Testing on your own unit and writing a useful report. |
| [Screenshots](SCREENSHOTS.md) | The UI and the web interface. |
| [Linux 6.12 and the OpenP2000 system](KERNEL_612.md) | What runs on the unit, the dated results from each session on the unit, the plan and the open points. It is a log: later sections supersede earlier ones. |
| [Linux 4.19](KERNEL_419.md) | The earlier stage: the 4.19 diagnostic kernel and why 6.12 was chosen. |
| [Install guide](INSTALL.md) | Installing a release from a USB stick: what you need, checking the download, flashing, the first start, updating. |
| [Recovery guide](RECOVERY.md) | What to do when the unit does not start, how to re-install OpenP2000 and how to go back to the original system; what was run on the car and what was not. |
| [SSH access](SSH.md) | The SSH access page, the Dropbear build, operator keys and host key pinning. |
| [Installer stick](../kernel-boot/k612/install/README-stick.md) | How to install on a unit and how to go back to the original system. |
| [The operating system tree](../kernel-boot/README.md) | Kernel, initramfs, root images, OTA tool, web interface, branding. |
| [NAND driver and root image](../kernel-boot/k612/nand/README.md) | The NAND driver, its write guards and the root image in flash. |
| [Call echo cancellation](../audio/aec3-spa/README.md) | The PipeWire echo cancellation module used in calls. |

Dated research notes, one per topic, are in `kernel-boot/k612/research/`.
Each note says at its top whether it was run on the unit or offline only.

## Research on the original system

[docs/vendor-system/](vendor-system/README.md) describes the unit's original
firmware as it was examined: the platform, the MCU protocol, settings,
screens, applications, vehicle configuration and the update format. It is
kept for reference. It does not describe OpenP2000, which contains no vendor
software. The MCU protocol still applies, because OpenP2000 talks to the same
MCU firmware.

| Document | Scope |
| --- | --- |
| [System](vendor-system/SYSTEM.md) | Platform, start-up, persistence and application boundaries. |
| [MCU](vendor-system/MCU.md) | Serial protocol between SoC and MCU, package decoding, CAN and MOST findings. |
| [Firmware and update format](vendor-system/FIRMWARE.md) | Flash layout, UBI geometry and what the vendor updater does. |
| [Settings](vendor-system/SETTINGS.md) | Settings, factory and admin controls, keys and side effects. |
| [Screen map](vendor-system/SCREENS.md) | Entry routes, navigation and control surfaces. |
| [Applications](vendor-system/APPLICATIONS.md) | Media, Bluetooth, projection and camera applications. |
| [Vehicle and MCU screens](vendor-system/VEHICLE.md) | Vehicle choices and MCU-backed rows. |
| [Core and recorder](vendor-system/CORE_RECORDER.md) | Core dialogs and the recorder screens. |
| [Launcher contract](vendor-system/LAUNCHER_CONTRACT.md) | Events, models and plugin interfaces of the original launcher. |
| [Start-up notes](vendor-system/STARTUP_NOTES.md) | What paced start-up and the CarPlay connection on the original system. |

## Evidence records

`docs/evidence/` holds a few compact JSON records from the earlier work on
the original system. They are kept as baselines and measurements: the MCU
serial capture, the CarPlay handshake trace, start-up timings, and the CPU
cost of the echo cancellation and noise suppression prototypes on this SoC.
They do not describe OpenP2000 builds. Evidence for OpenP2000 itself is in
[KERNEL_612.md](KERNEL_612.md) and the research notes.

Do not turn an unknown into a confirmed feature by leaving its qualification
out.
