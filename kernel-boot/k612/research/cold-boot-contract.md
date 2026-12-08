# The cold-boot contract: Linux 6.12 started by the vendor U-Boot instead of kboot

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Date: 2026-12-06. Offline work only: nothing was sent to, read from or written on
the unit, and no kernel was built. Labels: **[V]** verified in a file (path:line,
or a run address in a binary), **[I]** inference, **[U]** unknown.

Until now 6.12 was only started by kboot from the running stock Linux 3.4
(`kernel-boot/unit.sh:481-488`, `shutdown=0`: no device shutdown), so it
inherited stock's clocks, pad mux, display, UART and USB state, a command line
and a carry archive. Flashed into the kernel partition it is started by
U-Boot 2012.10 (`nandboot=run setbootargs ; bootnand`). This note lists every
difference found in the files and how each is closed.

**Sources.**

| Short name | What |
| --- | --- |
| U-Boot | `uboot.bin` (sha256 `4096889a…6601f8`) from the vendor update package `vendor-update-v20221121.zip` (not in this repository), disassembled with `arm-linux-gnueabihf-objdump -D -b binary -marm --adjust-vma=0x30000` (image `p2000-k419:0.3`). Addresses below are **run addresses** (file offset + 0x30000). |
| stock Image | `kernel-boot/build/vendor/Image` (ignored; VA = file offset + 0x80008000), same objdump. A scan for loads/stores through a register that holds 0xF63000xx (the sys block's static mapping); it does not see accesses through computed addresses, so "stock never writes X" is **[V-scan]**: true for direct accesses only. |
| live dumps | In the main checkout's ignored `validation/` (worktree `limcet-p305-kernel-upgrade-52107e`): `kboot-20261116/lcdc-regs-live.txt` and `lcdc-regs-before-start2.txt` (LCDC and sys block, read under 4.19 right after a kboot jump, before its LCD driver ran: stock's state), `hw-survey-20261116/{arkdata.bin,U-boot-Env.bin}`, `stage2-board-20261119/board.md` (stock board code, tag [C] there). Also `kernel-boot/build/k612/logs/audio-step1-regs.txt` (sys and GPIO under 6.12 after kboot). |
| Limcet pad table | `.local/research/linux-arkmicro/linux/drivers/pinctrl/pinctrl-ark.c:39-173` (pad n = table index n; the stock table agrees: `board-tables.txt:61-62`). |

Files made with this note: `kernel-boot/k612/ark1668-p2000-install.dts`,
`kernel-boot/k612/src/ark1668-coldboot.c`, `kernel-boot/k612/install/config.fragment`.
The C file passed only a syntax check against stub headers; it has **not** been
compiled against 6.12 (the build owner's W=1 build is the check). The device
tree compiles with `cpp | dtc` (8,680 bytes; only the spike's four old warnings).

## 0. Decisions in one place

- **Command line: fixed in the image.** `CONFIG_CMDLINE_FORCE=y` with
  `console=tty0 loglevel=8 mem=180M rdinit=/init oops=panic fbcon=font:VGA8x8 cfg80211.ieee80211_regdom=AU ark1668_lcdfb.boot=0`.
  U-Boot's stock bootargs never reach the kernel.
- **`CONFIG_ARM_ATAG_DTB_COMPAT` off.** U-Boot's ATAG_MEM is 64 MiB and its
  ATAG_CMDLINE is stock's; neither may touch the appended device tree.
- **Hardware state: brought to stock's recorded values before any driver
  probes**, by `src/ark1668-coldboot.c` from a table in the install device
  tree. Every entry is a no-op on stock's state (checked against the dumps by
  script, except OSD1's address, which is moved on purpose), so a kboot run of
  the install image is a rehearsal: any "changed" line there is a table error.
- **First sign of life: a green stripe, then the kernel log on the screen**,
  on U-Boot's own OSD1 buffer (0x0B400000), with the LCD driver still deferred.
- **No secrets in the image or repo.** A cold start has no carry archive, so
  no Wi-Fi, SSH or CarPlay configuration until the user provisions one
  (section 3). The first cold boot should not depend on it.

## 1. Boot protocol

| Item | U-Boot does | kboot did | Consequence / change | Conf. |
| --- | --- | --- | --- | --- |
| Load address | `nand read 0x1000000 <kernel off> <kernel_size>; bootz 0x1000000` [V U-Boot 0x3222c] | image placed at 0x1000000 [V `kernel-boot/k612/README.md:46`] | Same address. Decompressed kernel ends at 0x00BC0648 [V `build/k612/System.map`: `_end c0bc0648`], below the image: no overlap. `kernel_size` is set by the updater to the file size, so the appended DTB is read too [V `uboot-recovery.md:580-582`]. | high |
| Entry state | interrupts off, I/D caches and MMU off (`cleanup_before_linux` 0x30888: 0x31d70, 0x32020, 0x320e8); `usb stop` is software only (0x3d2a4; the platform stop 0x545ac is `bx lr`) [V] | `soft_restart`, no device shutdown | USB controller, LCD, GPIOs stay as U-Boot used them; our drivers reset what they own (MUSB soft reset, timer, VIC). | high |
| r0/r1/r2 | r0 = 0, r1 = 4200 (`movw r1,#4200` 0x31880, `machid` env can override 0x3195c), r2 = `bi_boot_params` = 0x100 (0x67cd0) [V 0x3199c-0x319ac] | `mach=4200`, ATAGs at 0x100 [V `unit.sh:427`, `kboot_main.c:38`] | Same. The machine ID is irrelevant with a device tree. | high |
| ATAG list | CORE (size 5), CMDLINE (= env `bootargs`), MEM, [INITRD2 never], then three vendor tags 0x41000403/4/5 (a word, the build tag, 536 bytes of display parameters), NONE [V 0x31b18-0x31c5c, 0x319e8-0x31b08] | CORE, MEM 180 MiB, CMDLINE, INITRD2 (carry) [V `kboot_main.c:422-453`] | Vendor tags would be skipped by `atags_to_fdt` [I]; made irrelevant by turning the compatibility code off. | high |
| **Memory size** | **ATAG_MEM = 0 + 64 MiB**: `gd->ram_size = 0x4000000` (0x67cbc), copied to `bi_dram[0]` (0x30a0c) and into the tag (0x31bd0-0x31bdc) [V]. Stock survives on `mem=180M` in its bootargs. | ATAG_MEM = 180 MiB | With `ARM_ATAG_DTB_COMPAT` on, `/memory` would become 64 MiB and the CMA pool at 0x04000000 would lie outside RAM. **Off** in `config.fragment`; the DTS node (0..0x0B400000) stands; `mem=180M` repeated on the command line. Physical DRAM is at least 0x0E200000 + (U-Boot decodes the logo at 0x0E000000/0x0E200000 and shows it from 0x0BE00000, 0x68cb4-0x68cb8, 0x68490) [V], so 256 MiB [I]. | high |
| **Command line** | unit env: `console=ttyS0,115200n8 mem=180M earlyprintk=serial loglevel=3 lpj=2285568 ubi.mtd=6 root=ubi0:rootfs rootfstype=ubifs rootwait ro mtdparts=… screen=0` [V `hw-survey-20261116/U-boot-Env.bin`, `docs/evidence/ssh-supervisor-live-update.json:41-42`] | `console=tty0 loglevel=8 rdinit=/init oops=panic fbcon=font:VGA8x8 cfg80211.ieee80211_regdom=AU ark1668_lcdfb.boot=0 kboot=1` [V `unit.sh:100`] | With today's `…_CMDLINE_FROM_BOOTLOADER` stock's line would **replace** ours: `console=ttyS0` only (no such driver: no kernel messages on the screen, no `/dev/console` for init), `loglevel=3`, `lpj=` for another kernel, no regulatory domain, LCD driver probing at boot (untested, `docs/KERNEL_612.md:1036`). **`CMDLINE_FORCE`**, string in section 0. `root=`/`rootwait` would have been harmless (built-in `/init`) [I]. | high |
| Device tree | none passed (`bootz` has no FDT argument) [V `uboot-recovery.md:385`] | none | `ARM_APPENDED_DTB` (kept, asserted). The install DTB is built from `ark1668-p2000-install.dts`. | high |
| L2 cache | never touched: no reference to 0x70000000 in the image, the outer-cache hook 0x30730 is `bx lr` [V] | whatever 3.4 left (6.12 printed `AUX_CTRL 0x2e020000`, `logs/livi-first-start-kmsg.log:34`) | 6.12 enables the PL310 itself from the reset state with the reset AUX value (`l2c_aux_mask = ~0`, `src/mach-arkmicro/ark1668.c:17`) [I]. Possibly without instruction prefetch (a speed detail). The first boot log shows the AUX value. | medium-high |
| Timer, VIC | timer 0 running with prescaler 83 (0x30528); `VICINTENABLE` of the high VIC = 0x680 (0x67d20) [V] | stock's | Our timer driver zeroes TCTL/TPRS first; mainline `irq-vic` masks everything at init [I]. | high |
| Watchdog | not armed: the only writes to 0xE4B00000 are in `reset_cpu` (0x30600-0x30624) [V] | not armed (`docs/vendor-system/MCU.md` "Watchdog") | Nothing. The MCU does not react to SoC silence either (`docs/vendor-system/MCU.md:146-150`). | high |
| Size | updater checks nothing [V `uboot-recovery.md:68-71`] | 7 MiB limit | Build owner's 0x3E0000 limit. This work adds about 3 kB of code and 1 kB of device tree [I]. | n/a |

## 2. Hardware state: gap table

"6.12 today" = the spike drivers as built. "Change" refers to the `coldboot`
node of `ark1668-p2000-install.dts` unless it says otherwise. Sys block =
0xE4900000, LCDC = 0xE0500000.

| Item | After U-Boot | After stock Linux | What 6.12 does today | Change | Conf. |
| --- | --- | --- | --- | --- | --- |
| PLLs, CPU/AHB/APB dividers (sys 0x40, 0x14C-0x158) | U-Boot never writes them (no store to those offsets) [V]. So they are Nboot's. | `0x40 = 00042285` [V live]; stock Image has no direct write either [V-scan]. APB 81 MHz, AHB 162, CPU 690 MHz read by 4.19 (`kernel-boot/README.md:335-338`). | Fixed 81 MHz timer clock, 24 MHz crystal, 240 MHz I2S base in the DTS; nothing programmed. | None; `sys` dump logs 0x40 and 0x140-0x158 for the record. If Nboot's values differed from stock's, time would run wrong (visible in the heartbeat) [I]. | medium-high |
| Clock gates (sys 0x44, 0x48, 0x4C, 0x50) | Only `0x50 \|= 0x10` (LCD) [V 0x6e06c]. Everything else is the reset value [U]. | all four `FFFFFFFF` [V live]. Stock writes only the decoder's bits (0x80309af4…) [V-scan], so the rest is reset state [I]. | hantro and hx170dec only *check* the decoder gates and refuse to probe if one is clear; no driver sets any gate. | All four ORed to `FFFFFFFF`. | high that it is harmless; medium that it is needed |
| Soft resets (sys 0x74, 0x78) | usb0: bits 5 and 6 of 0x74 pulsed (0x54570); MMC: 0x74 bits 16, 29 and 0x78 bit 3 pulsed (0x42a88-0x42acc) [V]. usb1 untouched. | `0x74 = FFFFFFFF`, `0x78 = FFFFFFFB` [V live] | MUSB glue pulses 0x74 bit 5 (usb0) and 0x78 bit 6 (usb1) only. | Both registers brought to stock's value (bit 2 of 0x78 untouched). | medium-high |
| Video decoder clock (sys 0x64) | never written [V] | `002101DE`: source 1, divider 2, written by the stock kernel (0x80309b5c) [V live, V-scan] | Nothing (hantro has a nominal fixed clock). | `[22:16] = 0x21`. | medium-high |
| UART/I2S clock select (sys 0x6C) | never written [V] | `00080000`: bits 17..8 clear = crystal for uart4/uart5; stock `clock_init` clears bits 0, 2 (I2S) [V live, `board.md:97`] | I2S driver clears bits 0/2 itself; `imx.c` assumes the crystal. | Bits 17..8 cleared. | high |
| Panel clock (sys 0x54, 0x60, 0x70) | From arkdata (`CLKSource=1 CLKDIV1=8 CLKDIV2=1 CLKPolarity=0`, `hw-survey-20261116/arkdata.bin`): `0x54 = (old & FF07F800) \| 8<<19 \| 0x800000 \| 5 \| 1<<7 \| 1<<4`, `0x60[27:24] = 4`, `0x70` bit 16 = 0 [V 0x6e07c-0x6e0f0] | `0x54 = 58C10095`, `0x60 = 04100001`, `0x70 = 0` [V live]: exactly those fields | LCD driver writes only 0x70 bit 16; its clock is a fixed 40.5 MHz node. | LCD fields of 0x54 and 0x60 asserted (expected: nothing to change). | high |
| LCD pads (sys 0x1C0-0x1CC) | `11111111` ×3, `0x1111` [V 0x6e050-0x6e064] | same [V live] | Reads and reports 0x1C0 only. | Asserted. | high |
| LCD timing, enable | Programmed from the same arkdata as stock (TIMING0/1/2, CONTROL = `(old & 0x2C0) \| 0x03600001`, Y2R constants `1A916D2A`/`1D12E060` equal to the live dump) [V 0x6e0f4-0x6e1b8]. The logo is visible, so the panel runs. | TIMING `00F0243B / 402884FF / 00477C04` before any driver, CONTROL `03600081` [V `lcdc-regs-before-start2.txt`] | The LCD driver reprograms TIMING0-2 and CONTROL when it is started (proven after stock). | None. | high |
| **Boot framebuffer (console before the LCD driver)** | OSD1: ARGB8888 (format 6), panel size, **address 0x0B400000**, buffer zeroed; enabled unless the updater ran this boot. OSD2: the logo at 0x0BE00000, enabled [V 0x688d0-0x68950, 0x68db4-0x68dbc, 0x6c500-0x6c544: CONTROL bit 7/8/9 = OSD1/2/3]. | OSD1 at **0x0B658000** (panned), `OSD1_CTL = 000260FF`, CONTROL `03600081` (OSD2 off) [V live] | Console on simplefb at 0x0B658000, copied to 0x0B400000 by init every few seconds (`initramfs/init:46`). | One simplefb at 0x0B400000; `lcdc` block: OSD1 address, size, position, `OSD1_CTL = 000260FF`, layer priorities 0x60-0x6C and CONTROL bits 9..6 = `0010` (OSD1 only), all stock's values. simplefb writes alpha FF [I, mainline `simplefb_setcolreg`], so text is opaque in either blend mode. | medium-high |
| Layer priorities (LCDC 0x60-0x6C) | set by U-Boot's panel init (0x6cedc, 0x6d0cc) [V]; values not derived | `03000204 / 00033001 / 03020100 / 00033004` [V live]; the LCD driver never writes them (no `lcd-priority`) | inherited | Written to stock's values, so CarPlay video and UI layers stack as proven. | medium |
| Backlight | GPIO 33 driven high (0x6c8b8-0x6c8d4); the `backlight=30` env value is only passed on in the vendor ATAG; the three PWM pad routines (0x6c7f8, 0x6c818, 0x6c83c) have no caller [V] | GPIO 33 output high [V `audio-step1-regs.txt:36-41`]; brightness by the SoC PWM (`docs/vendor-system/SETTINGS.md:112`), pad 79 on function 1 [I from `0x1E4 = 3F140000`] | no PWM, no backlight code | None: the screen is lit as during the logo [I]; brightness cannot be changed and is U-Boot's level, not the user's setting. Pad 79 is deliberately left alone (muxing it to an idle PWM could turn the light off). | medium |
| usb0 (stick): controller, PHY, VBUS | Controller reset and started by the updater's `usb start` at every boot; GPIO 126 and 99 high, 76 low (0x67c2c-0x67c58, `uboot-recovery.md:130-132`) [V]. U-Boot's GPIO helpers do not touch pad mux (0x6916c, 0x6921c) [V]. | port in use; `0x1F0` bit 9 (pad 126) = 1, i.e. not GPIO [V live] | Glue: soft reset, VBUS GPIO 126 cycled, ID GPIO 76 low; no PHY or clock write. | Pad 76 forced to GPIO (stock's value). Pad 126 left as found: the port works with it either way (stock: pad function; U-Boot: GPIO high) [I]. | high |
| usb1 (Wi-Fi chip) | never initialised; GPIO 117 (its VBUS) is only driven by the manual `usb power` subcommand (0x39a48-0x39a94), which the boot path does not run; no literal 0xE0400000 in the image [V]. So 117 and 1 are inputs after reset [I]. | powered, `0x1F0` bit 0 = 0 (pad 117 GPIO), 0x78 bit 6 released [V live] | Glue pulses 0x78 bit 6, drives GPIO 117 high after a 10 ms low, GPIO 1 low. | Pad 117 and pad 1 forced to GPIO; gates and resets as above. The chip is powered for the first time by our glue, not re-enumerated. | medium |
| **MCU UART (uart2, 0xE8000000)** | **Not set up.** The routine exists (0x6eedc: pads `0x1E0[11:8] = 5`, IBRD 13, FBRD 1, LCR_H 0x70, CR 0x301) but its only callers (0x6ef5c, 0x6f004) have no caller and no pointer in the image [V]. | 115200 8N1, enabled, set by stock userspace termios (`docs/vendor-system/MCU.md:111-116`); `0x1E0 = 000A5555` [V live] | `arm,sbsa-uart` + `p2000,rx-only`: the driver writes only interrupt registers (`mcu-ready-and-restart.md` section 2). | `sys`: pads 66/67. `uart2` block: off, IBRD 13, FBRD 1 (24 MHz / 16 / 115200), LCR_H 0x70, ICR, **CR 0x201** (enable + receive; transmitter off, matching rx-only). Skipped when CR already has 0x201 (after kboot). The sequence is U-Boot's own console set-up (0x5309c-0x530ec) [V]. For the 13/59 sender the last value must become 0x301 and rx-only must go: the user's decision. | medium-high for receive |
| MCU ready flag | MCU just started: flag clear, **no key events** until 13/59 (`docs/vendor-system/MCU.md:140-143`) | set by stock | receive-only | Not closed here: `mcu-ready-and-restart.md`. Until then the UI gets no keys after a cold start. | certain gap |
| Bluetooth: enable GPIO 91, UART pads 123/124 | GPIO 91 output low, 122-125 outputs low (0x67bfc-0x67cb8); then MMC init sets `0x1EC[11:0] = FFF`, which muxes pad 91 (bit 6) and pad 95 (bit 10) **away from GPIO**, at every start (0x42a44-0x42a80, called twice from `board_mmc_init` 0x67d4c/0x67d60) [V]. `0x1F0` bits 6/7 never written. | `0x1EC = 00000BBF` (bits 6, 10 clear: stock's `gpio_request` remuxes), `0x1F0` bits 6/7 = 1 from the stock hsuart board code (`board.md:41-43`) [V live] | `hci_h5` pulses GPIO 91; `imx.c` programs the UART; our GPIO driver has no pad mux (`src/gpio-arkmicro.c`). | `0x1EC` bits 6 and 10 cleared, `0x1F0` bits 6 and 7 set. | medium-high |
| MFi chip: reset GPIO 95, I2C0 pads 70/71 | pad 95 muxed away (above); `0x1E0[19:16]` never written [V] | pad 95 GPIO, driven high by `customer_gpio_init`; `0x1E0[19:16] = 1010` by the stock board code (`board.md:47-55`) | hog drives gpio2 line 31 high (`ark1668-p2000-spike.dts:170`); DesignWare I2C programs its own timing. | Pad 95 to GPIO (before the hog applies), I2C pads set. | medium-high |
| Audio: I2S, DAC | nothing found: no literal 0xE8200000, and 0xE4000000 appears only as a generic address offset (0x6c190…) [I] | I2S pads, `0x1E4[21:20] = 01` (pad 80, stock audio board code, `board.md:81`), NCO, DAC state from stock's last use | I2S driver sets its pads, clock select and NCO per stream; DAC volume register. | Pad 80 set as stock. Whether the DAC needs more analogue set-up than our codec driver does, and whether the MCU-controlled DSP passes SoC audio without stock's commands, is **[U]** (`docs/KERNEL_612.md:196-198`). | low-medium for sound |
| Video decoder (Hantro G1) | The address 0xE0900000 is in a literal pool beside U-Boot's JPEG code (0x71f38, 0x71f4c), so the logo decode probably uses this block and leaves it idle [I]; its clock select 0x64 is never written [V] | clocked, gates on, 0x64 set by stock | hantro's probe checks the gates and uses an interrupt-register abort, no reset | gates + 0x64 above | medium-high |
| GPIO lines not owned by a driver | 34 low (amp enable), 93 low, 99 high, 81 **high**, 5 input, 33 high (0x67be0-0x67cb8, 0x6ec54, 0x6c8b8) [V] | 34 low, 93 low, 99 high, 81 **low**, 0 and 8 outputs high [V `audio-step1-regs.txt:36-41`, `uart5-before-imx.txt`] | untouched | None (meaning of 0, 8, 81 is [U]); the `gpio` block logs all four banks so the cold values are on record. | n/a |
| NAND controller | U-Boot's last read | stock's | no MTD in this kernel | none | n/a |
| Restart | n/a | n/a | none | `watchdog@e4b00000` node for `src/ark-restart` (sibling work). | n/a |

How the pads map (so the table can be re-checked): pad n is index n of the Limcet
table; 62..71 are 2-bit fields of 0x1E0 from bit 0; 72..84 2-bit fields of 0x1E4
from bit 4 (pads 0, 1 at bits 0, 2); 85..116 are bits 0..31 of 0x1EC; 117..127
bits 0..10 of 0x1F0. A field of 0 is GPIO.

**Why "bring it to stock's state" is the right target.** Wherever both sides
could be read, stock's live value is U-Boot's write plus a stock write the board
notes already document: `0x1D0 = 11111111`, `0x1D4 = 22111111`, `0x58 = 0x5C = 0x420`,
`0x1D8 |= 02222222` are U-Boot's (0x67ce0-0x67d1c, 0x42a50-0x42a74) and are in the
live dump unchanged; `0x1EC` is U-Boot's `FFF` minus the two requested GPIOs. So
the unknown part is small, and the table only moves registers our drivers rely
on to values this kernel has already run with.

## 3. Runtime inputs a cold start lacks

| Input | From where today | On a cold start | Secret? |
| --- | --- | --- | --- |
| `WIFI_COUNTRY=AU` | `unit.sh:100`, into the kboot command line | In the forced command line (`config.fragment`): this image is for an AU unit. The parameter is read-only after boot; a generic image would instead need `country_code=` added to the access point's configuration by init [I, not implemented]. | no |
| `CP_HAND=rhd`, dock, DPI, margins, input | env of `unit.sh carplay-612`, or the stick's `p2000-openmmi.conf` | Already the stick file (`initramfs/p2000-autostart:52-91`, `rootfs/p2000-openmmi.conf:9`). Nothing to do. | no |
| LIVI `config.json` | written on the unit by `carplay-config.sh` from the access point's passphrase | Same code in the autostart, but it needs `/carry/hostapd.conf` (`p2000-autostart:187-195`): no carry, no configuration, LIVI not started. | contains the passphrase |
| MCU key FIFO, listener, key map | `initramfs/init:178-190` | Unchanged; works once uart2 is programmed (section 2). Keys still need the MCU ready command. | no |
| Host name, socket buffers, memory reserve | `initramfs/init:127-144` | Unchanged. | no |
| `LCD_BOOT`, `CP_MANUAL`, `p2000.diag=1` | kboot command line | Not available (forced command line). `p2000-autostart.off` on the stick replaces `CP_MANUAL`; a stick file should replace `p2000.diag=1` (section 5). | no |
| **Carry archive** | built under stock by `k419/carry.sh` right before the jump, passed as an initrd | **Absent**: U-Boot passes no initrd and the ATAG path is off. `init` says "no carry archive: no Wi-Fi or SSH this boot" (`init:221-227`). | yes, see below |

### The carry archive, item by item

[V `kernel-boot/k419/carry.sh:31-68,84-96`]

| File in `/carry` | Taken from (stock) | Secret | Cold-start source proposed |
| --- | --- | --- | --- |
| `dropbear` | `/usr/sbin/dropbear` (owner build) | no | Stick image (`p2000-modules.sqsh` `bin/`, next to `hostapd`), built from this repo's SSH payload. |
| `p2000-seed` | `/usr/sbin/p2000-seed` | no | Same; only useful with a seed. |
| `hostkey` | `/data/p2000-ssh/dropbear_ed25519_host_key` | **yes** | per-unit bundle or userdata, below |
| `owner.credential` | `/data/p2000-ssh/owner.credential` (password hash) | **yes** | same |
| `authorized_keys` | `/data/p2000-ssh/owner-keys/authorized_keys`, `/etc/p2000-ssh/authorized_keys` | per unit, public | same |
| `hostapd.conf` | `/tmp/hostapd.conf`, generated at each stock start from `/etc/hostapd/hostapd.conf` (`docs/evidence/wifi-startup-r3.json:18`); holds SSID and passphrase | **yes** | same. Where stock takes the per-unit SSID/passphrase from when it generates the file is [U]. |
| `udhcpd.conf` | `/etc/udhcpd.conf` | no | bundle, or a default in the initramfs |
| `wlan0.addr` | `ifconfig wlan0` | no | bundle, or a default |
| `seed` | 512 fresh bytes of `/dev/urandom` | **yes, single use** | **Not carried.** A static file would be credited again at every boot, which `docs/SSH.md:147,158` forbids. 6.12 seeds itself from timer jitter when a reader blocks [I]; how long `random: crng init done` takes without the seed is [U] and shows in the first log. |

Two sources keep the private items out of the image and the repo:

1. **Stage 1, per-unit bundle on the stick (hook only; needs the user's decision).**
   Under stock, with the stick inserted, a variant of `carry.sh` without the seed
   writes `p2000-carry.cpio` to the stick's top directory. The material goes from
   the unit's userdata to the stick directly, never through the Mac, a log or chat.
   On a cold start init unpacks it into RAM (`/carry`, mode 0700) and continues as
   after a kboot jump. Cost: the host key, the credential hash and the Wi-Fi
   passphrase lie unencrypted on a FAT stick that stays in the car. That is the
   "prepared per-unit USB procedure" of `AGENTS.md` only if the user accepts it;
   if the stick is lost, rotate the host key, the credential and the passphrase.
2. **Stage 2, the unit's own userdata, read-only.** `/data/p2000-ssh` is on the
   `userdata` UBIFS (mtd7). With the read-only NAND driver (`nand/`, run on the
   unit on 2026-11-25) plus UBI/UBIFS modules on the stick, init could read the
   same files and the stock rootfs's `/etc/hostapd/hostapd.conf` without any
   bundle. Open: whether an uncleanly unmounted UBIFS mounts on a read-only
   device, and the module size (`research/nand-rootfs-plan.md` section 5, option B).
   Then delete the stick bundle.

Neither is implemented here. The exact init change for stage 1 is in section 5.

## 4. What the first cold boot shows, with no console

In order, after power-on with the install stick (and the kernel already flashed):

| Time | On the screen | Means |
| --- | --- | --- |
| 0 | boot logo | U-Boot ran `disconfig`. If the upgrade screen appears instead, `update` is still on the stick and the kernel is being rewritten. |
| logo stays for more than about 15 s | | The kernel did not reach its initcalls (bad image, decompressor, timer or interrupt controller). Recover with the recovery stick. |
| a few seconds (XZ decompression) | screen goes black with a **green stripe** along the top | `p2000_coldboot_init` ran: decompressor, device tree, memory, timer, VIC, L2 are alive; the registers are in stock's state; OSD1 shows 0x0B400000. |
| shortly after | kernel log in small type, replacing the stripe | simplefb and the framebuffer console are up. The log starts with the `p2000-coldboot:` lines: every register that U-Boot had left different (`+1ec: 00000fff -> 00000bbf`) and the dumps. |
| about 1-2 s | `===== P2000: Linux 6.12.118-install …`, then a heartbeat every 6 s | init runs; the heartbeat shows timer and USB interrupt counts and the stick state (`init:323-331`). |
| when the stick mounts | `stick: first write done`, `kernel log saved`, `logging to …` | The boot log is in `p2000-diag/runN/kmsg.log` on the stick; at the end of start-up `snap-quiet.txt` (`init:237-292`). |
| with a stick root | LCD driver starts, UI | autostart (`p2000-autostart`); with `p2000-autostart.off` the console stays. |

A panic or oops stays on the screen (`oops=panic`, `PANIC_TIMEOUT=0`, soft-lockup
panic). Nothing restarts the unit by itself.

**Fallback when the stick or its root is missing.** Today init keeps printing
heartbeats ("stick not mounted") for two minutes and then writes one "init
quiet" line and sleeps; a stick inserted later is still picked up within a
minute (`init:294-322`). That is not a hang, but it does not tell the user what
to do. Section 5 asks for a plain banner.

**Recommended first boot:** the install stick with `p2000-autostart.off` and no
carry bundle: only the kernel, the fixups, the console and the stick log are
under test. Read `kmsg.log` on the Mac, compare the `p2000-coldboot` lines with
section 2, then remove the file for the second boot.

## 5. For the build owner

Nothing below was edited by this work.

1. **`install/inner.sh`, device tree.** It copies the spike's DTB as the install
   DTB today (line "cp … ark1668-p2000-spike.dtb /out/ark1668-p2000-install.dtb").
   Instead: copy `/k612/ark1668-p2000-spike.dts` and `/k612/ark1668-p2000-install.dts`
   into `$S/$D/` (the second `#include`s the first, and needs the kernel's cpp
   pass), add `ark1668-p2000-install.dtb` to `$S/$D/Makefile`'s `dtb-$(CONFIG_ARCH_ARKMICRO)`
   line (idempotent: the scratch tree is reused), build
   `arkmicro/ark1668-p2000-install.dtb`, and apply `fdtput … p2000,zimage-sha256`
   to that file. The property `/coldboot` must survive (do not regenerate from
   the decompiled spike).
2. **`install/inner.sh`, the fixup code.** Before the kernel build:
   `cp /k612/src/ark1668-coldboot.c "$S/arch/arm/mach-arkmicro/coldboot.c"` and, if
   not already there, append `obj-$(CONFIG_ARCH_ARKMICRO) += coldboot.o` to
   `$S/arch/arm/mach-arkmicro/Makefile`. No Kconfig symbol: without the device-tree
   node the code returns at once. Build that object once with `W=1` and keep the
   log (it has only been syntax-checked against stub headers).
3. **`install/config.fragment`** is in the format `inner.sh` reads. It turns
   `ARM_ATAG_DTB_COMPAT` off, so **`install/verify.sh:21` must stop requiring it**
   and should instead require: `# CONFIG_ARM_ATAG_DTB_COMPAT is not set`,
   `CONFIG_CMDLINE_FORCE=y`, the exact `CONFIG_CMDLINE` string, `p2000_coldboot_init`
   in `System.map`, and in the decompiled install DTB: `/coldboot` with its four
   children, exactly one `simple-framebuffer` (reg `0x0b400000 0x258000`),
   `watchdog@e4b00000`, memory `<0 0x0b400000>`. A useful extra check: for every
   `sys`/`lcdc` triple, `(stock & ~mask) | value == stock` against the values in
   section 2 (all but LCDC 0x80), which is the script used here.
4. **Initramfs `init` (install variant), carry from the stick.** Replace the
   block at `initramfs/init:221-227` by a function and call it either at once
   (kboot: `/carry` exists) or from `stick_mount`, before `root_up && autostart`:

   ```sh
   carry_start() {
   	if [ -d /carry ]; then
   		say "carry archive present: bringing up Wi-Fi and SSH"
   		(net_up; echo "$?" > /run/p2000-net.status) &
   	else
   		say "no carry archive: no Wi-Fi or SSH this boot"
   		echo none > /run/p2000-net.status
   	fi
   }
   [ -d /carry ] && carry_start		# where the old block was
   ```

   ```sh
   # in stick_mount, after 'say "logging to $d as p2000-diag/run$i"'
   if [ ! -f /run/p2000-net.status ] && [ ! -d /carry ]; then
   	if [ -f /mnt/p2000-carry.cpio ]; then
   		# Per-unit private material: RAM only, contents never logged.
   		(umask 077; mkdir -p /carry.tmp && cd /carry.tmp && cpio -id < /mnt/p2000-carry.cpio) 2>/dev/null
   		if [ -s /carry.tmp/carry/hostapd.conf ] && [ -s /carry.tmp/carry/hostkey ] && [ ! -e /carry.tmp/carry/seed ]; then
   			mv /carry.tmp/carry /carry && chmod 700 /carry && chmod 600 /carry/* && chmod 700 /carry/dropbear /carry/p2000-seed 2>/dev/null
   			say "carry archive taken from the stick (p2000-carry.cpio)"
   		else
   			say "p2000-carry.cpio is incomplete or holds a seed: ignored"
   		fi
   		rm -rf /carry.tmp
   	fi
   	carry_start
   fi
   ```

   The main loop's two-minute limit already covers "no stick, so no status
   file". The stock-side exporter (a `carry.sh` mode that omits `seed` and
   writes to the mounted stick) and whether to allow this at all are the user's
   decision; `make-stick.sh` must then refuse to delete or overwrite the file.
5. **`init`, plain message when there is no stick root.** In the main loop,
   while `/newroot/etc/p2000-root` does not exist, every fifth heartbeat and once
   more when going quiet:

   ```sh
   echo "#### OpenP2000 (Linux $(uname -r)) is running from the unit's flash, but the"
   echo "#### USB stick with p2000-root.sqsh was not found (stick: ${dir:-not mounted})."
   echo "#### Insert the OpenP2000 stick: it is picked up within a minute."
   echo "#### Back to the stock system: switch off, insert the RECOVERY stick, switch on."
   ```

   And in the autostart: if the `ui` step fails after `prep` has unbound the
   console, rebind the vtconsole it unbound (`echo 1 > /sys/class/vtconsole/vtconN/bind`) and print
   `/run/p2000-autostart.status`, so a failed start is not a black screen.
6. **`init`, diagnostics without a command line.** `[ -e /mnt/p2000-diag.on ] && diag=1`
   at the top of `stick_mount`'s success branch (the forced command line cannot
   carry `p2000.diag=1`). In the heartbeat, keep the fixup result on the screen
   for a photo: `dmesg | grep 'p2000-coldboot' | grep -e '->' -e 'as after stock' | tail -n 12 | sed 's/^/  cold: /'`.
7. **`update` hygiene** (`install/p2000-autostart`) runs only inside the
   autostart; with `p2000-autostart.off` (the recommended first boot) `update`
   stays and every cold start re-flashes the same kernel. Either run the hygiene
   step from init regardless of the switch, or say so in `README-stick.md`.
8. **Rehearsal command in `unit.sh`** (owner of that file): a `jump-install`
   that stages `build/k612/install/zImage-install` with kboot and **no** `initrd=`
   (the kernel would ignore it, and the carry would sit unreferenced in RAM) and
   no `cmdline=` dependence. Expected log: every `p2000-coldboot` block
   "N of N as after stock Linux, 0 changed" except `lcdc` (OSD1 address
   `0b658000 -> 0b400000` if stock had panned) and `uart2` "already set up".
   Any other change means the table disagrees with stock: do not flash.
9. **Stick image:** put the owner Dropbear build and `p2000-seed` into
   `p2000-modules.sqsh` `bin/` if stage 1 is accepted, so the bundle needs no
   binaries.

## 6. Still unknown [U]

- Reset values of the clock gates, soft resets, 0x64, 0x6C and the pads U-Boot
  never writes (the first cold log answers this: the `found` dumps).
- Whether Nboot's PLL/divider state equals what was measured after stock
  (nothing in U-Boot or, by the scan, in stock writes it).
- usb1 from reset: PHY and controller were always initialised by stock before.
- OSD1's blend mode and layer order as U-Boot leaves them (overwritten anyway).
- Backlight brightness without the PWM; the meaning of GPIOs 0, 8, 81 and 99.
- DAC analogue state and the MCU-side audio path after a cold start.
- Time to `crng init done` without a seed; where stock's SSID/passphrase come from.
- Whether a `kernel`-only `update` re-flash on every cold start is acceptable
  until the hygiene step has run once.

## 7. What is most likely to break the first cold boot, ranked

1. **Keys do nothing** (MCU ready flag clear after an MCU start): certain until
   the 13/59 sender is enabled. Not a boot failure, but the UI cannot be driven.
2. **No Wi-Fi, SSH or CarPlay** without a carry source: certain by design until
   section 3 is decided. The screen and the stick are the only channels.
3. **Wi-Fi chip on usb1 does not appear** (first power-up and controller start
   from reset state): about 35 % that something is missing. Visible as
   `wlan0 none` in the heartbeat; does not affect the stick log.
4. **Sound**: about 50 % that there is none after a cold start (DAC/MCU path
   never exercised without stock).
5. **Console not visible although the kernel runs** (OSD1 set-up differs in a
   way the `lcdc` block does not cover, or simplefb's region is refused): about
   15 %. The stripe narrows it: stripe but no text = console; neither = earlier.
   The stick log still arrives if USB works.
6. **A fixup hangs the machine** (reading a block whose clock or reset is off
   aborts): about 5-10 %. Order is gates, resets, then uart2/LCDC/GPIO; U-Boot
   itself uses LCDC and GPIO. Symptom: logo stays. The dry-run property and the
   kboot rehearsal do not cover this case, only a cold start does.
7. **Stick not usable from Linux although U-Boot read it** (usb0 after U-Boot's
   session; pad 126 state): about 10 %. Then only the screen reports.
8. **Timer rate wrong** (APB not 81 MHz from Nboot's state): about 10 %; boots,
   but time, delays and USB timeouts are off.
9. **Bluetooth or MFi dead** (pads 91/95/123/124, I2C pads, uart5 clock) despite
   the fixups: about 20 %; shows in the autostart status, not at boot.
10. **L2 cache from reset state**: about 5 %; would be an early, silent hang
    (logo stays).
11. **Boot protocol** (ATAGs, memory size, command line): under 5 % with the
    fragment applied; near certain failure of the console and of memory sizing
    without it.
