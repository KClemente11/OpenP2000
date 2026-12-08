# OpenP2000: project context for coding agents

Work each task through to completion. Do not stop to ask about obvious next
steps; ask only when a choice is truly ambiguous, destructive, or touches the
physical unit.

Read [README.md](README.md) and [docs/README.md](docs/README.md) first.

## What this repository is

OpenP2000 is an open source alternative OS for P2000 MMI head units. The
system lives in `kernel-boot/` (Linux 6.12 kernel, BusyBox initramfs, root
images for NAND, installer stick, OTA tool, web interface, branding). The UI
and CarPlay stack are a fork of LIVI by Lasse Heitgres, kept as a patch series
in `kernel-boot/k612/research/patches-proposed/`. `docs/vendor-system/` is
research on the unit's original firmware, kept for reference.

The repository contains no vendor software. The earlier work that modified
the vendor's firmware (repacked images, a custom launcher, SSH injected into
the stock root) is retired and deleted. Do not revive it, and do not add
vendor binaries, vendor-derived files or decompiler output.

## Working rules

- Locate the checkout with `git rev-parse --show-toplevel`. Do not assume or
  write workstation paths.
- Prefix shell commands with `rtk` (`rtk proxy` for unfiltered output).
- Current findings belong in `docs/` and in the dated notes under
  `kernel-boot/k612/research/`. Attempts belong in Git history. Build output
  is local and ignored.
- Do not edit `*.patch` files in `patches-proposed/` by hand; they must still
  apply to the fork.
- Some old names are kept on purpose because installed systems or signed
  files use them: `p2000-openmmi.conf`, the OTA product id `p2000-openmmi`,
  `/usr/share/p2000-stock`, and the fork checkout at `.local/mrlivi`. See
  `kernel-boot/k612/research/openp2000-rename.md` before renaming anything.

## Safety rules

- **Ask the owner before any action on the physical unit**: loading a module,
  uploading a file, sending anything to the MCU, a reboot, an install or a
  flash, even a dry run. Building and testing offline is separate from
  flashing and needs no such approval.
- **Never write the boot loader partitions, the U-Boot environment or the
  user data partition (mtd7).** The installer writes only the kernel (mtd5),
  the root (mtd6) and, in the logo modes, the boot logo (mtd8). Keep the
  guards in `make-stick.sh`, the NAND driver's write ranges and
  `rootfs-nand/check-ubi.py` as they are; never weaken a check to get an
  image out.
- **Never put private seeds, private keys, password hashes or passphrases in
  images, logs, commits or chat.** Images carry no Wi-Fi passphrase and no
  SSH credential; each unit makes its own. Private per-unit build inputs
  (for example `AP_PASSPHRASE_FILE`) stay outside the repository.
- Do not open or print `ssh/config/`, `.local/ssh/`, user data dumps or key
  files. Run `python3 ssh/setup.py` for a dedicated operator identity; never
  fall back to someone's personal key.
- Use the verified host pin in `ssh/config/known_hosts`. Never bypass
  host-key checking and never silently trust a new host key.
- Do not commit unit identifiers: serial numbers, MAC addresses, full SSIDs,
  host-key fingerprints.

## Reporting

- Keep three things apart: confirmed on the car, built but not confirmed on
  the car, and simulator or offline only. Do not turn an unknown into a
  feature by leaving its qualification out.
- Say which checks ran, their results, and what was not run.
- The project is not affiliated with BMW, Apple, the unit's vendor or LIVI
  upstream. Write "works with CarPlay", never "certified". Do not write
  "vendor free" without the qualification in the README: the system runs on
  the original boot loaders, uses the original updater and MCU firmware, and
  some drivers are ports of the chip maker's GPL source.

The owner's instructions in a session take precedence over this file.
