# Using this kernel work on other ARK1668 units

OpenP2000 runs on one head unit, my Box-P2000, but most of the kernel work is
about the chip, not the car. Any head unit built on the ArkMicro ARK1668
should be able to reuse it: the Linux 6.12 port, the drivers, the NAND driver
and the way the system is installed through the unit's own boot loader. I'd
like that to happen. If you have another ARK1668 unit, this page is where to
start.

**Status: only tested on my P2000.** Nothing here has run on any other unit.
The table below sorts the work by what I expect to carry over. It is my
reading of the code, not a test result.

## What carries over

| Part | Where | Expect it to work on another ARK1668? |
| --- | --- | --- |
| Machine support, timer, interrupt controllers, L2 cache | `kernel-boot/k612/src/mach-arkmicro/`, `src/timer-arkmicro.c`; mainline PL192 VIC and PL310 | Yes. The timer is the one driver a boot cannot do without. |
| GPIO | `src/gpio-arkmicro.c` | Yes (the controller); which pin does what is per board |
| USB host (both MUSB controllers, with DMA) | `src/musb_ark.c`, `patches/0006`, `0007` | Yes. The ID and VBUS pins are per board. |
| DMA controller | `patches/0009` (DesignWare variant, cyclic transfers) | Yes |
| Display controller, video layers, dmabuf import | `patches/0001`, `0010` (from the ArkMicro 4.19 driver) | Yes (the driver); panel timing and resolution are per board |
| Hardware H.264 decoder (Hantro G1) | `patches/0003` (mainline hantro), `modules/hx170dec.c`, `memalloc.c` | Yes |
| Audio: I2S, the internal DAC and ADC | `src/sound-arkmicro/` | Yes (the blocks); the amplifier and routing after them are per board |
| High-speed UARTs | `patches/0004`, `0012` (i.MX UART driver on the ARK1668's UART) | Yes |
| Restart | `src/ark-restart/` | Probably; check it on your unit |
| NAND controller, read path | `nand/ark_nand_ro.c` | Probably: the controller is the chip's. The partition layout is not (see below). |
| Camera input (ITU-656, deinterlacer) | `src/revcam/` | The capture blocks yes; the RN6752 tables only if your unit has that decoder |
| Realtek Wi-Fi (RTL8821CU) and Bluetooth (RTL8761B) fixes | `patches/0005`, `0008`, `0011`, `0013` | Only if your unit has those chips; they are not ARK1668-specific |

## What is specific to my P2000

- **Device tree.** `kernel-boot/k612/ark1668-p2000-*.dts` and
  `install/*.dts` describe my board: pins, GPIO numbers (USB ID and power,
  reverse input), the 1280x480 panel, memory carve-outs, which UART goes
  where. Start from `ark1668-p2000-spike.dts` and change only what you have
  checked on your unit.
- **Clocks and cold-boot state.** There is no clock driver. Clock rates are
  fixed in the device tree (for example the 81 MHz APB clock read on my unit),
  and `src/ark1668-coldboot.c` sets clock gates, resets and pad mux to values
  recorded on my unit after the original firmware had started. Your boot
  loader and board may leave different values. Record yours before you trust
  mine; [the cold-boot notes](../kernel-boot/k612/research/cold-boot-contract.md)
  explain what was recorded and why.
- **The vehicle MCU.** My unit talks to a separate MCU over a serial port with
  a protocol I worked out for this unit (`patches/0002` makes that port
  receive-only; `install-mcu-tx-gate.patch` gates sending). Other units may
  have a different MCU, a different protocol, or none.
- **NAND layout and the installer.** The partition table, the write ranges
  of the NAND driver, the state partition (`nand/p2000-statefs.c`) and the
  stick format of `install/make-stick.sh` match my unit's boot loader and
  flash. The P2000 boot chain matches the Limcet P305's byte for byte, which
  suggests ArkMicro's reference boot loader is common; that is not proof that
  your partition offsets are the same.
- **Everything above the kernel** (root image, OpenP2000 UI, CarPlay settings,
  web interface) assumes the P2000's screen, knob, audio path and MCU.

## How I'd approach a new unit

1. **Find out what you have.** Open the unit, read the chip markings, and if
   you can, get a root shell on the original system and save `/proc/cpuinfo`,
   `/proc/mtd`, `/proc/iomem`, the kernel log and the loaded modules. Compare
   them with [HARDWARE.md](HARDWARE.md).
2. **Back up the flash.** Read every NAND partition, including the boot
   loaders and the boot loader environment, and keep the copies off the unit.
   Without a backup there is no way back.
3. **Boot from RAM first.** The 6.12 kernel first ran on my unit through
   `kboot.ko`, a module for the original Linux 3.4 that starts another kernel
   from RAM without writing flash
   ([kernel-boot/README.md](../kernel-boot/README.md#kboot-boot-another-kernel-without-writing-nand-earlier-stage)).
   A power cycle brings the original system back. Start with the smallest
   image (`k612/build.sh`, the "spike": timer, interrupts and a framebuffer)
   and add one driver at a time.
4. **Write your own device tree** for the pins, panel and memory of your
   board, and record the cold-boot state your boot loader leaves.
5. **Only then install.** Writing a kernel and root to NAND through the
   boot loader's USB updater is how OpenP2000 installs, but the stick format
   and the partition limits in `make-stick.sh` are my unit's. Check the
   updater on your unit first (which partitions its tokens select, and that
   it runs without a working kernel), and never write the boot loader
   partitions or the boot loader environment.

## Sources and licences

The ported drivers are ArkMicro's GPL-2.0 code from its Linux 4.19 SDK,
published by Wh1terat, read from the copy kept by yogihybo's P305 project
(an independent open source project for the Limcet P305 unit, not affiliated
with Limcet). My own drivers and patches are under the GPL, like the kernel: GPL-2.0, and
a few files say "or later" (see [LICENSING.md](../LICENSING.md) for how that is
handled). What
came from where, file by file, is in
[kernel-boot/PROVENANCE.md](../kernel-boot/PROVENANCE.md) and
[LICENSING.md](../LICENSING.md).

The full record of the 6.12 work is in [KERNEL_612.md](KERNEL_612.md) and
[kernel-boot/k612/README.md](../kernel-boot/k612/README.md). If you get any of
this running on another unit, please open an issue or a pull request with what
you found, even if it is only a boot log; I will add a list of tested units
here.
