# Bluetooth (RTL8761B on the high-speed UART) and MFi (DesignWare I2C) for the 6.12 image: integration package

Date 2026-11-22. Offline work only: nothing here touched the unit (no SSH, no
traffic to 192.168.43.1). Nothing is committed and no existing file was edited;
the integrator applies the pieces listed in section 9.

Follows `bluetooth-audio-mfi.md` (the hardware facts) and turns it into a
merge-ready set: two kernel patches, one device-tree fragment, a config delta,
firmware pins and a test procedure. Every claim carries a label:

- **[B]** verified by building (or running dtc / `git apply` / depmod) in this session.
- **[R]** verified by reading the named source (vendor 4.19 tree `fee2b89e`,
  pristine 6.12.118, or an earlier hardware log named next to it).
- **[H]** hardware-observed by an earlier session (the Limcet/4.19 stage-2 logs
  in the sibling worktree `limcet-p305-kernel-upgrade-52107e/validation/`), re-read, not re-run.
- **[I]** inferred; only the unit can settle it.

Files delivered next to this one, in `patches-proposed/`:

| File | What |
| --- | --- |
| `0004-serial-imx-ark1668-uart.patch` | `imx.c` quirk set + `SERIAL_IMX` selectable for `ARCH_ARKMICRO` |
| `0005-bluetooth-hci_h5-rtl8761btv.patch` | one `of_match` row (optional, see 4) |
| `bt-mfi.dtsi-fragment` | the device-tree nodes, to append to `ark1668-p2000-spike.dts` |

## 0. Verdict

| Question | Answer |
| --- | --- |
| Can mainline `imx.c` drive the ARK high-speed UART **unchanged**? | **No, not as it stands.** Every register offset and bit matches [R], but (a) `SERIAL_IMX` is not selectable without `ARCH_MXC`/`COMPILE_TEST` [R], and (b) stock `imx.c` programs values the vendor driver never uses and that are unproven on this silicon: reference divider /7 and UBIR 335 / UBMR 624 at 115200, FIFO levels 8/8, a USR2.WAKE-based RX-flood soft reset that would trigger if that bit is not implemented, and RX/TX completion tests on bits (URXD bit 15, USR2 TXDC) the vendor driver does not read [R]. Patch 0004 removes exactly those, using the register values read back from the running unit [H]. Whether the patched driver works is **not proven** (no hardware run). |
| Port `ark_hsuart.c` instead? | Not first. The vendor driver is the only code proven on this IP [H], but it is 4.19-style (tasklet API, `uart_circ_buf` transmit path that 6.10+ replaced by a kfifo, MCU callback glue) and a port is about a day plus its own bugs. Try the patched `imx.ko` first (a module, one step to unload); port only if it fails the criteria in section 10. |
| Patches needed | 0004 (required). 0005 (optional: the DT lists `"realtek,rtl8761btv-bt", "realtek,rtl8723bs-bt"`, so an unpatched `hci_h5` binds through the second string). I2C: no patch. |
| What built | Full 6.12.118 kernel + DTB with the new config and nodes, then every affected driver rebuilt with `W=1`: **0 warnings, 0 errors**. 13 loadable modules, listed with a load order in 6.4. zImage grows 27 KB. |
| Biggest remaining risk | The BT chip's firmware config enables hardware flow control (data[12]=0x5f) while the board routes only RX/TX; plus the first-ever run of `imx.c` on this IP (register access width, SRST, UCR3 reset value). See section 10. |

## 1. The high-speed UART: vendor driver vs mainline `imx.c`

Sources compared: `ark_hsuart.c` (1,973 lines, commit `fee2b89e`, read through the
`p2000-k419-src` volume) and `ark1668.dtsi` of the same commit, against
`drivers/tty/serial/imx.c` of pristine 6.12.118 [R].

### 1.1 Where they match [R]

| Item | Vendor `ark_hsuart.c` | `imx.c` 6.12.118 | Same |
| --- | --- | --- | --- |
| Offsets | RXD 0x00, TXD 0x40, UCR1..4 0x80..0x8C, UFCR 0x90, USR1 0x94, USR2 0x98, UESC 0x9C, UTIM 0xA0, UBIR 0xA4, UBMR 0xA8, UBRC 0xAC, ONEMS 0xB0, UTS 0xB4 | identical (`imx.c:40-56`) | yes |
| UCR1 | UARTEN b0, RXDMAEN b8, RRDYEN b9, TXDMAEN b3, TRDYEN b13, RTSDEN b5 | same | yes |
| UCR2 | SRST b0, RXEN b1, TXEN b2, ATEN b3, WS b5, STPB b6, PROE b7, PREN b8, CTS b12, CTSC b13, IRTS b14 | same | yes |
| UCR3 / UCR4 | PARERREN b12, FRAERREN b11 / OREN b1, CTSTL b15:10 | same | yes |
| USR1 / USR2 | PARITYERR b15, RTSS b14, TRDY b13, RTSD b12, FRAMERR b10, RRDY b9, AGTIM b8 / ORE b1 | same | yes |
| UTS | RXFULL 0x08, TXFULL 0x10, RXEMPTY 0x20, TXEMPTY 0x40 | same | yes |
| RXD error bits | OE b13, FE b12, BE b11, PE b10 | `URXD_OVRRUN/FRMERR/BRK/PRERR` same bits | yes |
| UFCR | `(TXTL<<10) \| (RFDIV<<7) \| RXTL`, RFDIV = 5 = divide by 1 | `UFCR_RFDIV_REG(1)` = 5<<7 | yes |
| Baud | `ref/16 * (UBIR+1)/(UBMR+1)`, UBIR 15, UBMR = clk/baud - 1 | `ref/(16*RFDIV) * (UBIR+1)/(UBMR+1)` | same formula |
| FIFO depth | 32 | `port.fifosize = 32` | yes |
| IRQ | one line, `request_irq(...)` | single `imx_uart_int` when no tx/rts irq given | yes |
| Aging timer | UCR2 ATEN b3 -> USR1 AGTIM b8, cleared by writing b8 | same | yes |
| Clock | `uartclk = 24000000` hard-coded | `clk_get_rate("per")`, so a 24 MHz fixed clock gives the same | yes with DT |

### 1.2 Where they differ, and what the patch does about it

| # | Difference | Risk | Handling |
| --- | --- | --- | --- |
| 1 | **Baud setup.** Vendor: RFDIV /1, UBIR 15, UBMR = clk/baud - 1 always. Observed live: UFCR 0x4290, UBIR 0xF, UBMR 0xCF at 115200 [H: stage2 `bt-notes.md`]. `imx.c` uses RFDIV up to /7 and a rational pair [B: computed with the kernel's algorithm]: 115200 -> /7, UBIR 335, UBMR 624; 921600 -> /1, 383/624; 1.5 Mbaud -> /1, UBIR 0, UBMR 0. The vendor never writes a /7 divider, a UBIR above 15 or UBMR 0 [R]. | high (wrong baud = silent failure at the very first H5 sync) | Quirk: `div = 1; num = 16; denom = round(uartclk / baud)`: gives 15/207 at 115200 (+0.16 %, as stock) and 15/15 at 1.5 Mbaud (exact), identical to what ran on the unit. |
| 2 | **FIFO trigger level.** Vendor 16/16 (UFCR 0x4290); `imx.c` 8/8 (`RXTL_DEFAULT`). At 1.5 Mbaud a byte is 6.7 us. | medium (overruns cost H5 retransmits) | Quirk: 16/16. |
| 3 | **RX flood detection.** `imx_uart_check_flood()` does a soft reset after 3 RX interrupts without USR2.WAKE (bit 7). The vendor driver never reads WAKE. If the ARK block does not implement it, `imx.c` would flush the FIFO every 4th interrupt during bulk transfers (firmware download). | high if WAKE missing | Quirk: skip the check. |
| 4 | **Receive loop** ends when URXD bit 15 (CHARRDY) is clear; the vendor polls UTS.RXEMPTY and never looks at bit 15. | high if bit 15 is not set by this IP (no data would ever be delivered) | Quirk: `imx_uart_rx_pop()` uses UTS.RXEMPTY, as the vendor. |
| 5 | `tx_empty` uses USR2.TXDC; the vendor uses UTS.TXEMPTY. | low (only close/baud-change paths wait on it) | Quirk: UTS.TXEMPTY. |
| 6 | `imx.c` writes ONEMS = clk/div/1000 at every `set_termios`; the vendor never writes it. | low [I] | Quirk: skip. |
| 7 | Startup enables UCR3 `DTRDEN|RI|DCD`; the vendor never touches UCR3 except the error enables, and the board routes only RX/TX. `imx_uart_int` does not clear RI/DCD deltas, so a floating input could storm. | low [I] | Quirk: skip for ARK. |
| 8 | **Probe** (`imx_uart_probe`) rewrites UCR1 (clears RRDYEN/TRDYEN/IDEN/ADEN/RTSDEN), clears UCR2.ATEN, rewrites **all of UCR3** to `DSR|RXDMUXSEL|ADNIMP` and clears UFCR.DCEDTE. **Startup** does a soft reset (UCR2.SRST low, waits 10 us, restores UBIR/UBMR/UTS), sets UFCR, UCR1.UARTEN, UCR4.OREN, UCR2.RXEN/TXEN/IRTS. | The soft reset flushes bytes the stock system left in the FIFO (useful); if SRST is not implemented the 10 us loop just times out silently and `set_termios` sets the bit again. UCR3.RXDMUXSEL (b2) is 1 in the i.MX reset value 0x0704; the vendor driver never sets it and works, so the ARK reset value is presumably the same. [I] | Not changed. Read UCR3 first (test step 1) and compare. |
| 9 | **Register access width.** `imx.c` uses `readl/writel` everywhere. The vendor reads status with `readl` but writes with `writew` and reads RXD/UTS with `readw`. | unknown whether the ARK block takes 32-bit writes [I] | Cannot be patched around cheaply (would be a `writew` wrapper); this is trigger criterion 1 for the vendor-driver port. |
| 10 | **DMA.** Vendor: RX DMA optional, none configured on this board (PIO) [H]. `imx.c` asks `dma_request_chan("rx")`; without a `dmas` property (and `DMA_ENGINE` is not set in our config [B]) it returns an error and the driver stays in PIO. | none | DT has no `dmas`. |
| 11 | **RTS/CTS.** Only RX/TX are routed (`ark1668-pinctrl.dtsi`: uart5 = bank 3 pins 27/28 [R via the earlier report]). Without `uart-has-rtscts`, `imx.c` strips `CRTSCTS` from every termios and runs with UCR2.IRTS set. The vendor ignores RTS in the same configuration (`CRTSCTS` clear -> IRTS). | none host-side; see section 5 for the chip side | DT has no `uart-has-rtscts`. |
| 12 | Clocks. Vendor enables `uart5clk` (writing the gate registers 0x48/0x50); `imx.c` enables two clocks. With `fixed-clock` nodes both are no-ops, which is what we want: the gate registers read 0xFFFFFFFF live [H]. | none | DT: both `ipg` and `per` = `xtal24`. |

The patched driver is selected by `compatible = "arkmicro,ark1668-uart", "fsl,imx21-uart"`:
a kernel without patch 0004 still binds as plain i.MX21 through the fallback, which
is how to A/B the quirks on the unit [I].

### 1.3 Evidence that the UART block works at all in this configuration [H]

4.19 stage 2 ran this port with the vendor driver, 115200 8E1 then 1.5 Mbaud, PIO,
about one IRQ per 11 bytes, ~120 B each way per cycle, no parity/frame/overrun
errors [H: `k419-stage2-run1-20261120/bt-notes.md`]. Pads (sys 0x1F0 bits 6/7 =
function 1) and the 24 MHz source (sys 0x6C = 0x00080000) are live after stock's
boot and stay that way across the kboot jump [H].

## 2. The DesignWare I2C controller (MFi chip bus)

| Check | Result |
| --- | --- |
| Compatible | The vendor `ark1668.dtsi` node is `snps,designware-i2c` at `0xe4300000` size 0x1000, IRQ vicl 17 [R]. (The vendor's own `i2c-ark.c`, `arkmicro,ark-i2c`, is for the ark1668e DTS and needs a reset controller; not used.) Mainline `i2c-designware-platdrv.c:343` matches `snps,designware-i2c` [R]; `i2c-designware-platform.ko` carries the alias [B]. |
| Same IP generation as what ran | The 4.19 stage-2 image used the DesignWare driver on this node and the device was bound (`/sys/bus/platform/drivers/i2c_designware/e4300000.i2c`) [H: `k419-stage2-run1-20261120/run12/snap-021.txt`]. 6.12 performs the same `IC_COMP_TYPE` check as 4.19 (`i2c-designware-common.c:157-171`), so a probe that passed there passes here [R]. |
| Clock | 6.12's driver needs a `clk` (without one `get_clk_rate_khz` is unset and the SCL count calculation warns) [R: `i2c-designware-platdrv.c:259-275`, `i2c-designware-common.c:590`]. Feed it the 24 MHz crystal, as the stage-2 image did (`clocks = <&xtal24mhz>; clock-frequency = <100000>`) and as the stock driver's own log says (`i2c clk 24 hcnt 78 lcnt 88`) [H]. `pclk` (81 MHz in our DTS) is Limcet's generic default and is *not* what stock/stage 2 used; do not use it. |
| `clock-frequency` | 100000 (must be one of 100k/400k/1M/3.4M or probe fails with -EINVAL; default 400k if absent) [R: `i2c-designware-common.c:197-215,365-391`]. 100 kHz is within MFi limits [I]. |
| Reset | `devm_reset_control_get_optional_exclusive` returns NULL with no `resets` property and no reset controller; deassert/assert on NULL are no-ops [R]. |
| pinctrl | None needed. Pads 70/71 are already I2C function (sys 0x1E0 = 0x000A5555 live) [H]. |
| Config | `I2C=y` (required, see 6.1), `I2C_DESIGNWARE_CORE=m`, `I2C_DESIGNWARE_PLATFORM=m`, `I2C_CHARDEV=m`. Compiled: `i2c-designware-core.ko`, `i2c-designware-platform.ko`, `i2c-dev.ko` [B]. |
| Chip address | 7-bit 0x11 (stock `CARPLAY_I2C_ADDR=0x22` in 8-bit form); LIVI probes 0x10 and 0x11 [R: earlier report]. |
| Reset line | gpio95 = gpio2 line 31, hog output-high. 4.19 stage 2 did exactly this at boot: "GPIO line 95 (apple_encpy_ic_rst) hogged as output/high" and `gpio-95 (apple_encpy_ic_rst) out hi` [H: stage2 snap-021.txt lines 831, 914]. In 6.12 our `gpio-arkmicro.c` touches no pad mux, so the hog only sets direction and level [R]. |

One correction to the earlier report: it left the controller size at 0x100 and
mentioned `COMPILE_TEST` as the way to get `imx.c`; the fragment uses the vendor's 0x1000
and patch 0004 replaces the `COMPILE_TEST` route (enabling `COMPILE_TEST` also makes
unrelated options visible and was not tested).

## 3. Bluetooth stack facts that the DT and config depend on

- Path: `imx.ko` registers the UART; because a child node exists, `serial_core`
  creates a serdev controller instead of a tty node; `hci_uart.ko` (H5 + `btrtl`)
  binds the child. This needs the serdev core **built in**: `SERIAL_DEV_CTRL_TTYPORT`
  has `depends on SERIAL_DEV_BUS != m` [R: `drivers/tty/serdev/Kconfig`]. Hardware
  effect at boot: none; but see test step 2c (the MCU PL011 port also goes through
  the serdev registration path now).
- `hci_h5.c` `h5_btrtl_open()`: 115200, even parity, no flow control; `enable` low 100 ms,
  then high, 500 ms [R: lines 954-985]. `devm_gpiod_get_optional(dev, "enable", GPIOD_OUT_LOW)`
  at probe, so **loading `hci_uart.ko` drives gpio91 low immediately**, i.e. it powers the
  chip off before the sequence above [R: line 858].
- `btrtl` entry for the chip: `IC_INFO(RTL_ROM_LMP_8761A, 0xb, 0xa, HCI_UART)` ->
  `rtl_bt/rtl8761b_fw`, `rtl_bt/rtl8761b_config`, `hw_info "rtl8761btv"`; the stock log
  reports `hci_ver 0a lmp_subver 8761` [R: `btrtl.c:217-224`; stock log per the earlier report].
- `rtl_bluetooth_of_match` has no 8761 row [R: `hci_h5.c:1106-1118`]; patch 0005 adds
  `realtek,rtl8761btv-bt` with the `rtl8723bs` data (`H5_INFO_WAKEUP_DISABLE`: no runtime PM,
  no device-wake line), and the DT lists `realtek,rtl8723bs-bt` as fallback so it also works
  without the patch [B: both aliases are in the built `hci_uart.ko`].
- `h5_btrtl_setup()` hard-fails without the config file because the UART speed (1.5 Mbaud
  = baud entry `0x04928002`) is read from it [R].

## 4. Patches

Both apply with `git apply` to pristine 6.12.118 and together [B: ran in a scratch worktree
of the extracted tarball from the delivered files; also on top of the inner.sh-prepared
tree with patches 0001-0003 applied].

- `0004-serial-imx-ark1668-uart.patch` (67 lines in `imx.c`, one line in `Kconfig`): new
  `ARK1668_UART` device type and `arkmicro,ark1668-uart` match; quirks 1-7 of the table
  above. W=1 clean [B].
- `0005-bluetooth-hci_h5-rtl8761btv.patch`: one `of_match` row and the binding enum entry.
  Optional.

## 5. Firmware

Source: linux-firmware, tag `20261019` (the same tag the build already pins for rtw88).
Downloaded with curl from git.kernel.org in this session [B]:

| File | URL | Bytes | sha256 |
| --- | --- | --- | --- |
| `rtl_bt/rtl8761b_fw.bin` | `https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/rtl_bt/rtl8761b_fw.bin?h=20261019` | 45444 | `4c50dac2714bad1a75944d1b770304fa3fbf84cd898942489c7eb2ef497ad53b` |
| `rtl_bt/rtl8761b_config.bin` | `https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/rtl_bt/rtl8761b_config.bin?h=20261019` | 25 | `6ddeb15f23588053e00cb08d25588bd7cf98d60fa93d9478efcef4ae8064a7ac` |

Both match the hashes in the earlier report. `fw` header: signature `Realtech`, 2 patches;
`config`: one entry at offset 0x000c, length 16, baud word `0x04928002` (1,500,000), and
data[12] = 0x5f [B: parsed].

Use `rtl8761b_*`, not `rtl8761bu_*` (USB variant). Placement: `btrtl` asks for
`rtl_bt/rtl8761b_fw.bin` and `rtl_bt/rtl8761b_config.bin` through `request_firmware()`,
searched under `/lib/firmware` of the **kernel's own root**, i.e. the initramfs,
**not** the chroot at `/newroot` [R: our kernel has `FW_LOADER=y`,
`FW_LOADER_USER_HELPER` off, so there is no fallback loader and no udev involvement; the
lookup uses the init namespace root]. Two ways:

1. Permanent: add to the initramfs list in `inner.sh` next to the rtw88 firmware, fetched and
   hash-checked like it:
   `dir /lib/firmware/rtl_bt`, `file /lib/firmware/rtl_bt/rtl8761b_fw.bin <dl path> 0644 0 0`,
   `file /lib/firmware/rtl_bt/rtl8761b_config.bin <dl path> 0644 0 0` (45 KB, well inside
   kboot's 7 MiB limit).
2. For the first test without a rebuild: put the two files on the stick root image under
   `/lib/firmware/rtl_bt/` and before loading the Bluetooth modules run, on the unit,
   `echo /newroot/lib/firmware > /sys/module/firmware_class/parameters/path` (the overlay at
   `/newroot` is mounted by `init` in the same namespace [R: `initramfs/init:112-129`]).

Chip-side risk: the shipped config's data[12] = 0x5f has bit 2 set, which `btrtl_get_uart_settings()`
reads as "hardware flow control" and `h5_btrtl_setup()` then calls `serdev_device_set_flow_control(true)`;
`imx.c` ignores that on this DT (no `uart-has-rtscts`), but the config is also downloaded to the
chip. Stock's `UART_FLOWCTL=0` runs with the same baud entry and no RTS/CTS wires [R: earlier report], so
this is probably fine; fallback if the chip stalls: clear bit 2 of data[12] (byte at file offset
0x15: `0x5f -> 0x5b`) in a local copy of the config [I].

## 6. Kernel configuration

### 6.1 Delta from the current `inner.sh` base (apply after the existing `scripts/config` block, before `olddefconfig`)

```sh
# Bluetooth over serdev, DesignWare I2C and i2c-dev: only the cores that cannot be
# modules are built in; every driver is a module that is loaded by hand.
$C --enable SERIAL_DEV_BUS --enable SERIAL_DEV_CTRL_TTYPORT     # must be y (see section 3)
$C --module SERIAL_IMX                                          # needs patch 0004, no COMPILE_TEST
$C --enable RFKILL                                              # CFG80211=y forces y; BT wants it
$C --module BT --enable BT_BREDR --enable BT_LE --module BT_RFCOMM
$C --module BT_HCIUART --enable BT_HCIUART_RTL --disable BT_HCIUART_H4
$C --module CRYPTO_USER_API_HASH --module CRYPTO_USER_API_SKCIPHER   # AF_ALG for bluetoothd
$C --enable I2C --module I2C_CHARDEV --module I2C_DESIGNWARE_CORE --module I2C_DESIGNWARE_PLATFORM
```

`scripts/config` upper-cases names; none of these is mixed-case. `I2C=y` is not optional:
with `I2C=m`, `VIDEO_DEV` (media core) drops from y to m [B: first attempt], which would break the
built-in media core and the existing `hantro` module list. Resulting `.config` differences
from the current base (**no option removed or changed away from y**, 43 lines gained) [B]:

```
CONFIG_SERIAL_DEV_BUS=y   CONFIG_SERIAL_DEV_CTRL_TTYPORT=y   CONFIG_SERIAL_IMX=m   CONFIG_SERIAL_MCTRL_GPIO=m
CONFIG_RFKILL=y  CONFIG_RFKILL_INPUT=y
CONFIG_BT=m  CONFIG_BT_BREDR=y  CONFIG_BT_LE=y  CONFIG_BT_LE_L2CAP_ECRED=y  CONFIG_BT_DEBUGFS=y  CONFIG_BT_RFCOMM=m
CONFIG_BT_HCIUART=m  CONFIG_BT_HCIUART_SERDEV=y  CONFIG_BT_HCIUART_3WIRE=y  CONFIG_BT_HCIUART_RTL=y  CONFIG_BT_RTL=m
CONFIG_CRC16=m  CONFIG_CRYPTO_ECC=m  CONFIG_CRYPTO_ECDH=m  CONFIG_CRYPTO_KPP=m
CONFIG_CRYPTO_DRBG=m  CONFIG_CRYPTO_DRBG_MENU=m  CONFIG_CRYPTO_DRBG_HMAC=y  CONFIG_CRYPTO_JITTERENTROPY=m
CONFIG_CRYPTO_RNG=m  CONFIG_CRYPTO_RNG_DEFAULT=m  CONFIG_CRYPTO_HMAC=m  CONFIG_CRYPTO_SHA3=m  CONFIG_CRYPTO_SHA512=m
CONFIG_CRYPTO_USER_API=m  CONFIG_CRYPTO_USER_API_HASH=m  CONFIG_CRYPTO_USER_API_SKCIPHER=m  CONFIG_CRYPTO_USER_API_ENABLE_OBSOLETE=y
CONFIG_I2C=y  CONFIG_I2C_BOARDINFO=y  CONFIG_I2C_HELPER_AUTO=y  CONFIG_VIDEO_V4L2_I2C=y  CONFIG_REGMAP=y
CONFIG_I2C_CHARDEV=m  CONFIG_I2C_DESIGNWARE_CORE=m  CONFIG_I2C_DESIGNWARE_PLATFORM=m
CONFIG_NET_VENDOR_MELLANOX=y      # menu gate that became visible with I2C; selects no code
```

Still true in the result [B]: `COMPILE_TEST`, `DMA_ENGINE`, `PINCTRL`, `HIGH_RES_TIMERS`, `MODVERSIONS`,
`SERIAL_AMBA_PL011_CONSOLE` unset; `VIDEO_DEV=y`, `FW_LOADER=y`, `COMMON_CLK=y`, `DEVMEM=y`, `DEBUG_FS=y`.
The first half of `verify.sh` (config and symbol checks, zImage/DTB) passes on this config; see
section 9 for the three `verify.sh` lines that must change.

Why crypto stays modular: built-in crypto runs the algorithm self-tests at boot (the startup
time priority). `crc16.ko`, `ecc.ko`, `ecdh_generic.ko` are real dependencies of `bluetooth.ko`;
`drbg.ko` is not in its dependency list but `ecc_gen_privkey()` calls `crypto_get_default_rng()`
(`crypto/ecc.c:1586`), which would `request_module()` it, and there is no `modprobe` in the
initramfs, so load it before `bluetooth.ko` [R].

## 7. Device tree

`patches-proposed/bt-mfi.dtsi-fragment` (append after the root node of
`ark1668-p2000-spike.dts`): second `/ { }` block with `aliases { serial1 = &hsuart1; i2c0 = &i2c0; }`,
`xtal24` fixed clock (24 MHz), `hsuart1: serial@e4800000` (`arkmicro,ark1668-uart` + `fsl,imx21-uart`,
irq vicl 28, `clocks = <&xtal24>, <&xtal24>` `ipg`/`per`, no DMA, no RTS/CTS) with a
`bluetooth` serdev child (`realtek,rtl8761btv-bt` + `realtek,rtl8723bs-bt`,
`enable-gpios = <&gpio2 27 0>`), `i2c0: i2c@e4300000` (`snps,designware-i2c`, vicl 17, `xtal24`,
`clock-frequency = <100000>`), and `&gpio2 { apple-encpy-ic-rst-hog {...} }`
(gpio2 line 31, output-high).

[B] compiled with dtc 1.6.1 inside a copy of the current spike DTS (the snapshot taken at the start
of the session): no new warning (the three existing ones are unchanged: the two VIC
`#address-cells` warnings and the `linux,cma` unit-name one), DTB 4747 -> 5550 bytes, the
decompiled tree shows the new nodes with the intended phandles. It also compiled through the
kernel build (`arkmicro/ark1668-p2000-spike.dtb`) [B].

Nothing in it acts at boot except the hog: no pinctrl or clock-gate nodes (there is no driver for them,
so the stock pad and gate settings stay), and the UART, Bluetooth child and I2C controller are only
bound when their modules are loaded. The hog runs when the built-in GPIO driver registers. It is a
no-op if gpio95 is still an output driven high after the jump (read it first, step 1); if it is not,
drop the node and handle the line in a later step.

## 8. Build evidence [B]

Environment: image `p2000-k419:0.3` (gcc 12.2 arm-linux-gnueabihf, dtc 1.6.1), own Docker volume with
the extracted 6.12.118 tarball (sha256 `08308460...1a5a5`), the unchanged ARK preparation steps of
`inner.sh` (lines 38-102: machine, timer, GPIO, MUSB, patches 0001-0003, LCD port), the existing
config block (lines 142-174), then the delta of 6.1, patches 0004 and 0005, and the merged DTS. The
scratch tree is a git repo, which only appends `+` to the module release (`6.12.118+`); the real
`inner.sh` tree has no `.git`, so its vermagic stays `6.12.118 mod_unload ARMv7 p2v8`.

- Full build `zImage arkmicro/ark1668-p2000-spike.dtb modules`: success. zImage 2,254,416 -> 2,281,552 bytes
  (+27,136; the scratch build has an empty initramfs, so only the delta is meaningful);
  vmlinux text +61 KB. The delta is the serdev core, i2c core and rfkill (the rest is modular).
- All affected objects deleted and rebuilt with `W=1` (`drivers/tty/serial/`, `drivers/i2c/`,
  `drivers/bluetooth/`, `net/bluetooth/`, `crypto/`): **0 lines containing "warning" or "error"**,
  then a clean `make modules`. Includes the patched `imx.c` and `hci_h5.c`.
- `modules_install` + `depmod`: the dependency lists below are from `modules.dep`; sizes are the stripped modules.

### 8.1 Modules and load order (each is a separate, approved `insmod` on the unit)

I2C / MFi:

```
drivers/i2c/busses/i2c-designware-core.ko        19848
drivers/i2c/busses/i2c-designware-platform.ko     9304   <- probes the controller (test step 3a)
drivers/i2c/i2c-dev.ko                           10888   <- /dev/i2c-0
```

UART (no Bluetooth driver yet):

```
drivers/tty/serial/serial_mctrl_gpio.ko           8880
drivers/tty/serial/imx.ko                        23972   <- probes hsuart1 (test step 4a)
```

Bluetooth (binds the existing serdev child, powers the chip, downloads firmware):

```
lib/crc16.ko                                      3640
crypto/ecc.ko                                    26096
crypto/ecdh_generic.ko                            8580
crypto/drbg.ko                                   12832   <- not a hard dependency, needed at runtime (section 6.1)
net/bluetooth/bluetooth.ko                      507196
drivers/bluetooth/btrtl.ko                       22416
drivers/bluetooth/hci_uart.ko                    30296   <- loading this drives gpio91 low, then the H5 sequence (step 5)
net/bluetooth/rfcomm/rfcomm.ko                   36496   <- later, for HFP
```

For bluetoothd's AF_ALG use, later: `crypto/af_alg.ko`, `crypto/algif_hash.ko`, `crypto/algif_skcipher.ko`.

Modules are not reproducible across a rebuild of the kernel: always take the `.ko` set from the same
build as the running image.

## 9. What the integrator must change (not done here: another engineer owns those files)

1. `inner.sh`: `git apply` of 0004 (and optionally 0005) next to 0002/0003; the config delta of 6.1;
   `cat`/merge the DTS fragment into the file that gets copied to `arch/arm/boot/dts/arkmicro/`;
   copy the 13 modules of 8.1 with a `load-order.txt` into `/out/modules/btmfi/` (as done for
   `modules/media/`); fetch and hash-check the two firmware files and add them to `initramfs.list`.
2. `verify.sh`: (a) it asserts `CONFIG_I2C` is unset (line "CONFIG_I2C off") which now must be
   `CONFIG_I2C=y` plus `CONFIG_I2C_DESIGNWARE_PLATFORM=m`; (b) the compatible allowlist needs
   `arkmicro,ark1668-uart`, `fsl,imx21-uart`, `realtek,rtl8761btv-bt`, `realtek,rtl8723bs-bt`,
   `snps,designware-i2c` (the single failure it reports today on this tree is
   `snps,designware-i2c`; note its regex `"([a-z0-9,.-]+)"` does not match the multi-string
   `compatible` lines dtc 1.6 prints with `\0`, so `arkmicro,ark1668-uart` and the existing
   `arkmicro,ark1668-vdec`/`on2,ark-vdec` pair are silently not checked); (c) the "exactly one UART described" check
   (`"arm,sbsa-uart"` count) is still true but the allowlist text says "MCU UART" only.
3. `unit.sh`: sub-commands that upload the modules and run the steps below one at a time
   (not written).

## 10. Test procedure for the unit, cheapest first

Every step that changes hardware state is marked **[CHANGES STATE]** and needs its own go-ahead;
the rest are read-only. Nothing below has been run. Registers are read with the initramfs BusyBox
`devmem` (`CONFIG_DEVMEM=y`, no strict devmem) over SSH, so read-only steps 1 and 2 work with
**the image that is already on the unit** for step 1.

**Never read `0xE4800000` (URXD pops the RX FIFO) or the DesignWare `IC_DATA_CMD` (0xE4300010) or
`IC_CLR_*` (0xE4300040-0xE430006C); everything listed below is safe to read.**

### Step 1: read-only, on the current image (no new kernel)

```sh
rd() { printf '%s=%s\n' "$1" "$(devmem $1 32)"; }
# GPIO bank 2 (0xE4600040: MOD, bit set = input; +4: level). gpio91 = bit 27, gpio95 = bit 31.
rd 0xE4600040; rd 0xE4600044
# UART5 (0xE4800000): UCR1..4, UFCR, USR1, USR2, UBIR, UBMR, UBRC, ONEMS, UTS
for o in 80 84 88 8C 90 94 98 A4 A8 AC B0 B4; do rd 0xE48000$o; done
# DesignWare I2C0 (0xE4300000): CON, TAR, SS_HCNT, SS_LCNT, ENABLE, STATUS, COMP_PARAM_1, COMP_VERSION, COMP_TYPE
for o in 00 04 14 18 6C 70 F4 F8 FC; do rd 0xE43000$o; done
```

Success looks like:

- `IC_COMP_TYPE` (0xE43000FC) = `0x44570140` ("DW" component); anything else means the controller is not
  a DesignWare block at this address, or its clock is gated: stop. `IC_COMP_VERSION` non-zero.
- `0xE4600040` bit 31 = 0 (output) and `0xE4600044` bit 31 = 1: gpio95 is still driven high after the jump, so
  the DT hog is a no-op. (If not: drop the hog from the fragment.)
- UART: UFCR (0xE4800090) = `0x4290`-like (RFDIV field = 5); UBIR (0xE48000A4) = `0xF`; UBMR (0xE48000A8) = `0xCF` (115200) or
  `0xF` (1.5 Mbaud) if blueware had finished its download; UCR3 (0xE4800088): note bit 2 (RXDMUXSEL) and bits 9/8
  (DCD/RI); UCR1 UARTEN (bit 0) set if stock left the port open. **Save this dump**: it is the reference for
  step 4b.
- `IC_SS_SCL_HCNT`/`LCNT` = `0x4E`/`0x58` (78/88) if stock programmed them and nothing reset them [I].

A hang or bus error on a read means the block is unclocked: stop, report; do not proceed to any module.

### Step 2: boot the rebuilt image (the existing kboot jump, as approved each time)

2a read-only: `dmesg | grep -i -E 'hog|serdev|gpio|e4800000|e4300000'` (no probe lines for the new
devices yet: the drivers are modules); `cat /sys/kernel/debug/gpio` contains `apple_encpy_ic_rst` as
`out hi`; `ls /sys/bus/platform/devices | grep -E 'e4800000|e4300000'` shows both devices, unbound.

2b read-only: `cat /proc/device-tree/aliases/serial1 /proc/device-tree/aliases/i2c0`; the log
`dmesg | grep -c 'hogged as output/high'` is 1.

2c read-only regression check for the serdev core now being built in: `/dev/ttyAMA0` still exists and
`p2000-mculisten` still logs MCU frames (the MCU PL011 port now passes through serdev registration; it has
no child node, so it must still create its tty). If it does not, stop: that is a kernel-image problem, not a driver one.

### Step 3: I2C / MFi

3a **[CHANGES STATE]** (controller registers: IC_ENABLE off, timing counts, IRQ unmasked; no bus traffic):

```sh
insmod i2c-designware-core.ko && insmod i2c-designware-platform.ko
dmesg | tail          # no "Unknown Synopsys component type", no "timeout while trying to abort"
cat /sys/class/i2c-adapter/i2c-0/name      # "Synopsys DesignWare I2C adapter"
```

Success: adapter `i2c-0` exists (the `i2c0` alias gives the stock number) and `cat /proc/interrupts` shows
IRQ for `e4300000.i2c` with count 0. Failure strings and meaning: `Unknown Synopsys component type`
= not a DW block / clock gated; `... is unsupported, only 100kHz...` = bad `clock-frequency`.

3b **[CHANGES STATE]** `insmod i2c-dev.ko` (creates `/dev/i2c-0`; no traffic).

3c bus traffic, no write to the chip's state (reads, may NACK while the chip is busy): do **not** run a full
`i2cdetect` scan (other devices share the SoC; the touch controller at 0x5d exists on stock). Read the two candidate
addresses only, retrying a few times:

```sh
for a in 0x10 0x11; do for i in 1 2 3 4 5; do i2cget -y 0 $a 0x00 b && break; sleep 0.1; done; done
```

Success: one address returns a byte (device version register) instead of `Error: Read failed`; expect 0x11 [R: earlier
report]. Both NACKing five times: check IC_TX_ABRT_SOURCE via `dmesg`, the reset line (`out hi`), and compare timing
(step 1 counts vs. 6.12's), then stop.

### Step 4: UART, before the Bluetooth driver exists

4a **[CHANGES STATE]** (writes UCR1/2/3 and UFCR once at probe; the port is not started yet):

```sh
insmod serial_mctrl_gpio.ko && insmod imx.ko
dmesg | tail    # "e4800000.serial: ..." no error; no tty node (the serdev child owns it)
grep -i -E 'e4800000|imx' /proc/interrupts    # count 0 and not rising
```

Success: driver bound (`ls /sys/bus/platform/drivers/imx-uart` shows `e4800000.serial`), no
"failed to get ... clk" / "failed to get alias id" (those mean the DT is wrong), interrupt count stays 0.
A rising count with nothing connected would be the RI/DCD storm of difference 7: unload.

4b read-only: repeat the UART dump of step 1 and diff against it. Expected changes only in UCR1/UCR2/UCR3/UFCR
bits listed in difference 8; **UBIR/UBMR unchanged**.

### Step 5: Bluetooth

5a place firmware (section 5, either way) and, with the stick-root method, set the firmware path. In a second SSH session
run `dmesg -w` (or the netconsole) to watch.

5b **[CHANGES STATE]** `insmod crc16.ko ecc.ko ecdh_generic.ko drbg.ko bluetooth.ko btrtl.ko` (software only: Bluetooth
core, no device yet). Success: `Bluetooth: Core ver 2.22`, `HCI device and connection manager initialized`,
`HCI socket layer initialized`.

5c **[CHANGES STATE, hardware]** `insmod hci_uart.ko`. This binds the serdev child: gpio91 goes low (chip off), 100 ms later
high, 500 ms wait, UART opens at 115200 8E1, H5 sync, `btrtl` reads the ROM version, sets 1.5 Mbaud, downloads the firmware.
Success, in this order in `dmesg`:

```
Bluetooth: HCI UART driver ver 2.3
Bluetooth: HCI UART protocol H5 registered
Bluetooth: hci0: RTL: examining hci_ver=0a hci_rev=000b lmp_ver=0a lmp_subver=8761
Bluetooth: hci0: RTL: rom_version status=0 version=1
Bluetooth: hci0: RTL: loading rtl_bt/rtl8761b_fw.bin
Bluetooth: hci0: RTL: loading rtl_bt/rtl8761b_config.bin
Bluetooth: hci0: RTL: fw version 0x........   (format `0x%04x%04x`)
```

and `ls /sys/class/bluetooth` shows `hci0`. The chip-side baud switch to 1.5 Mbaud happens silently in the middle.

Read-only proof of identity afterwards: `cat /sys/kernel/debug/bluetooth/hci0/manufacturer` is 93 (Realtek),
`hci_version` is 10; BD address and state: in the stick root, `p2000-root btmgmt info` (or `hciconfig -a` if the package has it)
must show a non-zero address and `hci0` listed.

Failure triage:

| Symptom | Meaning |
| --- | --- |
| nothing after `hci_uart` loads | child not bound: DT or compatible (`ls /sys/bus/serial/devices`) |
| `Opcode 0x1002 failed` / `command 0x0c03 tx timeout` / `H5 sync` repeated, no `RTL:` lines | UART not working or wrong baud: this is trigger criterion 1 or 2 below |
| `RTL: firmware file rtl_bt/rtl8761b_fw.bin not found` | firmware path (section 5) |
| `RTL: no config loaded` (warning) | `rtl8761b_config.bin` missing; setup then fails |
| `RTL: set baud rate command failed` then hang | chip did not accept 1.5 Mbaud or flow-control mismatch (section 5 chip-side risk) |
| `unexpected tx_state`, `RX flood detected` | patch 0004 not active (the fallback `fsl,imx21-uart` bound) |
| `irq 28: nobody cared` | interrupt source nobody clears; unload `imx.ko` |

5d **[CHANGES STATE]** optional functional check in the stick root: `btmgmt --index 0 power on`, then `btmgmt find`
(inquiry; radio activity). Then, later, `rfcomm.ko` and the AF_ALG modules for bluetoothd and LIVI.

Rollback for any step: `rmmod` in reverse order (`hci_uart` first drives gpio91 low, powering the chip off); a reboot clears
everything because nothing here is built in or persistent.

### Criteria to switch to porting `ark_hsuart.c`

1. Step 4 or 5 shows corrupted or missing bytes with otherwise correct dumps, or a bus error on first write (32-bit
   writes not accepted: difference 9).
2. UBIR/UBMR/UFCR after step 5 differ from the vendor's, or the H5 sync never completes at 115200 even though the chip is
   power-cycled, while the same chip works under the vendor driver on the same boot.
3. RX stops after the 1.5 Mbaud switch (FIFO level or aging-timer semantics): first try RXTL 8 in the quirk, then port.

## 11. Remaining risks, ranked

1. First run of `imx.c` on this IP: register access width (difference 9) and the UCR3/SRST behaviour (difference 8) are
   inferred only. Mitigation: module, one-step rollback, criteria above.
2. Chip config enables hardware flow control with no RTS/CTS wires (section 5): the vendor stack ran the same baud entry
   with `UART_FLOWCTL=0`, so probably fine.
3. I2C reference clock: 24 MHz is what stock and the 4.19 stage-2 image used [H]; if the DW IP is really fed 81 MHz,
   the bus would run at about 3.4x the nominal rate (about 340 kHz, still within the 400 kHz limit); if fed less,
   slower. Step 1's `IC_SS_SCL_*` read gives the stock counts to compare.
4. The gpio95 hog at boot (section 7); checked read-only in step 1.
5. `serdev` built into the image now touches the MCU PL011 registration path: step 2c.
6. Not run-tested anywhere: neither patch, the DT, nor any module. Compile and link only. No QEMU run (QEMU has no
   ARK board; an i.MX machine would test only the generic path, not the quirks).

## 12. Reproduction

Scratch work lives in the Docker volume `btmfi-scratch` (extracted pristine 6.12.118 at commit `c45d4ad`,
the prepared tree, `/w/out-bt` build output, `/w/modroot` modules) and, on the host, in
the session scratchpad directory under `work/bt/` (`prep.sh`, `config-base.sh`, `config-new.sh`, `build.sh`,
`modbuild.sh`, `evidence.sh`, `dtc.sh`, `verify-part.sh`, `final-apply.sh`, run through `run.sh`). They are
session-local and not part of the repository.
