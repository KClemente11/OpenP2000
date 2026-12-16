# Original firmware and update format

This describes the unit's original firmware and update format, as examined on one unit. It is kept as research for reference. OpenP2000 contains no vendor software.

OpenP2000's own NAND root image is described in
[the NAND notes](../../kernel-boot/k612/nand/README.md) and
[KERNEL_612.md](../KERNEL_612.md). The running vendor system is described in
[SYSTEM.md](SYSTEM.md); the vehicle MCU and its separate update files in
[MCU.md](MCU.md).

## Flash layout

The unit has one 128 MiB NAND chip: 2048-byte pages, 64 bytes of OOB per page,
128 KiB erase blocks. The vendor kernel (Linux 3.4) takes its partition table
from the kernel command line, which U-Boot builds from its environment.

| mtd | Name | Offset | Size |
| --- | --- | --- | --- |
| 0 | S-Loader | 0x0000000 | 128 KiB |
| 1 | U-boot | 0x0020000 | 512 KiB |
| 2 | U-boot_back | 0x00a0000 | 512 KiB |
| 3 | U-boot-Env | 0x0120000 | 256 KiB |
| 4 | arkdata | 0x0160000 | 256 KiB |
| 5 | kernel | 0x01a0000 | 4 MiB |
| 6 | rootfs | 0x05a0000 | 106 MiB |
| 7 | userdata | 0x6fa0000 | 6 MiB |
| 8 | bootlogo | 0x75a0000 | 512 KiB |
| 9 | bootanimation | 0x7620000 | 3 MiB |
| 10 | reversingtrack | 0x7920000 | 3 MiB |
| 11 | Unicode | 0x7c20000 | 256 KiB |

The last partition ends at 0x7c60000. The vendor kernel keeps its bad-block
table in the last blocks of the chip.

The vendor boot arguments are `console=ttyS0,115200n8 mem=180M
earlyprintk=serial ubi.mtd=6 root=ubi0:rootfs rootfstype=ubifs rootwait ro`
followed by the partition table and a screen setting. The root filesystem is
mounted read-only. `userdata` is a second UBI device with one UBIFS volume,
mounted read-write on `/data` with `sync`.

The packaged U-Boot environment is a 4096-byte block: a CRC32 of the data,
then NUL-separated `NAME=value` strings ending in a double NUL, then 0xFF
padding.

## UBI and UBIFS geometry of the root filesystem

- UBI on mtd6: 848 physical erase blocks of 131,072 bytes, minimum I/O unit
  2048, VID header offset 2048, data offset 4096, so a logical erase block is
  126,976 bytes. Eight blocks are reserved for bad-block handling, which
  leaves 836 for volumes.
- The vendor `rootfs.img` is a UBI image of 770 erase blocks (100,925,440
  bytes). Its volume table holds one record: `rootfs`, dynamic, 768 reserved
  blocks, with the autoresize flag set. The flag is cleared on the unit at the
  first attach, when the volume grows to fill the partition.
- The UBIFS superblock carries the free-space-fixup flag (0x04). It tells the
  kernel to rewrite free space at the first mount, which an image written by
  a plain NAND writer needs.
- The root inode is owned by 1000:1000 with mode 040777.

## What an image must keep to be accepted

These points were learned by repacking the vendor root filesystem and
flashing the result. They are facts about the flash layout and the vendor
boot chain, and they apply to any UBI image written into mtd6 by the vendor
updater.

- Keep the page, erase-block and header geometry above. UBI reads it from the
  erase-counter headers and will not attach on a mismatch.
- Keep the free-space-fixup flag in a UBIFS image.
- Write both copies of the UBI volume table with valid CRCs, and keep the
  volume type and the autoresize flag.
- Size the image from its payload in whole erase blocks and stay inside the
  partition. An image smaller than the partition is normal; the rest stays
  erased.
- For a repacked copy of the vendor filesystem, restore the raw root-inode
  owner, mode, flags and times, and check ownership, modes and hard links by
  extracting the result again. A tree extracted on a host that drops
  ownership or permissions is not a safe source for a repack.
- A filesystem-level extraction does not prove the internal UBI layout. Check
  the raw image as well.

## The vendor update package

The vendor update is a ZIP archive whose contents are copied to the root of a
USB drive. The examined package has 14 members. Among them:

- `Nboot.bin`, `Stepldr.bin`, `ARKSDLDR.bin`, `uboot.bin` and `uboot-env.bin`:
  boot chain and U-Boot environment;
- `zImage`: the kernel;
- `rootfs.img` and `userdata.img`: the two UBI images;
- `update` and `UpConfig`: plain-text control files.

`update` lists what the updater writes: `uboot`, `kernel`, `filesystem`,
`userdata`, `bootanimation`. `UpConfig` requests the boot loader updates
(`NBOOT_UPDATE`, `UBOOT_UPDATE`). The package holds no image for the
bootlogo, bootanimation, reversingtrack, Unicode or arkdata partitions, so
those cannot be restored from it.

### Where to get a package

OpenP2000 does not contain or distribute vendor firmware. Mr12Volt, one
seller of the P2000, publishes P2000 update packages on its page
[iPhone 17 series CarPlay disconnection fix](https://www.mr12volt.com/pages/iphone-17-series-carplay-disconnection-fix),
one download per car brand (on 16 December 2026: Audi MMI 2G and 3G, BMW
CCC/CIC/NBT, Mercedes NTG 3.0 to 4.7, Porsche PCM 3.0/3.1, Jaguar and Land
Rover), as ZIP files on Google Drive, with the vendor's install steps. What
the page says, and what was not checked here:

- It is for the **P2000 only**. The page warns in bold never to apply it to a
  P3000, and never to use a file for another car brand.
- It says the update fixes CarPlay disconnections with the iPhone 17 models
  and adds no features. It gives no version number or date.
- The page lists the same Google Drive link under several brands. Check that
  the file you download is for your car before you use it.
- It is a newer package than the one examined above (dated 2022-11-21).
  Its contents, its kernel and its MCU firmware were not examined for
  OpenP2000. `make-stick.sh recovery` accepts only the 2022-11-21 kernel, so
  it may refuse this package's kernel.
- OpenP2000 has no connection to Mr12Volt. The page and its files are
  Mr12Volt's and the vendor's, and may change or disappear.

What the updater does, as observed:

- A full vendor update rewrites the boot loaders, the kernel, the root
  filesystem and userdata. Everything under `/data` is lost, including saved
  settings and any per-unit state kept there.
- Writing `filesystem` erases the whole of mtd6 before the new image is
  written.
- The vendor start-up script also erases and re-creates userdata on a factory
  reset, or when `/data` fails to mount twice.

## What was shown on hardware

A repacked copy of the vendor root filesystem that kept the points above was
flashed through the vendor updater and booted normally on the examined unit.
Later images built the same way, with files added to the root filesystem,
were also flashed and ran. Recovery from power loss during an update was not
tested.

## Limits

One unit and one vendor package (dated 2022-11-21) were examined. Other
hardware revisions and package versions may differ.
