# Building and installing

Read the whole of
[kernel-boot/k612/install/README-stick.md](../kernel-boot/k612/install/README-stick.md)
and [SAFETY.md](SAFETY.md) before you touch a unit.

In short:

1. **Build.** The kernel, the initramfs, the root images and the tools are
   built in Docker from [kernel-boot/](../kernel-boot/README.md). The kernel
   is Linux 6.12 from kernel.org plus the patches and drivers in
   `kernel-boot/k612/`. The UI and the CarPlay stack are built from LIVI plus
   the patch series in `kernel-boot/k612/research/patches-proposed/`.
   See [kernel-boot/k612/README.md](../kernel-boot/k612/README.md).
2. **Make the installer stick.** `kernel-boot/k612/install/make-stick.sh`
   writes the kernel, the root image and an `update` file to a FAT32 USB
   stick.
3. **Install.** At a cold start the unit's own U-Boot reads `update` and
   writes the kernel partition (mtd5) and, if asked, the root partition
   (mtd6). The boot loaders, the U-Boot environment and the user data
   partition are never written.
4. **Go back.** A recovery stick made from the vendor's update package puts
   the original kernel, or kernel and root, back. You supply that package.
   See [RECOVERY.md](RECOVERY.md).

The history of the port, with dated results from the unit, is in
[KERNEL_612.md](KERNEL_612.md). The earlier Linux 4.19 stage is in
[KERNEL_419.md](KERNEL_419.md).

If you pass a built image on to anyone, [SOURCE.md](../SOURCE.md) says what
source and records you have to keep with it.

## Tests

```sh
python3 -m unittest discover -s tests -q
```

The operating system parts have their own shell test suites under
`kernel-boot/k612/` (for example `install/nand-test.sh` and
`install/autostart-test.sh`); most of them run in the project's Docker
images. The web interface can be run on a computer against a mock unit with
`kernel-boot/k612/webui/run-mock.sh`. See
[CONTRIBUTING.md](../CONTRIBUTING.md).

## Repository layout

| Path | Contents |
| --- | --- |
| [`kernel-boot/`](../kernel-boot/README.md) | The operating system: Linux 6.12 kernel patches and drivers, BusyBox initramfs, root images, installer stick, OTA tool, web interface, branding, and the dated research notes. |
| `kernel-boot/k612/research/patches-proposed/` | The OpenP2000 fork of LIVI, kept as a patch series. |
| [`docs/`](README.md) | Status, safety, recovery, history of the port, SSH, and research on the original system. |
| [`audio/aec3-spa/`](../audio/aec3-spa/README.md) | Call echo cancellation as a PipeWire module. |
| [`ssh/`](../ssh/README.md) | Dropbear build and operator key setup. |
| `scripts/`, `ghidra_scripts/` | Analysis tools: MCU package decoders, kernel image inspection, Ghidra export scripts. They work on files you supply. |
| `docker_build/` | Container definitions for the root file system tools and emulation. |
| `tests/` | Python tests for the scripts. |

Build output, credentials and vendor firmware are ignored by Git and are
never committed.
