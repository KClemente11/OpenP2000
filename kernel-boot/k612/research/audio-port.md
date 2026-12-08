# Audio on Linux 6.12: kernel port, build integration and unit test plan

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Offline work, 2026-11-22. Nothing here was run on the unit. Labels:
**[R]** verified by reading (source, disassembly, stock files),
**[B]** verified by building (`kernel-boot/k612/build.sh`, `verify.txt`),
**[I]** inferred, **[L]** a live value measured earlier (cited).

Sources: Limcet 4.19 tree `linux-arkmicro` at `fee2b89e` (docker volume
`p2000-k419-src`, paths below are under `linux/`), Linux 6.12.118, the unit's
stock 3.4 kernel `kernel-boot/build/vendor/Image` with its `kallsyms`
(`validation/mcu-soc-protocol-20261119/kernel/kallsyms.txt` in the
`limcet-p305-kernel-upgrade` worktree; VA = file offset + 0x80008000), the
stage-2 board notes (`validation/stage2-board-20261119/board.md`, same
worktree) and the root filesystem extracted from the original firmware
(a local copy, not in this repository).

## 0. Result

| Item | State |
| --- | --- |
| Architecture | two I2S blocks, internal sigma-delta DAC, DesignWare-derived DMA controller; established below [R] |
| DMA | mainline `dw_dmac` does **not** bind as is (4-bit request fields, max 16 requests, no cyclic transfers); patch `0009` adds an ARK1668 variant with cyclic transfers [R][B] |
| ASoC | Limcet's I2S, DAC and ADC-stub drivers ported to 6.12 (component model, dmaengine PCM), `simple-audio-card` machine [B] |
| Build | `VERIFIED`, zImage-spike `e1e3b136…`, 4,254,273 bytes, identical in two consecutive builds [B] |
| Modules | `modules/audio` (13, card) and `modules/audio-bus` (2, opt-in BD37033 bus) [B] |
| BD37033 | vendor init sequence **recovered** from the unit's stock kernel; but on this unit the stock userspace never drives a BD37033 (`SoundType=5` selects the MCU backend) and nothing ever answered the stock kernel; `bd37033ctl` built [R][B] |
| On hardware | steps 1 to 7 of section 9 run on 2026-11-22: playback heard in the car, capture delivers a signal on the left channel; results in `docs/KERNEL_612.md` |

## 1. Audio architecture

### 1.1 Blocks [R]

| Block | Address / IRQ | Role | Evidence |
| --- | --- | --- | --- |
| I2S 0 ("DAC", stock `ark_i2s_dev.0`) | 0xE4000000, VIC low 6 | playback, feeds the internal sigma-delta DAC; stock `hw:0,0` | `ark1668.dtsi:798`, stock pdata 0x805f63dc |
| I2S 1 ("external", stock `ark_i2s_dev.1`) | 0xE8200000, VIC high 9 | capture, stock `hw:0,1`; pads of an external I2S port (pins 82–84 + MCLK 127, `ark1668-pinctrl.dtsi:174`) | `ark1668.dtsi:810`, pdata 0x805f6364 |
| Internal DAC | registers of I2S 0 (DACR0 volume) | codec "sddac-hifi", controls Left/Right Playback Volume 0..127 | `ark1668.dtsi:827`, stock `sddac_*` 0x80316848.. |
| Capture codec | none | stub (stock name "cs4334", all no-ops) | `ark1668-sdadc-codec.c`, stock `cs4334_*` |
| DMA controller | 0xE0000000, VIC low 0, 8 channels, 2 AHB masters | DesignWare AHB DMAC fork | `ark1668.dtsi:452`, `drivers/dma/ark-dma.c` |
| Sys block | 0xE4900000 | pad mux 0x1D8..0x1F0, I2S clock mux 0x6C, NCOs 0x174/0x178 | `ark1668_i2s_sddac_regs.h`, `ark1668.dtsi:346-368` |

I2S register map (both blocks, `ark1668_i2s_sddac_regs.h`, `ark_i2s.h`):
SACR0 0x00 (enable, clock directions, DMA enables, FIFO thresholds, DAC/VREF
power-down, SAR ADC enables, mic/line select), SACR1 0x04 (disable
record/play), DACR0 0x08 (DAC volume L 6:0, R 14:8), SASR0 0x0C (FIFO levels,
underrun/overrun), DACR1 0x10 (L/R swap), SAIMR 0x14, SAICR 0x18 (interrupt
mask/clear; no driver uses the interrupt), ADCR0 0x1C (SAR ADC gain, filter,
mic enhance), SADR 0x80 (FIFO, the DMA address). FIFO 32 words; one 32-bit
word per S16 stereo frame (DMA width 4 bytes in every vendor kernel). Copied
into `src/sound-arkmicro/ark1668_i2s.h`. The two vendor headers disagree on
bit 23 ("SARADC_EN" vs "SARADC disable"); the port only reproduces the
vendor's writes, so the meaning does not matter for faithfulness.

Stock card (board notes §1.4, disassembly): "ARK-SDDAC", link 0 SDDAC
(playback only, S16_LE, 1–2 ch) = `hw:0,0`, link 1 "CS4334" (capture only)
= `hw:0,1`. Stock `asound.conf`: dmix on `hw:0,0` (44.1 kHz for `dmix2`,
period 1024, buffer 16384), dsnoop on `hw:0,1` (16 kHz, 2 ch, S16_LE),
softvol "softmaster*" and "MicBoost" [R].

### 1.2 What comes after the DAC (the analog path) [R][I]

This settles the "which sound processor, which bus" question differently from
the task's starting assumption:

- `libMsnSound.so` (stock, sha256 `3827ed3d…`) `SoundAdapter::getInstance`
  (0x538c, dispatch at 0x5788..0x5844) creates **`Sound_BD37033` only for
  `SoundType` 3**, `Sound_PT2312` for 2 and 4, **`Sound_MCU` for 5**,
  `Sound_MCU_OnlyEQ` for 0x80 [R, disassembly of our copy].
- The unit's own `/msnprofile/MsnProductInfo.ini` has `SoundType=5`
  (`docs/evidence/dsp-trial-20261116.json`, `dsp-probe-20261115.json`) [L].
  So on this unit the stock userspace **never** opens `/dev/i2c-2` for a
  BD37033 and never touches GPIO 34; the `Sound_BD37033` code (I2C bus 2,
  address 0x80>>1 = 0x40, GPIO 34 driven low) is dormant [R+L].
- The stock **kernel** registers `drv_bd37033` at `i2c-2:0x41` and its probe
  sends an init sequence there (section 6); nothing answered on stock
  (Limcet reported `bd37033_write_byte` timeouts in the stock dmesg; `dsp-probe-20261115.json` shows the client bound at `2-0041`) [R][L].
- The vendor EQ goes Linux → MCU UART → BMW CIC MCU v3.8, which writes biquads
  to an **ADAU1701** over the MCU's own bit-banged I2C at 0x6E/0x37; a +12 dB
  band was audible in the car (`docs/evidence/vendor-eq-path.json`,
  `docs/vendor-system/SYSTEM.md`) [L]. The MCU also drives a MOST INIC (`docs/vendor-system/MCU.md`).
- Today's scan of `i2c-0` found only the MFi chip; 0x34–0x37 (ADAU1701) and
  0x40/0x41 silent [L, task brief]. Consistent with the DSP sitting on the MCU's
  bus [I].

Working model [I]: SoC sigma-delta DAC → analog → ADAU1701 (MCU-controlled) →
car (MOST/analog). The SoC side can play into it, but source selection, mute
and volume of everything after the DAC are the MCU's business, and the 6.12
MCU link is receive-only. Whether audio is audible after the kboot jump
depends on what the stock system left the MCU/DSP doing (section 10, risk 1).
The BD37033 steps are kept (task item 3) as an opt-in experiment, not as the
expected route.

### 1.3 Clocks: what is fixed, what the driver programs

No clock framework on 6.12. Per clock:

| Clock | Vendor source | 6.12 decision |
| --- | --- | --- |
| I2S bit/master clock base | `clk240mhz` = 24 MHz × 10 (`ark1668.dtsi:89`), selected for both I2S by sys 0x6C bits 0/2 = 0 (`i2s_*_clk`, `:346-368`); stock `clock_init` (0x8031875c) clears both; live `0x6C = 0x00080000` [L] | **fixed-clock 240 MHz** (`clock-240m`). The I2S probe clears its bit as 4.19 does (no-op when already 0, logged if not). |
| Sample rate | NCO in sys 0x174 (DAC) / 0x178 (ADC), `(step << 16) \| modulo`, mclk = 240 MHz·step/(2·modulo) = 256·fs | **driver programs it** in `hw_params` (4.19 formula: step 512, modulo = 240 MHz/fs). Exact for 48 k (12.288 MHz), 16 k, 32 k, 8 k; +0.003 % at 44.1 k (stock used an exact `0x06E4493E`, 4.19 gives `0x02001542`) [R]. |
| I2S clock gates | sys 0x48 bit 1, 0x50 bits 14/15 (DAC); 0x48 bit 17, 0x4C bits 21/22 (ADC) (`ark1668.dtsi:354,366`); live 0x48 = 0x50 = `0xFFFFFFFF` [L] | **not touched** (the stage-2 image also deleted the enable registers). Read in test step 1. |
| DMA AHB clock | `ahbclk`, no enable register (`ark1668.dtsi:184`) | no `clocks` property; `dw_dmac` takes the clock as optional. |
| Audio PLL (`audpll`) | alternative mux input, unused (index 0 selected) | not described. |

### 1.4 DMA controller: vendor fork vs mainline `dw_dmac` [R]

The vendor `drivers/dma/ark-dma.c` (2116 lines, compatible `arkmicro,ark-dma`,
`:2057`) is the 4.19 DesignWare core plus the old cyclic API. Differences that
matter, each checked against 6.12 `drivers/dma/dw/`:

1. **Handshake fields 5 bits wide.** `ark-dma.h:290-291`: `SRC_PER(x) << 7`,
   `DST_PER(x) << 12`; `:104` 32 request lines. Mainline `regs.h:208-209`
   writes 4-bit fields at 7 and 11, `regs.h:18` allows 16 requests and
   `of.c:35` WARNs and refuses request 23/24. Confirmed from the stock 3.4
   platform data in the unit's Image: I2S 0 TX CFG_HI `0x1002` (DST_PER 1 at
   bit 12), RX `0x2` (SRC_PER 0); I2S 1 TX `0x18002` (24 << 12), RX `0xB82`
   (23 << 7) [R, `0x805f63dc`, `0x805f6364`]. With mainline the TX request 1
   would land at bit 11, i.e. in the ARK SRC_PER field: no DMA request would
   ever reach the channel.
2. **No cyclic transfers in mainline.** 6.12 `core.c:480` logs "Cyclic xfer is
   not implemented"; no `device_prep_dma_cyclic`. The generic ASoC dmaengine
   PCM needs one. The vendor keeps `dw_dma_cyclic_prep/start/stop/free`
   (`ark-dma.c:1371-1614`) and block-interrupt handling (`:565`), and Limcet
   added a `device_prep_dma_cyclic` wrapper (`:988`).
3. **FIFO_MODE on every transfer** (`ark-dma.c:185` `dwc_initialize`, and the
   stock values above) where mainline sets it only for memory-to-memory.
4. **Masters:** stock platform data (3.4 `dw_dma_slave` src/dst master bytes
   `00 01` for both directions) = memory on master 0 / peripheral on 1 for TX,
   peripheral on 0 / memory on 1 for RX, which is exactly what the vendor DT
   cells `<req 0 1>` (TX) and `<req 1 0>` (RX) give under the mainline
   `(m_master, p_master)` interpretation [R].
5. Same: register layout otherwise, LLI format, CTL bits, burst encoding,
   `dma-channels/dma-masters/chan_allocation_order/chan_priority/block_size/
   data-width` DT properties and the 3-cell `#dma-cells` (`of.c` parses all of
   them) [R].
6. Vendor extras not ported: `dw_dma_get_src/dst_addr` exports (replaced by the
   residue), the HI-priority tasklet is ported (below).

**Decision: mainline `dw_dmac` + patch `0009`, not a port of `ark-dma.c`.**
Patch `patches/0009-dmaengine-dw-ark1668-variant-and-cyclic.patch` (329 added
lines, 7 files under `drivers/dma/dw/` and `include/linux/dma/dw.h`):

- compatible **`arkmicro,ark1668-dma`** → `ark_dma_probe` (= `dw_dma_probe`
  with `ark_dma_initialize_chan`, 32 requests, cyclic on);
- `ark_dma_initialize_chan`: FIFO_MODE, 5-bit fields, and only the peripheral
  side's request line (reproduces stock `0x1002`/`0x2`/`0x18002`/`0xB82`
  exactly; the vendor 4.19 wrote both fields with the same line);
- `dwc_prep_dma_cyclic`: the vendor `dw_dma_cyclic_prep` on mainline
  descriptors: one LLI per period, src and dst width = register width, block
  interrupt on every LLI, last LLI linked to the first; descriptors on the
  first one's `tx_list` so `terminate_all` frees them;
- tasklet: per cyclic channel, a block interrupt calls the descriptor callback
  (vendor `dwc_handle_cyclic`); an XFER or ERROR interrupt on a cyclic channel
  stops it and logs the registers; BLOCK re-enabled for cyclic channels;
- residue for cyclic channels from the memory-side address register (SAR for
  playback, DAR for capture), the same quantity stock `ark_pcm_pointer`
  (0x803158a8) returned;
- `terminate_all` clears the cyclic state; `device_synchronize` waits for the
  tasklet (no period callback after close);
- `tasklet_hi_schedule` for this variant (vendor 4.19 change against Wi-Fi
  softirq starvation on the single core).

Other compatibles keep mainline behaviour.

### 1.5 Formats and rates (CarPlay check)

Hardware/driver: **S16_LE, 2 channels**, rates 8000, 11025, 16000, 22050,
32000, 44100, 48000, 64000, 88200, 96000, 176400, 192000 (`ark1668_i2s.c:529`
list, NCO for any of them) [R]. Periods 64..4096 bytes, 1..64 periods, buffer
up to 256 KiB (4.19 `ark1668_pcm_hardware`).

| CarPlay need | Supported |
| --- | --- |
| 48 kHz stereo playback | yes, exact clock |
| 44.1 kHz stereo playback | yes, +0.003 % |
| 16 kHz capture | yes (stock used 16 kHz, 2 ch) |
| 24 kHz capture | not in the rate list; PipeWire resamples from 48 k or 16 k [I: the NCO could do it, modulo 10000] |
| mono | not by the hardware path; userspace (plug/PipeWire) up/down-mixes |

Capture caveat [R][I]: the capture start-up clears SACR0 BCKD and SYNCD (bit
clock and frame sync as **inputs**) and muxes the external I2S pads, exactly as
stock. Capture therefore needs an external device providing the bit clock; if
it is the MCU-controlled DSP and it is not clocking, capture delivers nothing.

## 2. What was ported and how the API changed

Files: `src/sound-arkmicro/{ark1668_i2s.c, ark1668_i2s.h,
ark1668-sddac-codec.c, ark1668-sdadc-codec.c, Kconfig, Makefile}`, copied by
`inner.sh` into `sound/soc/arkmicro/` with a `source` line in
`sound/soc/Kconfig` and `obj-$(CONFIG_SND_SOC) += arkmicro/`. Modules
`snd-soc-ark1668-i2s.ko`, `snd-soc-ark1668-sddac.ko`, `snd-soc-ark1668-sdadc.ko`.

| 4.19 | 6.12 port |
| --- | --- |
| `snd_soc_dai_driver.probe/.remove` | `snd_soc_dai_ops.probe/.remove` |
| `.symmetric_rates` | `.symmetric_rate` |
| `SND_SOC_DAIFMT_MASTER_MASK`, `CBS_CFS`/`CBM_CFS` | `CLOCK_PROVIDER_MASK`, `BP_FP`/`BC_FP` (6.12 flips provider bits for CPU DAIs; still record-only) |
| own PCM ops on `dw_dma_cyclic_*` externs, `snd_pcm_lib_malloc_pages` | `devm_snd_dmaengine_pcm_register()` with `pcm_hardware` = 4.19's table, prealloc 256 KiB; DMA data via `snd_soc_dai_init_dma_data` |
| `of_clk_get` + `clk_prepare_enable` + devm action | `devm_clk_get_enabled` |
| `ioremap(SYS_BASE)` per stream open, `ioremap(nco)` per hw_params | second `reg` entry and `nco-reg` mapped once with `devm_ioremap` (not requested: the sys page is shared) |
| `mem->start == 0xE8200000` to pick the block | vendor DT property `external-i2s` |
| `del_timer`, `.digital_mute` | `timer_delete(_sync)`; `digital_mute` removed (no-op in stock and 4.19) |
| codec `ioremap` checked with `IS_ERR` | `devm_ioremap` checked for NULL |
| kcontrol `put` returns 0 | returns "changed" (6.12 change events) |

Machine: `simple-audio-card` (module), name "ARK-SDDAC", link 0 playback
(CPU = bit/frame provider, as Limcet's working tree), link 1 capture: the
stage-2 4.19 layout, so `hw:0,0` playback / `hw:0,1` capture as stock [R].

### 2.1 Register writes: same as 4.19, in the same order [R]

`ark_i2s_startup()` (vendor `ark1668_i2s.c:123-312`): pad mux (external block:
0x1E4 |= 0x3F000000, 0x1E8 |= 0x700, 0x1F0 |= bit 10, 0x1D8 bit 31 set for
playback / cleared for capture; DAC block, playback: 0x1F0 |= bit 10), then
playback: SACR0 |= I2SEN|TFTH|SARADC_DATA with DAC_PD/VREF_PD cleared, SAIMR
&= ~(TFS|TUR), SAICR set then clear TXCR|TUR, SACR0 |= TDMAENA, SACR1 &=
~DIS_PLAY, DACR1 |= LRSW; capture: the SACR0 clear/set mask, 3 ms, SAIMR,
SAICR, SACR0 |= RDMAENA, ADCR0 = 0x1FF, SACR1 &= ~DIS_REC. `hw_params`: NCO.
`trigger`: playback start = `ark_audio_mute(1)` + 3 ms timer → unmute; stop =
cancel timer + mute. Probe: sys 0x6C clear bit 0/2, DMA data (SADR 0x80, 4
bytes, burst 16), register, `i2s_poweron` (SACR0: clear VREF_PD|DAC_PD, set
SARADC_POW_EN|BCKD). Codec probe: DACR0 = volumes.

### 2.2 Every deviation from the vendor code

1. Removed: probe writes to physical 0xE4A00000+0x1D8..0x1F0 (timer block),
   vendor `ark1668_i2s.c:888-908`; same as k419 patch 0006 (board notes A1).
2. Pad-mux / clock-mux writes logged when they change a register;
   module parameter `pad_mux=0` skips the pad-mux writes (default 1 = vendor).
3. `adcr0` module parameter: default 0x1FF (4.19), `-1` = do not write
   (stock 3.4 never wrote ADCR0, board notes A4).
4. Capture settle delay `mdelay(3)` → `usleep_range(3000, 3500)` (start-up may
   sleep).
5. Playback limited to 2 channels and S16_LE on the DAI (4.19's PCM already
   allowed only S16_LE; 16-bit mono through a 32-bit-per-frame FIFO would play
   two samples per frame).
6. DMA: only the used direction's channel is named in DT (`tx` for the DAC
   block, `rx` for the capture block); the vendor DT named both for both.
7. DMA residue (memory-side address) instead of the vendor's period-count
   pointer path; same register stock's pointer read.
8. `printk(KERN_INFO)` on every volume get/set → `dev_dbg`.
9. DT initial DAC volume 96/127 (stock driver 127, stock userspace 118,
   Limcet dtsi 112): the first sound should not be the loudest.
10. DMA `chan_priority = 1` as stock 3.4 (Limcet changed it to 0 because of
    eMMC contention; 6.12 has no other DMA user).
11. Mainline DMA behaviour kept where it differs harmlessly from the vendor
    fork: `dwc_config` burst/width verification, channel suspend/drain on
    terminate.

## 3. The BD37033 bus (opt-in)

- `CONFIG_I2C_GPIO=m` (+ `I2C_ALGOBIT=m`), group `modules/audio-bus`; `i2c-dev`
  is in the existing `i2c` group.
- Node `i2c-gpio-2` in `ark1668-p2000-spike.dts`, **`status = "disabled"`**:
  SDA `<&gpio0 9 GPIO_OPEN_DRAIN>`, SCL `<&gpio3 25 0>`, 5 µs, 100 ms,
  `scl-output-only` (stock i2c-gpio.2 pdata 0x805f64b4 [R]); alias `i2c2`.
- Opt-in = a separate image: `ark1668-p2000-spike-i2cgpio2.dts` includes the
  default tree and sets `status = "okay"`; `inner.sh` builds
  `zImage-spike-i2cgpio2` = the same zImage + that DTB. `verify.sh` checks
  that the default DTB has the node disabled, that the opt-in DTB differs only
  in that status, and that both images share the zImage bytes [B].
- No kernel codec for the BD37033 (task); no DT child (a client at 0x40 would
  also block `I2C_SLAVE` users).

Pad facts [R][L]: global GPIO 9 = pad LCD r7; live 0x1C0 = `0x11111111` keeps
pins 2–9 on the LCD function, and neither stock nor our 6.12 GPIO driver
remuxes GPIO 0–5, 8, 9. So bit-banging gpio0 line 9 most likely toggles only
the GPIO block, not the pad [I]: the bus is probably electrically dead from the SoC side. Limcet's scan on another unit (their Prado board: kernel buses and direct bit-bang on 9/121 and 3/2, GPIO 34 both ways) found no ACK at 0x40/0x41 either.
GPIO 121 (SCL) is pad-muxed to GPIO by the stock kernel's own request (0x1F0
bit 4).

## 4. `bd37033ctl` and the recovered sequence

`tools/bd37033ctl.c`, static armhf `build/k612/tools/bd37033ctl` (built by
`inner.sh`, `-Wall -Wextra -Werror`), also built for the host and run by
`verify.sh` in dry-run mode [B].

```
bd37033ctl [-d /dev/i2c-2] [-a 0x40] [-n|--dry-run] [-r RETRIES] [-g GAIN] COMMAND
  init | init-msn | volume DB|off | fader fl|fr|rl|rr|sub DB|off
  mute on|off | input a|b|c|d|e1|e2|d-diff|e-diff|short [muted|unmuted]
  raw REG BYTE... | probe --allow-probe
```

Options come first (so `volume -20` works). Each transaction is printed as
`write 0x40: <bytes>   # meaning` before it is sent; `-n` opens nothing and
sends nothing; `probe` (one zero-length write) refuses to run without
`--allow-probe`; no retries unless `-r`.

**Recovered: the stock 3.4 kernel driver's start-up** [R, disassembly of the
unit's Image: `bd37033_init` 0x80318a1c, `bd37033_set_default` 0x803187d0,
helpers 0x80317378..0x80317c3c; module parameters all −1, 0x806171c8]:

```
write 0x40: 01 a4 00 00 00 80 ff ff ff ff ff ff ff 00 00 00 80 80 80 00 81   # table from 0x01
write 0x40: 06 80     # select_input_channel(3 = D): mute
write 0x40: 05 03     #   input selector D single
write 0x40: 06 80     #   restore mute state (muted)
write 0x40: 03 08     # mixing_setup: loudness f0 800 Hz
write 0x40: 20 94     # master volume 0x94 (-20 dB)
write 0x40: 06 80     # input gain 0 (still muted)
write 0x40: 28 71     # front-left fader 0 -> clamped 0x71 (+15 dB); others stay 0xFF (off)
write 0x40: 06 00     # unmute
```

The first write relies on the chip's auto-increment through its select-address
list (01 02 03 05 06 20 28..2C 30 41 44 47 51 54 57 75, then FE = system reset
0x81 in the vendor table) [I: datasheet behaviour as the vendor code assumes].
Stock sent this to 0x41 and got no ACK; the vendor 4.19 source differs only in
selecting input B (1) instead of D (3) [R]. The stock userspace start-up
(`init-msn`, `libMsnSound` 0x9950) is a single 20-byte table
`a5 03 00 00 80 ff ff ff ff ff ff ff 00 00 00 80 80 80 00 82` [R], not used on
this unit. Value mappings for `volume`/`fader` (0x80 = 0 dB, 1 dB steps,
0x71 = +15, 0xCF = −79, 0xFF = off) and the input codes are the vendor
driver's (`BD37033.c:384-445`, `BD37033.h:137-147`) [R]; that they match the
ROHM datasheet is [I].

## 5. Build integration and results

`inner.sh`: patch 0009; ASoC sources and hooks; options (`DMADEVICES=y`,
`DW_DMAC`, `SOUND`, `SND`, `SND_SOC`, `SND_SIMPLE_CARD`, the three ARK options,
`I2C_GPIO` as `=m`); a **W=1** compile of `sound/soc/arkmicro/` and the four
patched DMA objects into `w1-audio.log` before the main build; both DTBs; module
groups with `load-order.txt`; `bd37033ctl`; `zImage-spike-i2cgpio2`.

`verify.sh` additions (all pass) [B]: every audio option `=m`; `DMADEVICES`,
`DMA_ENGINE`, `DMA_OF`, `SND_SOC_GENERIC_DMAENGINE_PCM`, `SND_PROC_FS`,
`SND_PCM_TIMER` and PipeWire's needs (`MEMFD_CREATE SHMEM TIMERFD EVENTFD EPOLL
SIGNALFD FUTEX POSIX_TIMERS INOTIFY_USER`) `=y`; no audio driver symbol in
`System.map`; vermagic of every new module and that each module's `depends`
are loaded earlier in its group; OF aliases of `dw_dmac`, I2S, DAC, ADC
modules; patch 0009 present; DT allow-list extended with
`arkmicro,ark1668-dma/-i2s/-sddac/-sdadc`, `simple-audio-card`, `i2c-gpio`;
DMA/I2S/card/clock node contents; the BD37033 bus disabled by default and the
opt-in image as described; `w1-audio.log` free of warnings; `bd37033ctl`
static ARM, its dry-run `init` bytes equal the sequence above, `volume -20` =
`20 94`, `probe` refused without `--allow-probe`.

Results [B]:

- `verify.txt` ends in **VERIFIED**; two consecutive `build.sh` runs gave the
  same **zImage-spike sha256
  `e1e3b1366b6e9d77b532109789e902abdd7f92871673dac815f2d4cd497ab880`**, 
  **4,254,273 bytes**; `zImage-spike-i2cgpio2` `621964ef…`, 4,254,269 bytes.
- Size: +11,901 bytes against `b2db5c17` (4,242,372): +9,824 compressed
  kernel, +2,077 DTB. The kernel part is what cannot be a module: the
  dmaengine core and `of-dma` (`DMA_ENGINE`/`DMA_OF` are bool), plus the PL011
  driver's DMA code that `DMA_ENGINE` switches on (inert: the MCU UART node
  has no `dmas`). The image is now **59,969 bytes over 4 MiB** (was 48,068).
- W=1: no warnings in the new and patched files.
- `modules/audio/load-order.txt`: `dw_dmac_core dw_dmac soundcore snd snd-timer
  snd-pcm snd-pcm-dmaengine snd-soc-core snd-soc-simple-card-utils
  snd-soc-simple-card snd-soc-ark1668-sddac snd-soc-ark1668-sdadc
  snd-soc-ark1668-i2s` (13); `modules/audio-bus`: `i2c-algo-bit i2c-gpio`.
  (`simple-card` before the ARK drivers is fine: the card binds when its
  components appear.)
- dtc warns once more than before (`unique_unit_address`: the DAC codec node
  shares 0xE4000000 with I2S 0, inherent to the vendor binding).

## 6. Userspace (stick root, no change needed)

`packages.txt` of the current stick root has **alsa-utils 1.2.14,
pipewire / pipewire-bin / pipewire-pulse 1.4.2, libspa-0.2-modules (ALSA SPA
plugin), wireplumber 0.5.8, pulseaudio-utils 17 (pactl), dbus-daemon 1.16.2 with
the session bus config, gstreamer1.0-alsa/-pulseaudio/-pipewire** [R].
`rootfs/build.sh` was not changed. Kernel side for PipeWire [B]: memfd, shmem,
timerfd, eventfd, epoll, signalfd, futex, POSIX timers, Unix sockets, SysV IPC
built in; `/dev/snd/*` appear through devtmpfs and the init bind-mounts `/dev`
and a tmpfs `/dev/shm` into `/newroot`; root may use SCHED_FIFO (no RT group
scheduling), rtkit is absent and not needed.

From "modules loaded" (section 9 step 3) to sound, inside the stick root
(`p2000-root sh`):

```sh
# ALSA directly (hw:0,0 accepts S16_LE, 2 channels only)
aplay -l; amixer -c 0 contents
gst-launch-1.0 audiotestsrc wave=sine freq=440 volume=0.1 num-buffers=150 ! \
  audio/x-raw,format=S16LE,rate=48000,channels=2 ! alsasink device=hw:0,0
arecord -D hw:0,1 -f S16_LE -c 2 -r 16000 -d 5 /tmp/cap.wav

# PipeWire with a PulseAudio socket, no systemd
mkdir -p /etc/pipewire/pipewire.conf.d /etc/wireplumber/wireplumber.conf.d
cat > /etc/pipewire/pipewire.conf.d/50-p2000-ark.conf <<'EOF'
context.properties = { default.clock.rate = 48000 default.clock.allowed-rates = [ 44100 48000 ] }
context.objects = [
  { factory = adapter args = {
      factory.name = api.alsa.pcm.sink  node.name = ark_dac  node.description = "ARK1668 DAC"
      media.class = Audio/Sink  api.alsa.path = "hw:0,0"
      audio.format = S16LE  audio.rate = 48000  audio.channels = 2  audio.position = [ FL FR ]
      api.alsa.period-size = 1024  priority.driver = 2000  priority.session = 2000 } }
  { factory = adapter args = {
      factory.name = api.alsa.pcm.source  node.name = ark_adc  node.description = "ARK1668 capture"
      media.class = Audio/Source  api.alsa.path = "hw:0,1"
      audio.format = S16LE  audio.rate = 48000  audio.channels = 2  audio.position = [ FL FR ]
      api.alsa.period-size = 1024  priority.driver = 1500  priority.session = 1500 } }
]
EOF
cat > /etc/wireplumber/wireplumber.conf.d/50-p2000.conf <<'EOF'
wireplumber.profiles = { main = { monitor.alsa = disabled  monitor.v4l2 = disabled  monitor.libcamera = disabled } }
EOF
export XDG_RUNTIME_DIR=/run/user/0; mkdir -p -m 0700 $XDG_RUNTIME_DIR
dbus-daemon --session --address=unix:path=$XDG_RUNTIME_DIR/bus --fork --nopidfile
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
pipewire > /tmp/pipewire.log 2>&1 &
sleep 1; wireplumber > /tmp/wireplumber.log 2>&1 &
pipewire-pulse > /tmp/pipewire-pulse.log 2>&1 &
sleep 2; pactl info; pactl list short sinks; pactl list short sources
gst-launch-1.0 audiotestsrc volume=0.1 num-buffers=150 ! pulsesink     # through PipeWire
```

The explicit nodes avoid depending on alsa-card-profile probing (no UCM or
`cards/*.conf` exists for a `simple-card` driver, so ACP would fall back to its
"multichannel"/pro-audio mappings); WirePlumber still does linking and default
nodes. Any process using `PULSE_SERVER=unix:/run/user/0/pulse/native` (LIVI's
`pulsesink`/`pulsesrc`, `pactl`) then works. Stopping: `kill` the three
daemons, then the dbus-daemon.

## 7. Kernel options added

`DMADEVICES=y` (pulls `DMA_ENGINE=y`, `DMA_OF=y`), `DW_DMAC=m`
(`DW_DMAC_CORE=m`), `SOUND=m`, `SND=m` (`SND_TIMER`, `SND_PCM`,
`SND_DMAENGINE_PCM` = m; `SND_PCM_TIMER`, `SND_PROC_FS`, `SND_JACK` in-module),
`SND_SOC=m` (`SND_SOC_GENERIC_DMAENGINE_PCM` inside `snd-soc-core`,
`REGMAP_I2C=m` selected, unused), `SND_SIMPLE_CARD=m`,
`SND_SOC_ARK1668_I2S/DAC/ADC=m`, `I2C_GPIO=m` (`I2C_ALGOBIT=m`).

## 8. Device tree (all inert until the module is loaded)

`clock-240m` (fixed 240 MHz), `dma-controller@e0000000`
(`arkmicro,ark1668-dma`), `i2s@e4000000` and `i2s@e8200000`
(`arkmicro,ark1668-i2s`, second reg = sys page, `nco-reg`, `dmas`, the capture
one `external-i2s`), `audio-codec@e4000000` (`arkmicro,ark1668-sddac`,
volume 96), `audio-codec-adc` (`arkmicro,ark1668-sdadc`), `sound`
(`simple-audio-card`), `i2c-gpio-2` (disabled), alias `i2c2`.

## 9. On-unit test procedure, cheapest first

Each step is a separate, approved unit action (standing rule). Shell lines run
on the unit over the existing SSH session; `p2000-root` runs inside the stick
root. Upload from the Mac with the same control socket `unit.sh` uses:

```sh
for f in kernel-boot/build/k612/modules/audio/* kernel-boot/build/k612/tools/bd37033ctl; do
  ssh -F /dev/null -S "$SOCK" "$HOST" "mkdir -p /tmp/kboot/audio && cat > /tmp/kboot/audio/${f##*/}" < "$f"; done
```

**Noise.** Steps 3–4 can click or pop (DAC power-up, DMA start). Steps 5, 6, 8
and 10 can make sound. Before step 3, turn the car's own volume low. The
first tone is a 440 Hz sine at **−20 dBFS** (`volume=0.1`) with the DAC volume
at **96/127**; raise either only after the first tone was heard at a
comfortable level.

**Step 1 — read-only, before any module.** What the vendor system left:

```sh
rd() { printf '%s=%s\n' "$1" "$(devmem $1 32)"; }
for a in 0xE0000398 0xE00003A0 0xE00003A8 0xE0000360; do rd $a; done          # DMA: CFG, CH_EN, ID, STATUS_INT
for n in 0 1 2 3 4 5 6 7; do b=$((0xE0000000 + n*0x58));
  for o in 0x00 0x08 0x18 0x40 0x44; do rd $(printf 0x%08X $((b+o))); done; done # SAR DAR CTL_LO CFG_LO CFG_HI
for b in 0xE4000000 0xE8200000; do for o in 0x00 0x04 0x08 0x0C 0x10 0x14 0x1C; do
  rd $(printf 0x%08X $((b+o))); done; done                                      # SACR0 SACR1 DACR0 SASR0 DACR1 SAIMR ADCR0
for o in 0x044 0x048 0x04C 0x050 0x06C 0x174 0x178 0x1C0 0x1D8 0x1DC 0x1E4 0x1E8 0x1F0; do
  rd $(printf 0x%08X $((0xE4900000+o))); done                                   # gates, I2S clock mux, NCOs, pad mux
for b in 0xE4600000 0xE4600020 0xE4600060; do rd $b; rd $(printf 0x%08X $((b+4))); done  # GPIO MOD/DATA banks 0,1,3
```

Success: values recorded. Expected [L/I]: CH_EN `0x0000` (no channel running
after the jump; if not 0, a stock DMA is still playing or, worse, capturing into
RAM: stop here and report); a channel CFG_HI of `0x00001002`/`0x00000002`/
`0x00018002`/`0x00000B82` left by stock **confirms the 5-bit layout on the live
hardware**; 0x48/0x50 `0xFFFFFFFF`; 0x6C bits 0 and 2 clear; 0x1E4
`0x3F14xxxx`, 0x1E8 bit 8–10 set, 0x1F0 bit 10 set (then the driver's pad-mux
writes are no-ops); 0x174 = the last stock rate (`0x00C00753` 48 k,
`0x06E4493E` 44.1 k); SACR0 of 0xE4000000 with DAC_PD/VREF_PD clear if stock
played since boot.

**Step 2 — CHANGES STATE (DMA controller globally disabled, every channel
stopped; silent).** `cd /tmp/kboot/audio; insmod dw_dmac_core.ko; insmod
dw_dmac.ko; dmesg | tail -3; ls /sys/class/dma`. Success:
`dw_dmac e0000000.dma-controller: DesignWare DMA Controller, 8 channels`,
`dma0chan0..7`. Failure: `-EINVAL` = DT/pdata parse (check
`dma-masters/dma-channels`); `request_irq` failure = VIC line 0 busy.

**Step 3 — CHANGES STATE (I2S probe: sys 0x6C bit clear, SACR0 DAC/VREF
power-up on both blocks, DACR0 = 0x6060 when the card binds: possible pop).**
`for m in soundcore snd snd-timer snd-pcm snd-pcm-dmaengine snd-soc-core
snd-soc-simple-card-utils snd-soc-simple-card snd-soc-ark1668-sddac
snd-soc-ark1668-sdadc snd-soc-ark1668-i2s; do insmod $m.ko || break; done;
cat /proc/asound/cards; ls /dev/snd; dmesg | grep -iE 'i2s|sddac|asoc|sys 0x' | tail`.
Success: card 0 named `ARK-SDDAC` (id `ARKSDDAC`), `pcmC0D0p pcmC0D1c controlC0
timer`, two `ark1668-i2s ... block at` lines, any `sys 0x...: a -> b` line
names a register the vendor had left different. Failure: no card and
`deferred` in `/sys/kernel/debug/devices_deferred` = a component missing
(DMA channel not granted: request line > nr_requests or wrong masters).

**Step 4 — CHANGES STATE (DMA runs, DAC fed with zeros; click possible, no
tone).** `p2000-root aplay -D hw:0,0 -f S16_LE -c 2 -r 48000 -d 3 /dev/zero;
grep dmac /proc/interrupts; devmem 0xE400000C 32`. Success: exits after ~3 s,
the `dw:dmac` interrupt count rose by roughly one per period (about 140 if aplay picks 1024-frame periods), SASR0 shows no
sticking underrun. Failure: `write error: Input/output error` after ~10 s =
no period interrupt (channel never requested by the I2S: check the channel's
CFG_HI = `0x1002`, CH_EN bit, SAR moving with repeated `devmem`); `BUG:
Unexpected interrupts` or `cyclic DMA unexpected xfer` = ring broken (patch
0009 bug).

**Step 5 — MAKES SOUND (−20 dBFS, DAC 96/127).**
`p2000-root gst-launch-1.0 audiotestsrc wave=sine freq=440 volume=0.1
num-buffers=150 ! audio/x-raw,format=S16LE,rate=48000,channels=2 ! alsasink
device=hw:0,0` (3.2 s). Success: a clean tone in the car. Silence with step 4
fine: the analog chain after the DAC is not passing (MCU/DSP source or mute
state, section 1.2): not a kernel fault; try step 6 and note what the car shows
as the source. Wrong pitch: NCO/clock (read 0x174: expect `0x02001388`).
Crackle: underruns (check SASR0 TUR, Wi-Fi load).

**Step 6 — MAKES SOUND.** Same at 44.1 kHz (`rate=44100`; 0x174 `0x02001542`);
`amixer -c 0 cset name='Left Playback Volume' 110` and right: louder.

**Step 7 — CHANGES STATE (capture block: pad mux to external I2S input,
SAR ADC on; silent).** `p2000-root arecord -D hw:0,1 -f S16_LE -c 2 -r 16000 -d
5 /tmp/cap.wav; od -An -t d2 -v -j 44 /tmp/cap.wav | awk '{for(i=1;i<=NF;i++){s+=$i*$i;n++}}END{print n, sqrt(s/n)}'`.
Success: 160000 samples, RMS above the noise floor when someone speaks.
Failure: `read error` after ~10 s = no bit clock from the external side
(BCKD/SYNCD are inputs, as stock) or RX request line wrong (CFG_HI `0xB82`);
all zeros = data pin/mux (`adcr0=-1` to compare with stock gain; reload the
module with `rmmod snd-soc-simple-card snd-soc-ark1668-i2s` first).

**Step 8 — CHANGES STATE (daemons), MAKES SOUND on request.** The PipeWire
commands of section 6; success: `pactl list short sinks` shows `ark_dac`;
`gst-launch-1.0 audiotestsrc volume=0.1 num-buffers=150 ! pulsesink` plays.

**Step 9 — opt-in bus, CHANGES STATE (another jump; drives gpio0 9 / gpio3
25).** Jump to `zImage-spike-i2cgpio2` (unit.sh boots `zImage-spike`; copy the
variant over it in `build/k612/` for that one jump, or extend unit.sh). Then:
`chmod 755 /tmp/kboot/audio/bd37033ctl; cd /tmp/kboot/audio`; read the GPIO banks (step 1 lines), load the `i2c` group's `i2c-dev.ko`,
`i2c-algo-bit.ko`, `i2c-gpio.ko`; `ls /dev/i2c-2`; read the banks again
(expected: gpio0 bit 9 input, gpio3 bit 25 output high). Watch the screen's red
channel while running `./bd37033ctl -n init` (dry run, sends nothing), then
`./bd37033ctl probe --allow-probe` and `./bd37033ctl -a 0x41 probe
--allow-probe` (one bus transaction each; with SDA on the LCD r7 pad a short
red-MSB glitch is possible). Success: `ack`. Expected [I]: `FAILED: Remote I/O
error` at both, i.e. no BD37033 on this bus.

**Step 10 — only if step 9 acked: MAKES SOUND.** `./bd37033ctl mute on`, then
`./bd37033ctl init` (ends unmuted: input D, master −20 dB, front-left +15 dB),
`./bd37033ctl volume -40`, then raise. Undo: `./bd37033ctl mute on`.

Undo for steps 2–8: stop the daemons, `rmmod` in reverse load order. A power
cycle returns the unit to stock.

## 10. Most likely to be wrong on first contact, ranked

1. **Silence downstream of a working DAC** [I]: the analog path after the
   SoC (ADAU1701 and MOST/amplifier) is controlled by the MCU (`SoundType=5`),
   and 6.12 sends nothing to the MCU. Steps 4–5 separate this from a kernel
   fault.
2. **DMA variant** [I]: cyclic code and the 5-bit layout are new and unrun;
   step 1's CFG_HI read-back of stock's channels and step 4's interrupt count
   are the checks. Masters as stock pdata; if transfers error out, swap the
   last two DMA cells.
3. **Capture without a bit clock** [R+I]: capture takes BCLK/LRCLK from the
   external side, as stock; arecord times out if that device is idle.
4. **Pad-mux/clock-mux writes** [I]: vendor read-modify-writes at every stream
   open (0x1F0 bit 10 etc.). Step 1 shows whether they change anything;
   `pad_mux=0` turns them off.
5. **Pops** at DAC power-up (probe) and stream start [I]; mitigated only by
   the 3 ms mute window as stock.
6. **Period interrupts under Wi-Fi load** [I]: HI tasklet as the vendor;
   watch for XRUNs with CarPlay video running.
7. **44.1 kHz clock** 0.003 % fast with the 4.19 NCO formula [R]: harmless,
   PipeWire rate-matches; switch to stock's exact values if it matters.
8. **BD37033 bus** [R+I]: almost certainly dead from the SoC (SDA pad on the
   LCD function, nothing ever answered); kept opt-in only.
