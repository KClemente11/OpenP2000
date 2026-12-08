# Bluetooth, audio and MFi on mainline 6.12 for LIVI (offline research)

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Date 2026-11-22. Desk research only: nothing here touched the unit, nothing was built
or booted. Every claim carries a tag:

- **[V]** verified in this session from a file or source tree named next to it.
- **[H]** hardware-observed by earlier sessions on this unit or on a Limcet P305
  (logs in the sibling worktree `limcet-p305-kernel-upgrade-52107e/validation/`),
  re-read here, not re-run. Limcet material is third-party notes, not our test.
- **[I]** inferred; needs the unit to settle.

Paths: `STOCK` = the root filesystem extracted from the original firmware (a local copy, not in this repository);
`SIB` = `.claude/worktrees/limcet-p305-kernel-upgrade-52107e`;
`V419` = Limcet 4.19 tree `fee2b89e` (docker volume `p2000-k419-src`);
`K612` = pristine 6.12.118 sources.

## 0. Answer in one table

| Area | Hardware | Mainline path | Port effort | Biggest unknown |
| --- | --- | --- | --- | --- |
| Bluetooth | Realtek RTL8761B(TV) on a Feasycom module, H5 3-wire UART, 115200 8E1 then 1.5 Mbaud, no RTS/CTS, enable pin gpio91 | `hci_h5` + `btrtl` through serdev (`BT_HCIUART_RTL`), DT child of the HS UART, firmware `rtl_bt/rtl8761b_fw.bin` + `rtl8761b_config.bin` from linux-firmware | DT + config only, plus a 1-line `of_match` addition (or reuse `realtek,rtl8723bs-bt`) | does the HS UART work under mainline `imx.c`, and does a single cold reset pulse start the chip |
| High-speed UART | i.MX-style UART IP (not PL011, not 16550) at `0xE4800000`, IRQ vicl 28, 24 MHz ref | mainline `drivers/tty/serial/imx.c` (`fsl,imx21-uart`), needs `COMPILE_TEST=y`; fallback: port 1.4k lines of `ark_hsuart.c` | 0 to 1 day | IP quirks vs real i.MX (soft reset, UCR3 bits, UBMR=0) |
| Audio | SoC-internal sigma-delta DAC (playback) and ADC (mic) behind two PXA-style I2S blocks, DesignWare AHB DMA, analog path to an amplifier not pinned down | no mainline driver for the I2S/DAC/ADC; port Limcet's three ASoC files to 6.12 on top of mainline `dw_dmac` | 3 to 5 days | what actually makes the speakers sound (BD37033 or ADAU1701 and which I2C bus) |
| MFi | Apple auth coprocessor on hardware I2C0 `0xE4300000`, 7-bit 0x11 (stock `CARPLAY_I2C_ADDR=0x22`), reset line gpio95 | mainline `i2c-designware-platdrv` + `i2c-dev`, gpio95 as a DT hog | DT + config only | none structural; pad mux survives only because stock set it |

LIVI (the checkout at `~/Development/PiMost/LIVI`) wants BlueZ over D-Bus for its Linux
helper, PipeWire or PulseAudio above ALSA for audio, and `/dev/i2c-N` for MFi. Details in
sections 3, 4 and 5.

## 1. Bluetooth chip, transport, GPIO, firmware

### 1.1 Chip identity

- The unit's own `blueware` log at start-up reports `hci_ver 0a lmp_subver 8761`, with
  `realtek selected` and `bt_fw_download_thread` [V: `docs/evidence/startup-diagnostics-r6.json`,
  key `car_boot_2026_11_15.early_instance_log`]. LMP subversion 0x8761 is the RTL8761
  family; HCI version 0x0a is Bluetooth 5.1.
- `STOCK/usr/bin/blueware` carries the Realtek vendor library: strings `RTL8761ATV`,
  `RTL8761BTV`, `RTL8821CS`, `RTL8822CS`, `bt_chipset_rtl_init`, `Chip id 0x%04x`,
  `Rome Patch...` and the Feasycom build tag
  `FEASYCOM-BT-DRIVER-ARK1668-LINUX3.4-BT825B-R116-V566` [V].
- The module is a Feasycom part. This unit runs `BlueToothType=6`, so the UI starts
  blueware with `/etc/blueware-bw123.properties`, `MODULE_TYPE=BT825B` (the extracted image
  has type 5 = `bw121`) [V: the retired `docs/LAUNCHER.md:104`, r6 evidence above;
  `STOCK/etc/blueware-bw12{1,3}.properties` differ only in module type, logging, HFP WBS,
  GATT, PANU, HiCar]. Both profiles share the same UART settings, so the transport below
  does not depend on which one runs.
- Silicon: RTL8761B in the UART variant ("RTL8761BTV"). Limcet's bring-up on a P305 with
  a BW121 reads `LMP Subversion 0x8761, HCI Revision 0x000b` from a cold chip [H: `SIB/validation/limcet-419-survey-20261119/prod/tools/rtk-hciattach-test/README.md`,
  Run 5/6]. That pair is exactly the mainline table row
  `IC_INFO(RTL_ROM_LMP_8761A, 0xb, 0xa, HCI_UART)` -> `rtl_bt/rtl8761b_fw`,
  `rtl_bt/rtl8761b_config`, hw_info `rtl8761btv` [V: `K612/drivers/bluetooth/btrtl.c:217-224`].
- Trap: a warm chip (still running the stock patch) reports `0x434d` / `0x6ca9`, which are
  the patch's own version fields (our `etc/rtl8761bt_fw` header carries `fw_version 0x6ca9434d` [V]).
  Limcet first misread this as a "customised ID". Mainline `btrtl` would refuse such a
  chip, so the reset pulse in 1.3 is mandatory.

### 1.2 Transport

| Item | Value | Evidence |
| --- | --- | --- |
| Device (stock) | `/dev/ttyHS1` = hsuart1 = uart5 | `STOCK/etc/blueware-bw121.properties` `UART_INTERFACE=/dev/ttyHS1`; `STOCK/etc/bluetooth/rtkbt.conf` `BtDeviceNode=?/dev/ttyHS1:H5` [V] |
| Protocol | H5 (Three-wire UART). Not H4 | `rtkbt.conf :H5`; strings `H5: <<<---recv sync req` etc. in `librtkvnd.so` [V] |
| Initial speed | 115200, 8 data bits, **even parity**, 1 stop | 4.19 run: `ark_hsuart_set_termios ... baud:115200 c_cflag:0x1db2` (PARENB set) [H: `SIB/validation/k419-stage2-run1-20261120/stage2-run1.txt`]; mainline `h5_btrtl_open` does the same (115200, `SERDEV_PARITY_EVEN`) [V: `hci_h5.c:954-968`] |
| Operating speed | 1,500,000 (`UART_BAUDRATE=1500000`), parity stays even | same props; 4.19 log `baud:1500000 c_cflag:0x1dba` [H: `SIB/validation/k419-stage2-run2-20261120/run13/kmsg.log:706`] |
| Flow control | none: `UART_FLOWCTL=0`; the SoC pad group for uart5 muxes RX and TX only | props [V]; `ark1668-pinctrl.dtsi` `pinctrl_uart5` = banks3 pins 27/28 only [V: `V419`]; Limcet reaches the same conclusion [H] |
| Voice | `VOICE_TYPE=UART`, `BT_PCM_INTERFACE` empty: SCO travels over the UART, no PCM wires | props [V]; Limcet `sco mtu 255:11` over H5 [H] |
| Pads | uart5 TX/RX = pads 123/124 (sys `0x1F0` bits 6/7 = function 1), set by stock board code | `SIB/validation/k419-stage2-run1-20261120/bt-notes.md` [H], `SIB/.../stage2-board-20261119/board.md` §1.3 [V] |

Note a conflict in third-party notes: Limcet's `BLUEZ_AND_KERNEL_BLUETOOTH_HANDOFF.md`
says "hardware RTS/CTS". Our props, their own pinctrl check and the fact that their
working run used no CRTSCTS (`c_cflag 0x1dba` has no 0x80000000) show it is not wired.

A subtle one: the chip config blob (stock embeds four configs in `blueware` at file
offset 0xd849c..0xd8544 [V]; linux-firmware's `rtl8761b_config.bin` is byte-identical in the
baud entry) has `data[12] = 0x5f`, bit 2 set, which `btrtl_get_uart_settings()` reads as
"flow control on" [V: `btrtl.c:1484-1485`, parsed config]. Mainline then calls
`serdev_device_set_flow_control(true)`. With `imx.c` and no `uart-has-rtscts` property
the driver silently strips `CRTSCTS` (`imx.c:1772-1773`), so nothing breaks host-side [V];
the chip side ran the same config under blueware with no host flow control [H, inferred
from 4.19 run].

### 1.3 Enable / reset GPIO

- `BTEN_INTERFACE=gpio91` in both properties files [V]. Stock numbering is global
  (bank*32+line), so gpio91 = **bank 2 (gpio2), line 27**; pad is already GPIO
  (`0x1EC` bit 6 = 0) and a request is a no-op for the mux [V+H: `SIB/.../board.md` §1.3, §2].
  The stock kernel never drives it; only userspace does [V: same file].
- Blueware's sequence observed with a logic read of the data register: low about 210 ms,
  high about 100 ms, low about 100 ms, then high, once per start-up [H: `bt-notes.md`].
- Mainline `h5_btrtl_open()`: enable low, 100 ms, enable high, 500 ms [V: `hci_h5.c:977-985`].
  Active-high enable matches. Limcet's userspace tool worked with one 100 ms low pulse
  when the chip was warm and was **silent on a cold start** with their double-pulse
  variants, then worked after they held the fd open across the pulse and waited
  [H: README Run 3 to Run 6]. So the cold-start behaviour of mainline's single pulse
  is the first thing to look at [I].
- DT property name: `enable-gpios = <&gpio2 27 GPIO_ACTIVE_HIGH>;` (`hci_h5.c:858`).
  `device-wake-gpios` is optional and unused here.

### 1.4 Firmware files

| File | Size | SHA-256 | Source |
| --- | --- | --- | --- |
| `STOCK/etc/rtl8761bt_fw` | 43,980 | `951fa03a5a324786...e94ef` | stock image, 2 patches, chip ids 1 and 2, project id 14 [V] |
| linux-firmware `rtl_bt/rtl8761b_fw.bin` (tag 20261019) | 45,444 | `4c50dac2714bad1a...ad53b` | downloaded from git.kernel.org, 2 patches, chip ids 1 and 2 [V] |
| linux-firmware `rtl_bt/rtl8761b_config.bin` | 25 | `6ddeb15f23588053...a7ac` | baud entry `0x04928002` (= 1,500,000 in `btrtl_convert_baudrate`), data[12]=0x5f [V] |
| Limcet `rtl8761bt_config` | 33 | n/a | same baud entry plus two small entries (0xe4, 0x7a) [V] |

- Mainline asks for `rtl_bt/rtl8761b_fw.bin` and `rtl_bt/rtl8761b_config.bin`
  (`.config_needed=false`, but `h5_btrtl_setup()` hard-fails with "no config loaded"
  without it, because the UART speed comes from the config) [V: `btrtl.c`, `hci_h5.c:915-919`].
  Both exist in linux-firmware. Use `rtl8761b_*`, **not** `rtl8761bu_*` (USB variant; Limcet
  notes the L2CAP failure it causes [H]).
- First try linux-firmware's pair. Fallback: stock `rtl8761bt_fw` renamed
  `rtl8761b_fw.bin` with linux-firmware's config; `btrtl` accepts it by chip id and
  project id [I].
- Stock's `etc/rtl8761bt_fw` has **no** matching config file in our image; blueware embeds
  its configs and writes them to `/data/feasycom/` at run time [V strings + H `bt-notes.md`].

### 1.5 Which mainline driver

`drivers/bluetooth/hci_h5.c` (Three-wire UART) with the Realtek vendor hooks
(`CONFIG_BT_HCIUART_RTL`), attached through **serdev** to the UART:

- serdev needs the UART driver to be a normal `uart_port` driver (any of them is), and the
  node to be a child of the UART node. `hci_uart` line-discipline attach (`btattach`) cannot
  load firmware or switch baud for Realtek, so serdev is the path [V: `hci_h5.c` `h5_btrtl_setup`].
- `rtl_bluetooth_of_match` has no 8761 entry [V: `hci_h5.c:1106-1118`]. Options:
  (a) `compatible = "realtek,rtl8723bs-bt"`: works today, sets `H5_WAKEUP_DISABLE`,
  i.e. no runtime PM, which is what we want [V `hci_h5.c:1084-1087`], at the cost of a
  misleading name; (b) 3-line patch adding `realtek,rtl8761btv-bt` with the same data
  (preferred, carry it as `patches/0003-hci_h5-rtl8761b.patch`); (c) `realtek,rtl8822cs-bt`
  enables runtime autosuspend with no wake GPIO, avoid.
- Stock's `lib/modules/3.4.0/kernel/drivers/bluetooth/hci_uart.ko` contains a vendor
  "Realtek H5 protocol" but nothing loads it (`etc/all.sh`, `etc/profile`, `etc/rc.d/rcS`
  have no `hci_uart` insmod) and blueware runs H5 in userspace [V]. Irrelevant for 6.12.

## 2. The high-speed UART

### 2.1 What it is

`V419/linux/drivers/tty/serial/ark_hsuart.c` has this register map [V]:

```
RXD 0x00   TXD 0x40   UCR1 0x80  UCR2 0x84  UCR3 0x88  UCR4 0x8C  UFCR 0x90
USR1 0x94  USR2 0x98  UESC 0x9C  UTIM 0xA0  UBIR 0xA4  UBMR 0xA8  UBRC 0xAC
ONEMS 0xB0 UTS 0xB4
```

This is, register for register and bit for bit, the Freescale/NXP **i.MX21+ UART**
(`imx.c`: `UBIR 0xa4`, `UBMR 0xa8`, `UTS 0xb4`, `IMX21_ONEMS`...). Checked bits: UCR1
RRDYEN bit 9, TRDYEN bit 13, RTSDEN bit 5, UARTEN bit 0, RXDMAEN bit 8, TXDMAEN bit 3;
UCR2 IRTS bit 14, WS bit 5, STPB bit 6, PREN bit 8, PROE bit 7, ATEN bit 3; USR1 RRDY bit 9,
TRDY bit 13, AGTIM bit 8, RTSD bit 12, parity/frame error bits 15/10; USR2 ORE bit 1;
UTS RXFULL 0x08, TXFULL 0x10, RXEMPTY 0x20, TXEMPTY 0x40; UFCR layout
`(TXTL<<10) | (RFDIV<<7) | RXTL` with RFDIV=5 (divide by 1). The baud formula in the vendor
driver, `UBIR=15`, `UBMR = uartclk/baud - 1`, equals i.MX
`baud = ref/(16*RFDIV) * (UBIR+1)/(UBMR+1)` [V: `ark_hsuart.c:1721-1722`, `imx.c:1846-1875`].
It is **not** PL011 (our normal UARTs, `ark_uart.c`) and not 16550/DW-APB, so `8250_dw`
does not apply.

### 2.2 Resources

| Port | Stock tty | MMIO | IRQ | Pins | Used here |
| --- | --- | --- | --- | --- | --- |
| hsuart1 = uart5 | `ttyHS1` | `0xE4800000`, size 0x4000 | VIC low (vicl) 28 | GPIO bank 3 pins 27/28 (RX/TX) | Bluetooth |
| hsuart0 = uart4 | `ttyHS0` | `0xE4F00000` | vicl 22 | bank 3 pins 23/24 | not used (CAN box) |

[V: `V419/linux/arch/arm/boot/dts/ark1668.dtsi` lines ~534-553 and `ark1668-pinctrl.dtsi`; stock resources `SIB/.../board.md` §1.3.]
Alias `hsserial1 = &uart5` gives `ttyHS1` in the vendor driver. Under serdev there is no
tty node at all.

### 2.3 Clock and 1.5 Mbaud accuracy

- Stock sets the UART clock to the 24 MHz crystal with divider 1 (machine init clears
  sys `0x6C` bits 17..8; live `0x6C = 0x00080000`) [V+H: `board.md` §1.3]. The 4.19 vendor
  driver hard-codes `uartclk = 24000000` [V: `ark_hsuart.c:1526`] and the stock driver does
  the same (Ghidra note in the driver comment).
- 24 MHz / 16 = 1.500000 MHz exactly: **0 % error** at 1.5 Mbaud, and 115200 is also exact
  for `imx.c` because it uses a rational (num, denom) pair (336/625 at `div` 7) [I from
  `imx.c:1846` logic]. 4.19 observed UBIR 0xF, UBMR 0xCF (24 MHz/208 = 115385, +0.16 %) at
  115200, fine for the H5 start [H: `bt-notes.md`].
- Mainline needs a fixed 24 MHz clock node for both `ipg` and `per` (`clock-names` are
  mandatory in `imx.c:2399-2413`). There is no gate to manage: the enable registers `0x48/0x50`
  read `0xFFFFFFFF` live [H]. With no clock driver in 6.12, a `fixed-clock` is correct.

### 2.4 DMA

Not needed for first proof. The 4.19 driver found no `dmas` and ran PIO with a 32-byte FIFO,
about one IRQ per 11 bytes, no errors [H: `bt-notes.md`, `stage2-run1.txt:228`]. Stock used
an RX-only DMA slave (request line 16) [V: board.md §1.3 "DMA"]. `imx.c` falls back to PIO
when `dma_request_slave_channel` fails (`imx_uart_dma_init`). Risk: RXTL is 8 in `imx.c`
(`RXTL_DEFAULT`) versus 16 in the vendor driver; at 1.5 Mbaud (6.7 us/byte) the remaining
FIFO headroom is about 160 us. H5 retransmits lost frames, so overruns cost throughput,
not correctness. Raising RXTL to 16 is a one-line patch if `dmesg` shows overruns.

### 2.5 Recommendation

1. Use mainline `drivers/tty/serial/imx.c` as is: `compatible = "arkmicro,ark-hsuart",
   "fsl,imx21-uart"`, `CONFIG_SERIAL_IMX=y` (depends on `ARCH_MXC || COMPILE_TEST`, so set
   `COMPILE_TEST=y`, which `scripts/config` can do; it has no other effect on a tiny config).
   Needs `RATIONAL`, `SERIAL_CORE`; add `serial1 = &hsuart1` to `/aliases`
   (`imx.c:2337` fails without a `serial` alias).
2. Known differences to watch [I]: `imx_uart_soft_reset()` toggles `UCR2_SRST` and waits
   only 10 us; `imx_uart_startup()` sets UCR3 `RI|DCD|DTRDEN`; `imx.c` writes UBIR=0/UBMR=0
   at 1.5 Mbaud where the vendor writes 15/15 (same ratio; real i.MX accepts 0/0 but the
   ARK IP is unproven). A fix, if needed, is multiplying num/denom by 16 when they fit.
3. Fallback if the IP differs: port `ark_hsuart.c` (1,973 lines, of which DMA and the
   MCU-callback glue can go) to the 6.12 `uart_ops` API, about 1 day, reusing patch 0002's
   style. Do not port `ark_uart.c`; those UARTs are PL011 already.

## 3. What LIVI needs from the system for Bluetooth

Read from `~/Development/PiMost/LIVI/native/crates` [V]:

| Crate | Kernel / userspace interface |
| --- | --- |
| `livi-helperd` (`src/linux_main.rs:101,339,430`) via `livi-runtime/src/bt.rs` | **BlueZ over D-Bus** (zbus, system bus): `org.bluez` object manager, `Adapter1` on `/org/bluez/hci0` (env `LIVI_BT_ADAPTER`, default `hci0`), `ProfileManager1.RegisterProfile` for the RFCOMM profiles, `AgentManager1`, `org.bluez.Profile1`/`Agent1` servers; `livi-runtime/src/bluetoothd.rs` edits `/etc/bluetooth/main.conf` (`Class = 0x200418`) and disables the `sap` / `midi` plugins |
| `livi-hfp` (`src/sco.rs`) | kernel SCO sockets: `BTPROTO_SCO` 2, `SOL_BLUETOOTH` options `BT_DEFER_SETUP`, `BT_VOICE` = CVSD 16-bit; so `CONFIG_BT_BREDR` (SCO is part of it), SCO over the UART transport (matches `VOICE_TYPE=UART`) |
| `livi-btd`, `livid bt-up`, `bt-probe` | raw HCI socket `AF_BLUETOOTH/SOCK_RAW/BTPROTO_HCI`, `HCIDEVUP`, `HCIDEVDOWN`, `HCIGETDEVINFO`, `HCI_CHANNEL_USER` on `hci0`, `/sys/class/bluetooth/hci0`; `livi-bt-host` is LIVI's own L2CAP/RFCOMM/SDP over that channel (TCP tunnel port 5002 in `livi-net/src/port.rs`) |
| `livi-wifi`, `livi-wifid` | Wi-Fi AP side, works already (mainline rtw88 on the RTL8811CU) |

So a normal system needs `bluetoothd` (BlueZ 5.7x, built for the target), `dbus-daemon`
(modern: Limcet found stock D-Bus 1.0.2 cannot pass fds, `NEGOTIATE_UNIX_FD`, which breaks
`Profile1.NewConnection` [H: `SIB/.../prod/docs/BLUEZ_AND_KERNEL_BLUETOOTH_HANDOFF.md` §4]),
and `rfkill`. The HCI-user-channel mode needs none of that, only the kernel HCI socket.
The README of LIVI lists `bluez`, `rfkill`, `libspa-0.2-bluetooth`, `pulseaudio-utils`.

### 3.1 Kernel config from `allnoconfig` (Bluetooth part)

`net/bluetooth/Kconfig` already `select`s `CRYPTO`, `CRYPTO_SKCIPHER`, `CRYPTO_LIB_AES`,
`CRYPTO_CMAC`, `CRYPTO_ECB`, `CRYPTO_SHA256`, `CRYPTO_ECDH`, `CRC16` [V: `K612/net/bluetooth/Kconfig:10-18`],
so the kernel-side crypto comes with `BT=y`. What `allnoconfig` still needs:

```
CONFIG_NET=y  CONFIG_INET=y  CONFIG_UNIX=y  CONFIG_PACKET=y   # UNIX for D-Bus, already likely set
CONFIG_RFKILL=y                                               # BT: RFKILL || !RFKILL; bluetoothd and LIVI use rfkill
CONFIG_BT=y  CONFIG_BT_BREDR=y  CONFIG_BT_LE=y
CONFIG_BT_RFCOMM=y                                            # wireless AA and HFP RFCOMM
CONFIG_BT_RFCOMM_TTY=n                                        # optional
CONFIG_BT_BNEP=y  CONFIG_BT_BNEP_MC_FILTER=y  CONFIG_BT_BNEP_PROTO_FILTER=y   # only if PAN is wanted, LIVI does not need it
CONFIG_BT_HCIUART=y  CONFIG_BT_HCIUART_SERDEV=y (auto)  CONFIG_BT_HCIUART_3WIRE=y (selected)
CONFIG_BT_HCIUART_RTL=y                                       # depends on GPIOLIB and SERIAL_DEV_CTRL_TTYPORT, selects BT_RTL
CONFIG_SERIAL_DEV_BUS=y  CONFIG_SERIAL_DEV_CTRL_TTYPORT=y
CONFIG_SERIAL_IMX=y  CONFIG_COMPILE_TEST=y  CONFIG_RATIONAL=y # section 2
CONFIG_GPIOLIB=y                                              # already (gpio-arkmicro)
CONFIG_FW_LOADER=y  (+ rtl_bt firmware in the initramfs or rootfs /lib/firmware/rtl_bt/)
CONFIG_CRYPTO_USER_API_HASH=y  CONFIG_CRYPTO_USER_API_SKCIPHER=y  CONFIG_CRYPTO_AES=y   # AF_ALG for bluetoothd's own crypto
CONFIG_BT_MSFTEXT=y (optional, the 8761B row has has_msft_ext)
CONFIG_BT_DEBUGFS=y (optional)
CONFIG_UHID=y  CONFIG_INPUT=y  CONFIG_INPUT_EVDEV=y           # only if bluetoothd's input/hog plugins stay enabled; otherwise --noplugin=input,hog
```

`CONFIG_BT_HCIUART_H4`, `HCI_VHCI`, USB BT drivers are not needed. `hci_sock` (HCI sockets,
including the user channel) is part of `BT`.

## 4. Audio

### 4.1 Hardware and vendor drivers

Source: `V419/linux/sound/soc/arkmicro/` (file sizes in lines) and
`SIB/validation/stage2-board-20261119/board.md` §1.4 [V], with 4.19 runs [H].

| Piece | Vendor file | What it is | Mainline equivalent |
| --- | --- | --- | --- |
| I2S controller (x2) | `ark1668_i2s.c` (980), `ark1668_i2s_sddac_regs.h` | PXA-style registers `SACR0/SACR1/SASR0/DACR0/DACR1/SAIMR/SAICR` at `0xE4000000` (playback, IRQ 6) and `0xE8200000` (capture, vich 9); sample-rate NCO written to sys `0x174`/`0x178` via DT `nco-reg`; probe pokes pad-mux words `0x1D8/0x1E4/0x1E8/0x1F0` (and wrongly ioremaps the timer page, bug A1 in the board notes) | none. `dwc-i2s` is DesignWare I2S, register-incompatible |
| Playback DAC | `ark1668-sddac-codec.c` (312) | SoC-internal sigma-delta DAC; volume is `DACR0` of the I2S block, controls "Left/Right Playback Volume" 0..127 | none |
| Capture ADC | `ark1668-sdadc-codec.c` (182) | internal ADC, no register I/O of its own (label "cs4334" in stock is a misnomer, confirmed by Limcet's disassembly) | none (a stub codec) |
| PCM + DMA | in `ark1668_i2s.c` through `dw_dma_cyclic_*` | cyclic DMA on the SoC's DMA at `0xE0000000` | mainline **`dw_dmac`**: the vendor `ark-dma.c` (2116 lines) is a fork of the old DesignWare AHB DMAC core, with the DT properties `dma-channels`, `dma-masters`, `chan_allocation_order`, `chan_priority`, `block_size`, `data-width` and 3 dma cells `(request line, master, master)` that `drivers/dma/dw/platform.c` also parses [V+I] |
| BD37033 | `BD37033.c` (2255) | ROHM sound processor over I2C (volume, EQ, input selector, 31 controls) | none |
| "CS4334" | `sound/soc/codecs/cs4334.c` in 4.19 | stub/label | no |

Stock ALSA (`STOCK/etc/asound.conf`): card 0 with `hw:0,0` playback (dmix, 44.1 kHz,
period 1024, softvol "softmaster*") and `hw:0,1` capture (dsnoop, 16 kHz, 2 ch,
S16_LE); mixer `MicBoost` softvol [V]. DMA lines: i2s_dac rx 0/tx 1, i2s_adc rx 23/tx 24 [V].

Under 4.19 on our unit, with Limcet's drivers and `simple-audio-card`, `aplay -l` shows
card `ARK-SDDAC`: `00-00 e4000000.i2s-dac ... playback`, `00-01 e8200000.i2s-adc ... capture`;
the mixer reads 127/127 [H: `stage2-run1.txt:209-212`, `run13/kmsg.log:630`]. That shows
registration works; **not** that sound comes out of a speaker on this unit under 4.19
(the Limcet "audio works" claims are verbal and from another board).

### 4.2 Unresolved analog path

Two sources disagree and neither is a measurement on our unit:

- The stock userspace drives a BD37033 at 7-bit 0x40 on **`/dev/i2c-2`** (bit-banged,
  SDA gpio 9 = LCD pad r7, SCL gpio 121) and stock's own kernel client sits at 0x41 where
  nothing answers; the board notes conclude both i2c-gpio buses are "probably electrically
  dead" [V+I: `board.md` §1.1, D5].
- Limcet's later notes claim from board photographs that the BD37033's SDA/SCL run to the
  **hardware I2C0** pads (gpio 70/71), i.e. the same bus as the MFi chip, and that the
  part's power gate is gpio 34 [V as claim, unverified: `SIB/.../prod/docs/HANDOFF_BD37033_I2C.md`].
- `docs/vendor-system/SYSTEM.md:19` records "an ADAU1701 DSP" from board inspection.

First check on the unit (read-only): scan `i2c-0` for 0x40/0x41 and for 0x10/0x11 together,
and read gpio34's level. Without this, the audio port could register a card and still be
silent, because a BD37033 powers up fully muted [V: its datasheet behaviour as quoted in
Limcet's handoff, [I] for our board].

### 4.3 Port plan and effort

1. Reuse Limcet's three drivers (`ark1668_i2s.c`, `ark1668-sddac-codec.c`,
   `ark1668-sdadc-codec.c`, about 1,500 lines) on 6.12's ASoC: `snd_soc_component_driver`,
   `snd_soc_dai_ops`, `snd_dmaengine_pcm` (drop the private `dw_dma_cyclic_*` externs and
   the hand-rolled PCM ops, use `devm_snd_dmaengine_pcm_register()` and mainline `dw_dmac`
   cyclic). Fix the vendor's pad-mux writes into a `syscon`/ioremap of `0xE4900000` (and drop
   the timer-page mistake). Set the NCO registers from `hw_params` as 4.19 does
   (`(512<<16) | (240M/fs)` from `clk240mhz`, sys `0x174/0x178`).
2. DT: `simple-audio-card` with the same two links as `SIB/kernel-boot/k419/ark1668_p2000_stage2.dts`
   (order is load-bearing: link 0 playback = `hw:0,0`).
3. Effort: 3 to 5 days for playback and capture with `dw_dmac`; add a day if `dw_dmac`
   needs a quirk for this SoC. BD37033: 3 days (new minimal `regmap` codec) and only once
   the I2C bus is known.
4. What LIVI expects: **not raw ALSA.** `livi-audio/src/player.rs:50` uses GStreamer
   `pulsesink`, `livi-audio/src/player/uplink.rs:81` uses `pulsesrc` (Linux), volume via
   `pactl` (`livi-core/src/system_volume/pactl.rs`), call audio through a PipeWire graph
   (`docs/CALL_AUDIO.md`). So the system needs PipeWire (+ `pipewire-pulse`, WirePlumber)
   or PulseAudio on top of ALSA `hw:0,0` / `hw:0,1`, with the output fixed at S16LE/48000/2
   (`player.rs:pipeline_desc`). That is a rootfs matter (the existing in-RAM BusyBox image
   cannot hold it; see `docs/KERNEL_612.md` plan step 4). Expect the ARK I2S rate set
   (8k..192k, S16_LE only) to be fine; stock ran 44.1 kHz dmix [V].

## 5. MFi chip

- **Bus:** `ark_i2c.0`, `0xE4300000` size 0x100 (vendor DT 0x1000), IRQ 17 (vicl). Stock driver
  log `i2c clk 24 hcnt 78 lcnt 88`; Limcet's DT compat is `snps,designware-i2c`
  [V: `V419/.../ark1668.dtsi:841-851`; `board.md` §1.2; stage2 DT]. That is a **DesignWare
  APB I2C**; mainline `i2c-designware-platdrv` fits. Vendor `i2c-ark.c` is not needed (it
  hard-requires a reset controller that does not exist [V: board.md C1]).
- **Pads:** sys `0x1E0` bits 19..16 = 0b1010 (pads 70/71 = I2C function), set by stock
  board code and still live (`0x1E0 = 0x000A5555`) [H]. 6.12 has no pinctrl driver, so this
  holds only while we boot from stock via kboot.
- **Address:** `CARPLAY_I2C_NUM=0`, `CARPLAY_I2C_ADDR=0x22` in `STOCK/etc/profile:33-34`
  (8-bit form, 7-bit 0x11) [V]. LIVI's `iap2-mfi` probes 7-bit 0x10 and 0x11
  (`DEV_ADDR_CANDIDATES`, `iap2-mfi/src/lib.rs`) [V]. Registers (Apple auth coprocessor 2.0
  map): `0x00` version, `0x02` protocol major, `0x05` error, `0x10` auth status/control,
  `0x11/0x12` signature length/data, `0x20/0x21` challenge, `0x30/0x31` certificate [V].
- **Power / reset GPIO:** gpio95 = **gpio2 line 31**, "apple_encpy_ic_rst", requested and
  driven high by stock `customer_gpio_init`; pad already GPIO [V: board.md §1.2]. In 6.12 use
  a DT hog:

  ```dts
  &gpio2 { apple-encpy-ic-rst-hog { gpio-hog; gpios = <31 GPIO_ACTIVE_HIGH>; output-high; line-name = "apple_encpy_ic_rst"; }; };
  ```
- **What LIVI expects** [V: `iap2-mfi/src/linux.rs`, `livid/src/mfid.rs:20`,
  `livi-helperd/src/linux_main.rs:292`, `livi-core-proto/src/config.rs:32,439`]:
  `/dev/i2c-{bus}` through i2c-dev with `I2C_SLAVE`, retrying on NACK (the chip NACKs while
  busy), and an optional power line opened on **`/dev/gpiochip0`** (hard-coded constant)
  via the GPIO v2 uapi at the given offset; `car_play_mfi_power_gpio` defaults to `-1`
  (none) and `livid` passes `-1`. Our gpio driver makes four chips (bank n = gpiochipn),
  so gpio95 would be `gpiochip2` offset 31, which LIVI would not find: **keep the hog and
  pass -1**. The bus number is whatever `i2c-0` is; set `aliases { i2c0 = &i2c0; }` so it is
  `/dev/i2c-0` as on stock.
- **Config:** `CONFIG_I2C=y CONFIG_I2C_CHARDEV=y CONFIG_I2C_DESIGNWARE_PLATFORM=y`
  (selects `I2C_DESIGNWARE_CORE`), `CONFIG_GPIO_CDEV` only if LIVI's gpio path is used.
  DT: `compatible = "snps,designware-i2c"`, `clocks = <&xtal24>` (fixed 24 MHz, the rate the
  stock driver saw), `clock-frequency = <100000>`, IRQ vicl 17.
- **Evidence it works on the hardware:** Limcet saw ACKs at 0x10/0x11 [H, from
  `board.md`: "Limcet reports", unverified for our unit]; our unit under 4.19 with the
  stock userspace joined an iPhone over Bluetooth and completed iAP2 [H: `SIB/docs/KERNEL_419.md:31`,
  run 2], which needs the MFi chip answering on `i2c-0`.
- **Residual risks:** `i2c_dw_probe` refuses an unknown `IC_COMP_TYPE`; 4.19's DesignWare
  accepted it, 6.12's check is of the same kind (`i2c-designware-common.c`) [I]. SCL timing
  comes from the clock rate (about 100 kHz instead of stock's about 130 kHz), within MFi
  limits [I: board.md C2].

## 6. Ordered plan

### 6.0 Offline, no unit (can all be done now)

1. Add to the 6.12 build: `patches/0003-hci_h5-rtl8761b.patch` (one `of_match` row, copy
   of `h5_data_rtl8723bs`), and the config options from sections 2.5, 3.1 and 5.
   Everything uses mainline sources already in `p2000-k612-src`.
2. DT: a `xtal24` fixed clock, `hsuart1` (imx21-compatible) with the Bluetooth child and
   `enable-gpios = <&gpio2 27 GPIO_ACTIVE_HIGH>`, `i2c0` DesignWare, the gpio95 hog, aliases
   `serial1`, `i2c0`. No pinctrl nodes (keeps `verify.sh`'s "nothing else probes" rule):

   ```dts
   hsuart1: serial@e4800000 {
       compatible = "arkmicro,ark-hsuart", "fsl,imx21-uart";
       reg = <0xe4800000 0x4000>;
       interrupt-parent = <&vicl>; interrupts = <28>;
       clocks = <&xtal24>, <&xtal24>; clock-names = "ipg", "per";
       /* no uart-has-rtscts: only RX/TX are routed */
       bluetooth {
           compatible = "realtek,rtl8761btv-bt";   /* or the 8723bs string until the patch exists */
           enable-gpios = <&gpio2 27 GPIO_ACTIVE_HIGH>;
       };
   };
   ```
3. Stage `rtl_bt/rtl8761b_fw.bin` and `rtl8761b_config.bin` (hashes in 1.4) in the
   initramfs, pinned like the RTL8821C firmware in `build.sh`; keep the stock
   `rtl8761bt_fw` as a fallback.
4. Build, compile-check with `dtc`, and extend `verify.sh` for the new nodes. A static
   `hciconfig`/`btmgmt` and the source of Limcet's `hci-updown` ioctl helper exist
   (`SIB/.../prod/tools/{hciconfig,rtk-hciattach-test/src/hci-updown.c}`) for the first
   proof (or LIVI's `livid bt-up`, which does the same ioctls).
5. Prepare, but do not enable, the audio port skeleton and a PipeWire-capable stick rootfs.

### 6.1 Unit steps (each needs the user's go-ahead, per the standing rule)

1. **UART + I2C sanity.** Boot the new image. Expect in `dmesg`: the imx UART probe and
   `i2c i2c-0` registered; run LIVI's probe or a raw read of `/dev/i2c-0` at 0x10/0x11
   (read of register `0x00`), and read gpio95 high. This isolates the I2C/MFi path with no
   Bluetooth in the way.
2. **First Bluetooth proof: `hci0` appears.** Expected log:
   `Bluetooth: hci0: RTL: examining hci_ver=0a hci_rev=000b lmp_ver=0a lmp_subver=8761`,
   `RTL: rom_version status=0 version=1`, `RTL: loading rtl_bt/rtl8761b_fw.bin`,
   `RTL: loading rtl_bt/rtl8761b_config.bin`, `RTL: fw version ...`. Then
   `cat /sys/class/bluetooth/hci0/address` shows the address, and `hciconfig hci0 up` /
   `btmgmt info` shows UP RUNNING with ACL MTU 1021, SCO MTU 255 (Limcet's numbers [H]).
   If it prints `no config loaded` the config is missing; if `unknown IC` the chip was
   warm (reset pulse failed); if it hangs at the H5 sync the pad or baud is wrong.
3. **Controller functional.** `btmgmt` power on, discoverable, pair an iPhone, then a
   LIVI profile run through `bluetoothd` once BlueZ is in the stick rootfs (static
   `bluetoothd` 5.66 + static `dbus-daemon` 1.14 built by Limcet are a reference recipe,
   not a dependency).
4. **MFi**: LIVI's `mfid` against `/dev/i2c-0`, power GPIO -1; success = certificate read
   and one challenge signed.
5. **Audio** after 4.2's bus check: bring up the ported ASoC driver, `aplay -l`, then a
   tone into the speakers; capture with `arecord` from `hw:0,1`.

### 6.2 Risks, in order of likelihood

1. **`imx.c` vs the ARK UART IP** (section 2.5): silent RX or TX stall. Cheapest check is
   the `dmesg` line `ttymxc1 at MMIO 0xe4800000 (irq = ..., base_baud = 1500000) is a IMX`
   and a loopback-free probe of `hci0`. Fallback is the vendor-driver port.
2. **Cold reset pulse.** Mainline pulses once for 100 ms; Limcet's cold single-pulse
   attempts were silent in two cases [H]. If `hci0` never appears, drive gpio91 low/high
   once more from the init script before loading, or hold it low longer. Do this by
   setting the GPIO in the DT as a hog high first and letting the driver pulse it.
3. **Pad mux.** `uart5` TX/RX pads (`0x1F0` bits 6/7), `i2c0` pads (`0x1E0`), and the
   I2S pads (`0x1D8..0x1F0`) are all set only by stock board code. Booting through kboot
   from stock keeps them; a future cold boot of our own kernel will lose them until a
   pinctrl/syscon driver exists. Keep these writes in one small driver or boot script.
4. **No clock driver.** Everything here sits on the 24 MHz crystal (UART, I2C) or a
   rate already programmed (I2S 240 MHz). Fixed clocks are right only while the vendor
   state stays; also the I2S NCO is programmed by the driver at each `hw_params`.
5. **1.5 Mbaud timing.** Exact in arithmetic (0 %); the risk is IRQ latency with PIO and
   RXTL 8 under Wi-Fi + video load: H5 retransmission hides losses, watch
   `ttymxc1` overruns and HCI error counters.
6. **Analog audio route** (4.2) may make the audio port look like a failure when it is a
   mute/bus issue.
7. **BlueZ runtime** on a tiny rootfs: dbus 1.0.2 on stock cannot pass fds; use a modern
   dbus and BlueZ on the stick rootfs.

## 7. Verified vs inferred summary

Verified from files: chip family (8761, hci_ver 0a) from our unit's blueware log;
H5 + 1.5 Mbaud + no flow control + gpio91 + `/dev/ttyHS1` from stock properties and
rtkbt.conf; stock firmware header; the i.MX register identity of `ark_hsuart.c`; mainline
`btrtl`/`hci_h5`/`imx.c` behaviour; linux-firmware files and their parsed content;
MFi bus, IRQ, hog GPIO, address from stock profile and the 4.19 sources; LIVI interfaces.
Hardware-observed by earlier sessions: 4.19 hsuart reaching 115200 8E1 then 1.5 Mbaud with
stock blueware, PIO without errors; the card registering; iPhone pairing and iAP2.
Inferred: that mainline `imx.c` drives the ARK IP unchanged; that mainline `dw_dmac`
drives the ARK DMA; that one reset pulse starts a cold chip; the analog audio path;
that the 6.12 DesignWare driver accepts this I2C block.
Nothing in this report was run on the unit under 6.12.
