# Where the kernel code comes from

Every kernel driver, device tree and kernel patch in this directory, with its
origin, the copyright holder of the original and the licence. The licence
overview is [LICENSING.md](../LICENSING.md); the notices for everything else
in an image are in [THIRD-PARTY-NOTICES.md](../THIRD-PARTY-NOTICES.md).

## The sources named below

| Name here | What it is |
| --- | --- |
| **Linux 6.12** | Linux 6.12.118 from kernel.org (`k612/build.sh`). GPL-2.0-only. |
| **the ArkMicro SDK** | ArkMicro's vendor SDK for the ARK1668 (Linux 4.19.192, U-Boot, Buildroot), with the chip maker's history from 2022, as published by Wh1terat: <https://github.com/Wh1terat/linux-arkmicro>. This is where the ArkMicro and Hantro driver code comes from. The repository has no top-level licence file; its kernel carries the Linux `COPYING` (GPL-2.0 with the syscall note), and the driver files carry GPL notices or `MODULE_LICENSE` lines. A kernel driver has to be under the GPL, and these are. |
| **the 4.19 tree** | `linux-arkmicro` as kept by yogihybo's P305 project (an independent open source project for the Limcet P305 unit, not affiliated with Limcet), <https://github.com/yogihybo/linux-arkmicro>, commit `fee2b89efd2ad51269e32789dc004aad5cfc3eca` (`k419/build.sh`). It is a copy of the ArkMicro SDK above: the same vendor commits (re-imported, so the commit ids differ, and a few vendor commits newer than Wh1terat's branches), followed by about 255 commits of the P305 project's own changes (July to September 2026), several of them to the drivers ported here. The build reads this tree, and the ports below were made from its files, so a port can contain P305 project changes as well as ArkMicro code. Its kernel `COPYING` is identical to the one in Wh1terat's tree; the P305 project changes to GPL files are under the same licence. |
| **the P305 research** | <https://github.com/yogihybo/Limcet-P305-Box-Android-Auto-Carplay>: the same project's notes on a sister unit with the same SoC and boot chain. Used to understand the boot chain, NAND layout and video decoder (`docs/KERNEL_419.md`). Notes only, no code taken. |
| **the stock kernel** | The Linux 3.4 kernel binary of the unit's original system. Linux is GPL-2.0; I have no source for this build. Nothing of it is in this repository except the values listed under [Data from the original system](#data-from-the-original-system). |

"Port" below means: the original file was read, the parts needed were
rewritten for the Linux 6.12 interfaces, and code was copied where it still
fits. A port is a derived work of its original and keeps the original's
licence and notices. Each ported file quotes the original's header notice and
its `MODULE_AUTHOR`/`MODULE_LICENSE` lines in its own header (the header names the 4.19 tree, the P305 project copy, as the place the original was read from; the code in it is ArkMicro's, as described above), then says
"Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026".

Several originals say "Licensed under GPLv2 or later" in the header and
`MODULE_LICENSE("GPL v2")` at the end. The ports of those carry
`SPDX-License-Identifier: GPL-2.0` (version 2 only): the ports narrow "or later"
to "only", which "or later" allows. The original wording is quoted in the
header.

## Drivers and platform code (`k612/src/`, `k612/modules/`, `k612/nand/`)

| File (under `k612/`) | Origin | Original copyright and author | Licence of the file |
| --- | --- | --- | --- |
| `src/timer-arkmicro.c` | Port of `drivers/clocksource/timer-arkmicro.c`, the 4.19 tree | Copyright 2018-2019 Arkmicro, Inc.; author "Sim" | GPL-2.0-only (as the original) |
| `src/gpio-arkmicro.c` | Port (direction, get, set only) of `drivers/gpio/gpio-ark.c`, the 4.19 tree | No copyright line in the original; "arkmicro gpio driver", author "Sim" | GPL-2.0-only (original: "GPLv2 or later") |
| `src/musb_ark.c` | Port (host mode only) of `drivers/usb/musb/musb_ark.c`, the 4.19 tree, itself ArkMicro's copy of the TI DSPS glue `musb_dsps.c` | Copyright (C) 2012, by Texas Instruments; `MODULE_AUTHOR("Arkmicro")` | GPL-2.0-only (as the original) |
| `src/mach-arkmicro/ark1668.c`, `Kconfig`, `Makefile` | After `arch/arm/mach-arkmicro/ark1668.c`, the 4.19 tree (a machine description of a few lines); `Kconfig` and `Makefile` written new | No copyright or author line in the original; "Setup code for arkmicro soc" | GPL-2.0-only (original: "GPLv2 or later") |
| `src/ark-restart/ark-restart.c` | Port of the restart path only of `drivers/watchdog/ark_wdt.c`, the 4.19 tree | No copyright line; "Arkmicro watchdog driver", author "Sim" | GPL-2.0-only (original: "GPLv2 or later") |
| `src/sound-arkmicro/ark1668_i2s.c` | Port of `sound/soc/arkmicro/ark1668_i2s.c`, the 4.19 tree | Jack Tang <jacktang@astri.org> (author; no copyright line) | GPL-2.0-only (original: `MODULE_LICENSE("GPL")`, no licence header) |
| `src/sound-arkmicro/ark1668-sddac-codec.c` | Port of `sound/soc/arkmicro/ark1668-sddac-codec.c`, the 4.19 tree | No copyright line; author "Sim" | GPL-2.0-only (original: `MODULE_LICENSE("GPL v2")`) |
| `src/sound-arkmicro/ark1668-sdadc-codec.c` | Port of `sound/soc/arkmicro/ark1668-sdadc-codec.c`, the 4.19 tree | No copyright line; author "Sim" | GPL-2.0-only (original: `MODULE_LICENSE("GPL v2")`) |
| `src/sound-arkmicro/ark1668_i2s.h` | Register names and bits from `sound/soc/arkmicro/ark1668_i2s_sddac_regs.h` and `ark_i2s.h`, the 4.19 tree; laid out new | Neither original has a copyright, author or licence line | GPL-2.0-only (the licence of the tree they are part of) |
| `src/sound-arkmicro/Kconfig`, `Makefile` | Written new | Yoni Gozman | GPL-2.0-only |
| `modules/hx170dec.c` | Port of `drivers/soc/arkmicro/hx170dec/hx170dec.c`, the 4.19 tree | Copyright (C) 2009 Hantro Products Oy | GPL-2.0-or-later (as the original) |
| `modules/memalloc.c` | Port of `drivers/soc/arkmicro/memalloc.c`, the 4.19 tree | Copyright (C) 2009 Hantro Products Oy | GPL-2.0-or-later (as the original) |
| `nand/ark_nand_ro.c` | Port of `drivers/mtd/nand/raw/ark_nand.c`, the 4.19 tree (its `USE_DATA_INTERFACE` variant), read-only; the write guard and the write paths for the two OpenP2000 partitions are new. Which sequence the unit's controller needs was checked against the stock kernel's behaviour (`k612/research/nand-driver-port.md`) | No copyright line in the original; author "Sim" | GPL-2.0-or-later (as the original's header) |
| `nand/mtd_rawdump.c`, `nand/p2000-statefs.c`, `nand/wguard-test.c`, `nand/ark-nand-ro.dtsi`, `nand/Kbuild` | Written new (`wguard-test.c` compiles a block of `ark_nand_ro.c`) | Yoni Gozman | GPL-2.0-or-later; `Kbuild` and the `.dtsi` GPL-2.0-only |
| `src/ark1668-coldboot.c` | Written new. The register values it applies are in the device tree (see below) | Yoni Gozman | GPL-2.0-only |
| `src/revcam/ark-revcam.c` | Written new for Linux 6.12. It drives the hardware in the order the stock kernel does, which was established by reading the stock kernel's machine code and by comparison with `drivers/soc/arkmicro/itu656/` in the 4.19 tree; no source text of either is copied | Yoni Gozman | GPL-2.0-only |
| `src/revcam/rn6752-tables.h` | Generated by `gen-rn6752-tables.py` from the stock kernel: see below | Register data of the decoder chip's maker, extracted from the vendor's Linux 3.4 kernel binary, a GPL-2.0 work. I claim no copyright in the values | GPL-2.0-only, the licence of the kernel they come from |
| `src/revcam/gen-rn6752-tables.py`, `ark1668-p2000-revcam.dtsi`, `Kbuild`, `Makefile` | Written new | Yoni Gozman | GPL-2.0-only |
| `modules/p2000_latency.c` | Written new | Yoni Gozman | GPL-2.0-only |
| `../src/kboot_main.c`, `kboot_stub.S`, `Makefile` (`kernel-boot/src/`) | Written new: a module for the stock Linux 3.4 that starts another kernel | Yoni Gozman | GPL-2.0-only |

### The sound I2S driver and the SDK's BD37033 files

Of the originals ported here, `sound/soc/arkmicro/ark1668_i2s.c` has the
least explicit licence. Its header gives only an author, Jack Tang, with an
address at ASTRI (the Hong Kong Applied Science and Technology Research
Institute). It has no copyright line and no licence text. Its only licence
statement is `MODULE_LICENSE("GPL")`. I treat it as GPL for three reasons:
that declaration, its publication inside a GPL-2.0 kernel tree, and the fact
that it is a loadable module built against the kernel's GPL-only interfaces.
If ASTRI or ArkMicro says otherwise, I will remove the port (`src/sound-arkmicro/ark1668_i2s.c`)
and write the I2S driver new from the register descriptions.

The same SDK directory has `BD37033.h`, the header for a ROHM BD37033 sound
processor. It says "Proprietary and Confidential Information", property of
ASTRI. Its driver, `BD37033.c`, has no header and declares
`MODULE_LICENSE("GPL")`. OpenP2000 uses neither file. No file here includes or copies them. `k612/tools/bd37033ctl.c` is written new: it uses the
chip's register numbers, which are facts about the chip, and the start-up
sequence observed in the stock kernel. It is not part of a release image.

## Device trees

| File | Origin | Licence |
| --- | --- | --- |
| `k612/ark1668-p2000-spike.dts`, `ark1668-p2000-spike-i2cgpio2.dts`, `ark1668-p2000-install.dts`, `install/ark1668-p2000-install-*.dts`, `perf/ark1668-p2000-spike-perf-pmu.dts` | Written new, self-contained. Addresses, interrupt numbers and clock rates are facts about the chip, taken from `arch/arm/boot/dts/ark1668.dtsi` in the 4.19 tree and from the running unit | GPL-2.0-only |
| `k419/ark1668_p2000_diag.dts` | Written new; it includes `ark1668.dtsi` and `ark1668-pinctrl.dtsi` of the 4.19 tree when it is built there | GPL-2.0-only |

## Patches for Linux 6.12 (`k612/patches/`)

A patch is under the licence of the files it changes. Text that a patch adds
to an upstream file is Copyright (C) 2026 Yoni Gozman unless the row says it
was taken from another source.

| Patch | Changes | Origin |
| --- | --- | --- |
| `0001-ark1668-lcdfb-linux-6.12.patch` | The 4.19 tree's LCD controller driver `drivers/video/fbdev/arkmicro/ark1668_lcdfb.c`, `ark1668_lcdc_funcs.c`, `ark1668_lcdc.h` (author "Sim", "Licensed under GPLv2 or later") | Port to the 6.12 interfaces, as a patch. The driver's files are not stored here: the build reads them from the 4.19 tree at the pinned commit, applies `k419/patches/0002`-`0004`, then this patch and `0010`. The originals keep their notices |
| `0010-ark1668-lcdfb-dmabuf-import.patch` | The same driver and `ark_lcdc_common.h` | New feature (dma-buf import), written new |
| `0002-amba-pl011-p2000-rx-only.patch`, `install-mcu-tx-gate.patch` | `drivers/tty/serial/amba-pl011.c` (ARM Ltd, Deep Blue Solutions, and others) | Written new |
| `0003-media-hantro-ark1668-g1-h264.patch` | `drivers/media/platform/verisilicon/` (Hantro driver), new file `ark1668_vdec_hw.c` | Written new. The clock gate bits and the register-write order follow `hx170dec.c` and the device tree of the 4.19 tree |
| `0004-serial-imx-ark1668-uart.patch`, `0012-serial-imx-ark1668-rx-dma-and-rx-trigger.patch` | `drivers/tty/serial/imx.c`, `Kconfig` | Written new. Divider and FIFO values are those the 4.19 tree's `ark_hsuart.c` programs and the stock kernel was observed to use |
| `0005-bluetooth-hci_h5-rtl8761btv.patch`, `0011-bluetooth-hci_h5-ratelimit-and-count-rx-errors.patch` | `drivers/bluetooth/hci_h5.c`, its binding | Written new |
| `0006-usb-musb-host-ark1668-vendor-tx-rx.patch` | `drivers/usb/musb/musb_host.c`, `musb_core.h` (Mentor Graphics, Texas Instruments, Nokia, MontaVista) | Port: the host-side differences of the 4.19 tree's `musb_host.c` from upstream 4.19, put behind a quirk. Those differences are ArkMicro's, in files that carry the upstream notices only |
| `0007-usb-musb-musbhsdma-ark1668-channels.patch` | `drivers/usb/musb/musbhsdma.c` (Mentor Graphics, Texas Instruments) | Port of the 4.19 tree's differences in `musbhsdma.c`, behind the same quirk |
| `0014-usb-musb-host-ark1668-wired-debug-trace.patch`, `0015-usb-musb-host-ark1668-schedule-on-large-fifos.patch` | `drivers/usb/musb/musb_host.c`, `musb_core.c`, `musb_core.h` (Mentor Graphics, Texas Instruments, Nokia, MontaVista) | Written new for wired CarPlay (0014: a rate-limited debugging trace, still in the image; 0015: `ark_bigfifo`, set by `openp2000-carplay`). 0015's starting value follows the 4.19 tree's `best_diff` change |
| `0009-dmaengine-dw-ark1668-variant-and-cyclic.patch` | `drivers/dma/dw/`, `include/linux/dma/dw.h` (Atmel, ST Microelectronics, Intel) | Mostly written new (a variant for the ARK1668, cyclic transfers on the current API). The request-line and configuration values come from the 4.19 tree's `ark-dma.h` and DMA changes and from the stock kernel's platform data |
| `0008-wifi-rtw88-usb-keep-rx-urb-on-alloc-failure.patch` | `drivers/net/wireless/realtek/rtw88/usb.c` (Realtek) | Written new |
| `0013-wifi-rtw88-usb-copy-rx-frames-and-reuse-rx-buffers.patch` | `rtw88/usb.c`, `usb.h` | Backport of two upstream changes from Linux 6.14 by Bitterblue Smith, adapted (the patch text lists the differences) |

## Patches for the 4.19 tree (`k419/patches/`)

The 4.19 stage builds the 4.19 tree itself, with these patches. It was the
first step and is kept for reference; an OpenP2000 image does not contain it.

| Patch | Changes | Origin |
| --- | --- | --- |
| `0001-rtl8811cu-own-kconfig-symbol.patch` | The Makefile of the Realtek out-of-tree Wi-Fi driver in the 4.19 tree | Written new (build fix) |
| `0002`, `0003`, `0004-ark1668-lcdfb-p2000-*.patch` | `drivers/video/fbdev/arkmicro/ark1668_lcdfb.c` | Written new. The register values named in `0002` were read from the running unit |
| `0005-ark-uart-p2000-rx-only.patch` | `drivers/tty/serial/ark_uart.c` (ARM Limited, Deep Blue Solutions, ST-Ericsson; ArkMicro's copy of `amba-pl011.c`) | Written new |

`k419/tools/*.c` and `k612/tools/*.c` are the project's own programs, each
under the licence its header names. `k419/tools/h264test.c` was a research
tool for the 4.19 stage: it was built and linked on my own unit against the
original system's decoder library, to test the hardware decoder. That
combination was never distributed and is not part of any image; this
repository holds only its source, and neither the library nor a binary of
the test.

## Data from the original system

Some values could only come from the unit as it was delivered. They are facts
about the hardware and its set-up, stated here so that nobody has to guess.

| Where | What | How it was obtained |
| --- | --- | --- |
| `k612/src/revcam/rn6752-tables.h` | The register initialisation tables for the RN6752 video decoder: pairs of register number and value, for each chip variant and video format | Copied byte for byte from the data section of the stock kernel by `gen-rn6752-tables.py`, using the symbol addresses of that kernel. The stock kernel is a GPL-2.0 work; the 4.19 tree publishes tables of the same kind in source form, four of which differ from what this unit's kernel writes, which is why the unit's own values are used |
| `k612/src/ark1668-coldboot.c` and the `coldboot` node of `k612/ark1668-p2000-install.dts` | Values of clock gate, reset, pin multiplexer, UART and display registers | Read from the registers of the running unit after the original system had started (`k612/research/cold-boot-contract.md`). The code that applies them is new |
| The cache node of `k612/ark1668-p2000-install.dts` | The PL310 L2 cache settings (auxiliary control value, latencies, prefetch) | Read from the running unit and confirmed by reading the stock kernel's machine code for its cache set-up (`k612/research/l2-cache-cold-boot.md`) |
| `k612/src/revcam/ark1668-p2000-revcam.dtsi`, `ark-revcam.c` | I2C bus pins, decoder address, GPIO numbers, timing | Read from the stock kernel's platform data and machine code, and from the 4.19 tree's device tree |
| `k612/nand/ark_nand_ro.c` | Partition offsets and the on-flash page layout | Read from the unit's flash and from the stock kernel's behaviour (`k612/research/nand-driver-port.md`, `persistent-state.md`) |
| `k612/patches/0009`, `0004`, `0012` | DMA request lines, UART divider and FIFO values | The 4.19 tree, and observation of the stock kernel |

No source code of the vendor's system was available to me, and none is
included. The stock kernel was examined as a binary; what was taken from it is
the data above (register values and the RN6752 tables), not code.

## The MCU protocol

The head unit's microcontroller talks to the main processor over a serial
line. What OpenP2000 knows about that protocol (frame format, key codes, the
ready message, the equaliser frames) comes from observing the line on the
my unit and from analysing the original software for the sole purpose of
making independently written software work with the same hardware. The
programs that speak it (`k612/tools/p2000-mcu-ready.c`, `openp2000-dsp.c`,
`k419/tools/mculisten.c` and the user interface) are written new. No vendor
code, and no MCU firmware, is included in this repository or in an image.
