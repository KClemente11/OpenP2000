# Vendor system research

These files describe the unit's original firmware, as examined on one unit. They
are kept as research for reference. They do not describe OpenP2000, which
contains no vendor software. The one exception is the MCU: OpenP2000 talks to
the same original MCU firmware, so the protocol facts in `MCU.md` still apply.

| File | Scope |
| --- | --- |
| [SYSTEM.md](SYSTEM.md) | Platform overview: SoC, memory, storage, startup, phone integration, original microphone processing. |
| [MCU.md](MCU.md) | Vehicle-interface MCU: update package format, SoC to MCU UART protocol, reverse gear, screen switching, iDrive key codes, CAN and MOST findings. |
| [SCREENS.md](SCREENS.md) | Map of the original launcher, Settings and factory screens at 800x480. |
| [SETTINGS.md](SETTINGS.md) | Every identified Settings, factory, admin and calibration panel, with keys and visibility rules. |
| [APPLICATIONS.md](APPLICATIONS.md) | Media, Bluetooth, phone projection, camera, radio and help applications opened from the launcher. |
| [VEHICLE.md](VEHICLE.md) | Car Setting rows, MCU-backed choices and product-specific vehicle windows. |
| [CORE_RECORDER.md](CORE_RECORDER.md) | Core dialogs, touch calibration and the packaged recorder screens. |
| [LAUNCHER_CONTRACT.md](LAUNCHER_CONTRACT.md) | Internals of the vendor launcher plugin: events, tile IDs, shared dialogs. |
| [FIRMWARE.md](FIRMWARE.md) | Flash layout, UBI and UBIFS geometry, the vendor update package and what the vendor updater does. |
| [STARTUP_NOTES.md](STARTUP_NOTES.md) | What paced start-up and the wireless CarPlay connection on the original system; controller input findings. |
