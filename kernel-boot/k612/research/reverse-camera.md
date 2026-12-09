# Reverse camera on Linux 6.12 (2026-12-06)

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Offline work: stock analysis, a design, a port (`kernel-boot/k612/src/revcam/`)
and a test plan. Nothing was run on the unit and nothing was sent to the MCU.

Legend: **[V]** verified in code, a binary or a log (path:line or address);
**[I]** inferred; **[U]** unknown, needs the unit. Vendor kernel addresses are
in `kernel-boot/build/vendor/Image` (load 0x80008000) with names from
`validation/mcu-soc-protocol-20261119/kernel/kallsyms.txt`; Limcet paths are
relative to `.local/research/linux-arkmicro/linux/`.

## 0. Summary

- Stock path: MCU → GPIO 5 low → `/dev/carback` work → `dvr_enter_carback` →
  RN6752 (I2C bus 1 at 0x2c) feeds BT.656 into the SoC's ITU-656 block, which
  DMAs fields to RAM; the hardware deinterlacer DMAs 720x480 frames; the LCD
  controller's VIDEO2 layer scans them out and scales them to 1280x480. No
  pixel is touched by the CPU. The app hides fb0 (or the kernel does after
  500 ms). Guidelines are zlib images from the `reversingtrack` partition,
  painted by the kernel on OSD3.
- Recommended 6.12 design: an out-of-tree kernel driver (`ark-revcam.ko`)
  that does the same in kernel space, independent of userspace, but shows the
  picture on **VIDEO1**, which the firmware priorities put above everything,
  so CarPlay (VIDEO2) and the UI (OSD1) keep running untouched underneath.
  Expected picture ≈ 0.25–0.35 s after GPIO 5 goes low, ≈ 0.8–0.9 s after the
  gear change (GPIO 5 itself lags the MCU's 13/13 by ~450 ms) [I].
- Ported: `ark-revcam.ko` with three modes (0 read-only probe, 1 capture to
  RAM, 2 display on reverse), stock's RN6752 tables extracted byte for byte
  from the vendor kernel, a DT snippet. W=1 `-Werror` clean against 6.12.118
  with both the spike and the install-nand configuration; not loaded anywhere.

## 1. What stock does, end to end

### 1.1 Signal chain

| Step | Stock behaviour | Evidence |
| --- | --- | --- |
| MCU | Decides reverse from CAN or a wire (setting 0x8A); powers the camera (PC10) at once, switches its video mux (PB0/PB1), sends 13/13 bit1 within 100 ms, 16/16 `01` ~400 ms later | `docs/vendor-system/MCU.md:165-175` [V code] |
| GPIO 5 | Goes low 446–452 ms after 13/13 bit1, back high with the same lag on release; very likely an MCU output | `docs/vendor-system/MCU.md:224-243`, `kernel-boot/README.md:760-771` [V unit] |
| Kernel carback | `/dev/carback`: GPIO 5 both edges, 30 ms debounce, work item; on low: wait ≤ 500 ms for the app's APP_ENTER_DONE, else hide OSD1 (`ark_disp_set_layer_en(0,0)`), then `dvr_enter_carback()`; on high: `dvr_exit_carback()`, wait for APP_EXIT_DONE, else show OSD1 | Limcet `drivers/soc/arkmicro/ark-carback.c:235-292`; stock `carback_int_work` 0x8030f30c (`board_wdt_carback.txt:1969-2330`) [V] |
| Boot in reverse | `carback_first_enter()` at the end of the ITU probe starts the camera if GPIO 5 is already low | `ark-carback.c:84-98`, called from `ark1668_itu656.c` probe [V] |
| App | `libCarReversing` reads `/dev/carback` only, sets app state 4, draws radar/track from MCU 16/10, 16/11, 16/12, 16/16 | `validation/mcu-soc-protocol-20261119/reverse.md` Q2 [V code] |
| Unit log | `dvr_enter_carback`/`dvr_exit_carback`, `ARKFB_HIDE_WINDOW when carback`; camera detected as 720P25 then `CVBS_NTST` | `docs/vendor-system/MCU.md:223-229` [V unit] |

### 1.2 RN6752 video decoder

| Item | Value | Evidence |
| --- | --- | --- |
| Bus | i2c-gpio.1: SDA = GPIO 3, SCL = GPIO 2 (gpio0 lines 3/2), 5 µs, timeout 10 jiffies (100 ms at HZ 100), SCL output only | pdata 0x805f64c8, device `i2c-gpio` id 1 at 0x805f4bd0 [V Image] |
| Address | 0x2c on bus 1 (`1-002c`, driver `rn6752` bound on the unit) | board info 0x805e1e60 entry 4 [V Image]; `docs/evidence/dsp-probe-20261115.json:24-25`, `docs/vendor-system/SETTINGS.md:253` [V unit] |
| Reset | GPIO 0 (gpio0 line 0): pad to GPIO mode (`ark_sys_pad_config_gpio_mode(0)`: sys 0x1E4 [1:0] = 0), low 30 ms, high, 60 ms; then reg 0xD3 = channel (0), 0x1A = 0x83 (no blue screen). Soft reset (0x80 = 0x31, 100 ms, 0x30) only without a reset GPIO | `rn6752_init` 0x8030ee6c, `rn6752_reset` 0x8030edd8, reset field = 0 stored at 0x8030ef74 [V Image] |
| ID | regs 0xFE:0xFD = 0x0401 RN6752, 0x0501 RN6752M, 0x2601 RN6752V1 | `rn6752_check_id` 0x8030e050 [V Image] |
| Pre-init (M, V1) | 0xE1=0x80, 0xFA=0x81, six reads of 0xFB (ROM), then 0xEF/0xE7/0xFC/0xFF/0x03 writes chosen by ROM bytes 5/6 | `rn6752m_pre_init` 0x8030dbc0 = Limcet `drivers/media/i2c/rn6752.c:1558-1599` [V] |
| Format tables | 13 tables (3 chips × CVBS PAL/NTSC, 720P25/30, M 1080P). Stock's bytes differ from Limcet's 4.19 at least for the V1 (NTSC: reg 0x28 = 0x92 in stock, 0xB2 in 4.19; 720P25: 4.19 adds 0xF0 = 0x1F), so the port uses stock's bytes (11 tables; 1080P not needed) | byte comparison of the vendor Image with Limcet `drivers/media/i2c/rn6752.c`; `src/revcam/rn6752-tables.h` [V] |
| Detection | V1/RN6752: write 0x49=0x81, 0x19=0x0A; status reg 0x00 bit4 must read 0 five times 50 ms apart; format from bits 7..4,0 (0x01/0x81 NTSC, 0x00/0x80 PAL, 0x20/0x21 720P25/30, 0x40/0x41 1080P). M: reg 0x00 stable 20 times 15 ms apart | `rn6752v1_input_signal_check` 0x8030deec, Limcet `rn6752.c:1601-1762` [V] |
| Start sequence | Boot: reset, ID, 720P default table. On reverse: detection; if the format differs, load its table and restart the ITU (`rn6752_test_and_dvr_restart`). Hence the unit's log "720P25 then CVBS_NTST" | strings `----------------->CARBACK_CAMERA_MODE_*`, `rn6752 dvr_restart mode:%d` in `kernel-boot/build/vendor/strings.txt` [V]; order [I] |
| Static mode | `carback_camera_mode` (U-Boot env, factory menu: Auto, CVBS-PAL, CVBS-NTSC, AHD 720P 25/30) skips detection | `docs/vendor-system/SETTINGS.md:253`; stock reads it from `itu656info_param`+0x48 at 0x8030f06c [V] |
| Output | BT.656 8-bit, embedded syncs (`INPUT_SEL` = 1); NTSC: 720 samples × 240 lines per field, interlaced. Limcet marks the V1's PAL table progressive "only for msn" (MSN = this vendor) | `ark1668_itu656.c:372-460`, `rn6752.c:28` [V]; PAL on this unit [U] |

The unit's camera is analogue NTSC through the RN6752 [V unit]; the chip
variant is [U] (the probe below reads it).

### 1.3 SoC video input (ITU-656 block, 0xE0800000)

| Item | Value | Evidence |
| --- | --- | --- |
| Registers | MODULE_EN 0x000 (bit2 = 1 stops RAM write-back, bit1 = bypass to LCD), IMR 0x124, ICR 0x128, ISR 0x12C, measured lines/field 0x8F4, samples/line 0x8F8, deltas 0x8FC, INPUT_SEL 0x900, ENABLE 0x930, SIZE 0x938, DEST1/2 0x950/0x954, DATA_OUT_NUM 0x958, OUTLINE 0x95C | Limcet `include/linux/soc/arkmicro/ark1668_itu656_regs.h` [V] |
| Interrupt | VIC-low 12 ("dvr_itu656"); field, total-line-changed, active-pixel-changed | stock `request_irq(12)` in `ark_itu656_probe` 0x8030c850 [V]; Limcet `ark1668.dtsi:628-638` [V] |
| Clocks, reset | sys 0x50 bit12, 0x4C bit2, 0x44 bit10; soft reset 0x74 bit9 (pulse 1 ms); sys 0x64 bit0 set on enable | `ark1668_itu656.c:372-390, 470-478` [V]; on 6.12 the cold-boot fixups already open every gate (`ark1668-p2000-install.dts:142-150`) [V] |
| Pads | Channel 1 on every path in stock 3.4 (`dvr_init` stores 1 in all three branches); CH1 = sys 0x1E8 [7:4] = 5 and 0x1EC [24:16] = 0x1FF | `dvr_init` 0x80309e7c-0x80309ea4, `itu656_pad` 0x80309968 [V Image]. Stock leaves 0x1EC = 00000BBF while not reversing (`ark1668-p2000-install.dts:197-204`) [V] |
| Sequence | `dvr_start`: pads → clocks/reset → write-back off, INPUT_SEL 1, deltas, DEST1/2, IMR field, ENABLE = two-field, YUYV, auto H filter, 444→422 filter, Cb first → global enable + line-change IRQ. The line-change IRQ arms a 50 ms timer that reads the measured size, programs OUTLINE/DATA_OUT/SIZE, discards 10 fields and enables write-back | `ark1668_itu656.c:690-703, 822-940, 1249-1290` [V] |
| Buffers | Stock: `__get_free_pages` 6.6 MB (CVBS) or 12.4 MB (1080P); 4 field buffers (720×288×2) and 3×2 frame buffers (720×576×2) | `ark_itu656_probe` 0x8030c808-0x8030c818, `dvr_init` 0x80309cf0 [V] |

### 1.4 Deinterlacer (0xE0D00000, VIC-low 31)

Per field the ITU interrupt programs the next field buffer and starts a
motion-adaptive deinterlace of three consecutive fields into one 720×480
YUV422 frame (`deinterlace_process`, `ark1668_itu656.c:510-636` [V]); its
interrupt (`:942-1033`) marks the frame ready. Stock does this for every field
(60 frames/s for NTSC, alternating odd/even outputs) [V].

### 1.5 Display

- Stock puts the camera on **layer 4 = VIDEO2** (`ark_disp_set_layer_en(4,1)`
  in `ark_itu656_display_int_handler` 0x8030a9d4 [V]); geometry from
  `ark_itu656_display_init` (crop 2 lines top, 4 bottom, 12 px right; format
  VYUY, scaled to the panel) (`drivers/video/fbdev/arkmicro/ark1668_lcdc_funcs.c:736-764`) [V].
- The frame address is set from the LCD driver's vsync work
  (`ark1668_lcdfb.c:586-592` → `ark_itu656_display_int_handler`) [V]. So:
  capture, deinterlace and scan-out are all DMA; the CPU only does register
  writes in three interrupt/work paths. No CPU copies (the copying "mirror"
  path is used only for mirrored cameras) [V].
- Priorities (LCDC 0x60/0x64 = `03000204 / 00033001` on the unit,
  `cold-boot-contract.md:80` [V]) encode, in the order video1, osd1, osd2,
  osd3, video2 (`arch/arm/boot/dts/tyw-dashboard.dts:87-88` [V]): VIDEO1 4,
  OSD1 2, OSD2 0, OSD3 3, VIDEO2 1. CarPlay on VIDEO2 is proven to sit under
  the UI on OSD1 (`video-display-dmabuf.md:267-270` [V]), so a higher number
  is on top [I]; then VIDEO1 is topmost and OSD3 (stock's guidelines) is
  above VIDEO2, which matches stock's stacking [I].

### 1.6 reversingtrack partition and guidelines

- NAND partition 10, `reversingtrack`, 0x7920000 size 3 MiB, 1234 of 1536
  pages used (`nand-driver-port.md:108,123,499`) [V].
- Stock 3.4 has an in-kernel track painter: "zlib uncompress track error",
  "reservingtrack check failed", "osd3 already used for carback track",
  CARBACK_IOCTL_STRACK_* (`kernel-boot/build/vendor/strings.txt`) [V]. Limcet's
  `drivers/soc/arkmicro/carback/ark_track.[ch]` has the format: header magic
  `RSTK`, track/car/radar rectangles, per-angle images (`ark_track.h:18,
  220-307`) [V]. The app chooses the image by steering angle via ioctl
  0x40049a09 from MCU 16/11 (`reverse.md` Q2) [V]. That the 3.4 painter is
  the same code [I].
- U-Boot does not show a camera; it only reads GPIO 5 once to skip the
  updater while reversing (`uboot-recovery.md:118-121, 539-545`) [V].

## 2. Design for 6.12

| Option | Start latency | CPU while reversing | Independent of userspace | Effort |
| --- | --- | --- | --- | --- |
| A. Kernel driver: GPIO 5 → capture → deinterlacer → LCD video layer (stock's path) | ~0.25–0.35 s after GPIO 5 [I] | two IRQs per field pair, no copies | yes | one module (done) |
| B. V4L2 capture driver + userspace display (LIVI's GStreamer camera player, arkfb sink) | + process wake-up, pipeline start, first-frame negotiation: typically 0.5–1.5 s more [I] | GStreamer per frame; deinterlace in software unless also exposed | no (UI must be alive) | V4L2 driver + LIVI integration |
| C. ITU bypass straight to the LCD (MODULE_EN bit1) | lowest | none | yes | replaces the whole panel timing; no scaling/overlay; not what stock used [I] |

**Recommendation: A**, the stock data path in an out-of-tree module, with
three deliberate changes:

1. **VIDEO1 instead of VIDEO2.** CarPlay's video is on VIDEO2 through the LCD
   driver's own render queue (`livi-arkfb-sink.md`); taking VIDEO2 would need a
   lock in the LCD driver against CarPlay's frames. VIDEO1 is unused [V: no fb3 user in our stack], has the
   same scaler code path (`ark1668_lcdc_set_video_scal` handles both) [V], and is topmost [I], so nothing has to be hidden and nothing
   restored. Bandwidth with OSD1 + VIDEO2 + VIDEO1 + capture + deinterlacer is
   roughly 0.4 GB/s [I], well inside the DDR budget [U exact].
2. **Deinterlace even fields only** (30 frames/s): half the deinterlacer
   traffic, no busy-wait in the IRQ (stock spins until the previous run ends).
3. **Poll GPIO 5** every 20 ms with a two-sample debounce (our GPIO driver has
   no interrupts, `src/gpio-arkmicro.c:9`) [V]. Cost: one MMIO read 50 times a
   second; latency ≤ 40 ms.

Latency estimate (camera already powered by the MCU for ~450 ms):
poll + debounce ≤ 40 ms, start ~2 ms, first field + line-change IRQ ~17–33 ms,
measure timer 50 ms (stock's value), 4 discarded frames ~133 ms → **picture
≈ 0.25–0.35 s after GPIO 5**, ≈ 0.7–0.8 s after 13/13 bit1, ≈ 0.8–0.9 s after
the gear change [I]. The decoder is pre-loaded with the NTSC table at module
load, so no detection is on the critical path (detection runs in parallel
and restarts only if the format differs). Well inside the 2 s rule. A later
option: start capture on the MCU's 13/13 bit1 (450 ms earlier) through a
sysfs hint from the MCU listener, if the camera delivers video by then [U].

**OpenP2000 / CarPlay reaction.** Nothing is required for the picture. For
correctness of the phone side, the MCU listener can turn 13/13 bit1 into
LIVI telemetry `reverse` (`livi-core telemetry set reverse=true`, field
`livi-core-proto/src/telemetry.rs:91` [V]): LIVI then sends CarPlay
`LimitedUi(true)` and `VideoAllowed(false)` (`livi-core/src/cp_telemetry.rs:98-113`
[V]). LIVI's own camera auto-switch (`projection/screens.rs:8-22, 46-53`) needs
a V4L2 camera and a `cameraId`, so it stays off and does not compete [V]. No
"car in reverse" message to CarPlay exists in the fork beyond gear/limited UI
[V search]. Stock's audio duck in reverse (`ReversingVolumeCut`,
`docs/vendor-system/SETTINGS.md:391`) is a later userspace step.

**Guidelines (later).** Inputs: MCU 16/11 steering, 16/16 overlay enable,
16/10 radar. Two ways: (a) load the `reversingtrack` images (read-only mtd
read, zlib, `RSTK` format) and show the one for the angle on OSD3 while
writing the priority register so OSD3 sits above VIDEO1 during reverse; (b)
draw simple lines on OSD3 from the UI. Both need a priority swap (VIDEO1 4 ↔
OSD3 3) only while reversing, and the LCD driver must tolerate it [U].

## 3. What was ported (`kernel-boot/k612/src/revcam/`)

| File | Content |
| --- | --- |
| `ark-revcam.c` | the driver (1250 lines) |
| `rn6752-tables.h` | 11 stock tables, generated |
| `gen-rn6752-tables.py` | regenerates the header from the vendor Image + kallsyms (Image sha256 `5cb0f674…b627`) |
| `ark1668-p2000-revcam.dtsi` | DT snippet (section 4) |
| `Kbuild`, `Makefile` | out-of-tree build, `-Werror` |

Behaviour:

- **mode=0 (default), read-only probe.** Reads RN6752 ID (0xFE/0xFD), status
  0x00 eight times 20 ms apart, 0x26, 0xAF, 0xD3, counters 0x75–0x79;
  gpio0 MOD/RDATA (lines 0, 2, 3, 5); sys pads 0x1C0/0x1DC/0x1E4/0x1E8/0x1EC/0x1F0,
  0x64, ITU clock gates and reset; ITU registers only if clocked and out of
  reset; LCDC CONTROL (VIDEO1/2 enable), priorities, timing. Writes nothing to
  the decoder, ITU, deinterlacer or LCD. Report in the kernel log and
  `/sys/devices/platform/p2000-revcam/status`. The only side effect of hand
  loading is that i2c-gpio takes GPIO 2/3 as the bus pins (SCL output high,
  SDA open drain), as stock had them.
- **mode=1, capture to RAM.** At load: decoder reset (GPIO 0, stock timing),
  channel 0, no blue screen, ID, pre-init, stock NTSC table. On reverse (or
  `echo 1 > force`): capture, deinterlace, after `capture_frames` (30) frames
  stop writing; `frame` (YUV422, width×height from `status`) and `field`
  (raw field) are readable after reverse ends. No display change.
- **mode=2, display.** As mode 1, but each frame goes to VIDEO1 (`layer=3`)
  scaled to `out_w`×`out_h` (1280×480) through the LCD driver's exported
  `ark168vin_set_display`/`ark168vin_set_scal`; hidden on release. The enable
  bit is re-checked every frame because the LCD driver's CONTROL updates are
  unlocked read-modify-writes.
- Without a DT node (`board=1`): registers `i2c-gpio.1` with a GPIO lookup
  (gpio0 3/2) and `p2000-revcam` with stock addresses, VIC-low 12/31 mapped
  through the VIC node, GPIO 5 (active low) and GPIO 0 (active low). With the
  DT node from the snippet it binds to that instead.
- Buffers: 4 fields + 4 frames from CMA, 4.9 MiB (`ahd=1`: 8.8 MiB), allocated
  at load, never at reverse time.
- Logs for latency: `reverse on`, `capture started`, `picture shown`.

Compile status (own throwaway container `p2000-k419:0.3`, own volume, removed
afterwards; kernel.org 6.12.118 sha256 `0830846…a5a5`): `M=… W=1` with
`-Werror` against (a) `kernel-boot/build/k612/config` and (b)
`kernel-boot/build/k612/install/nand/config`, both via `olddefconfig` on the
pristine tree: **no warnings** (only modpost's "no Module.symvers"). Every
imported symbol has a `__ksymtab_` entry in both kernels' `System.map`
(including `ark168vin_set_display`, `ark168vin_set_scal`,
`gpiod_add_lookup_table`, `irq_create_of_mapping`) [V]. The install-nand
kernel has `CONFIG_LOCALVERSION="-install-nand"` and its module tarball has
no `i2c-gpio`/`i2c-algo-bit`, so those two were built from the same tree for
it. Artifacts (ignored dir) `kernel-boot/build/k612/revcam/nand/`, vermagic
`6.12.118-install-nand mod_unload ARMv7 p2v8`:

```
50e6c5899450c8f99956a958afd9535826175ac87b8fd64dda335db570d56381  ark-revcam.ko
5855bf44053747f5f72c6bfdeb00e12966c6ad7b68f700ca021b17536cee45ab  i2c-algo-bit.ko
879f7662ffbd132b80ed0f267d675cac77045d478a30803a49be62fab4a23052  i2c-gpio.ko
```

Source `ark-revcam.c` sha256 `9f9282d8…a43e`. Not loaded or run anywhere.

## 4. Integration notes (not applied; other agents own these files)

1. **Device tree:** `src/revcam/ark1668-p2000-revcam.dtsi` adds `i2c-gpio-1`
   (alias `i2c1`) and `reverse-camera@e0800000`. Checked: the install tree with
   the snippet compiles with the same 2 dtc warnings as without, and the diff
   is exactly the two nodes and the alias. Include it at the end of
   `ark1668-p2000-install.dts` only after step 3 of the test plan passes.
2. **Modules:** add `i2c-algo-bit`, `i2c-gpio` and `ark-revcam` (mode=2) to
   the install module set and load them from `install/p2000-autostart` before
   the UI (early, for a boot in reverse). Building `ark-revcam` built-in later
   would cover reverse during boot fully.
3. **LCD driver (`patches/0001`/`0010`):** `ark1668_lcdc_set_video_en`/
   `set_osd_en` do unlocked RMW of LCDC CONTROL; a spinlock there would make
   the per-frame re-check unnecessary.
4. **GPIO driver:** interrupts (bank IRQ VIC-low 1, INTEN 0x08, INTLEVEL 0x0C,
   INTGEN 0x10, debounce 0x80/0xA0, Limcet `drivers/gpio/gpio-ark.c:24-30`)
   would replace polling; not needed for latency.
5. **MCU listener / openp2000-keys:** emit `{"signal":"reverse","on":…}` from
   13/13 bit1 next to the headlight line and push LIVI telemetry `reverse`
   (section 2).

## 5. On-unit test plan (each step needs the user's approval)

Copy `kernel-boot/build/k612/revcam/nand/*.ko` to the unit (stick) and check
the hashes above. Unit on the install-nand kernel. Watch `dmesg` in a second
session.

**Step 1 – I2C probe only** (parked, ignition on; once not reversing, then
optionally once with reverse engaged; read only):
```
insmod i2c-algo-bit.ko; insmod i2c-gpio.ko; insmod ark-revcam.ko
cat /sys/devices/platform/p2000-revcam/status
rmmod ark-revcam; rmmod i2c-gpio; rmmod i2c-algo-bit
```
Pass: decoder ID 0401/0501/2601; GPIO 5 high (low while reversing); status
reg bit4 = 1 without camera power, 0 with signal while reversing. If "no
answer": check GPIO 0 (decoder reset) in the report: held low means the
decoder is in reset after a cold start (step 2 releases it).

**Step 2 – one frame to RAM, no display change** (reverse engaged; car held
by the brake; camera powered by the MCU):
```
insmod i2c-algo-bit.ko; insmod i2c-gpio.ko; insmod ark-revcam.ko mode=1
# shift into R; wait for "captured 30 frames"; shift out of R
cat /sys/devices/platform/p2000-revcam/status
cat /sys/devices/platform/p2000-revcam/frame > /mnt/<stick>/revcam-frame.yuv
cat /sys/devices/platform/p2000-revcam/field > /mnt/<stick>/revcam-field.yuv
rmmod ark-revcam
```
Writes: decoder reset/config, ITU pads (0x1E8/0x1EC as stock), ITU and
deinterlacer registers, sys 0x64 bit0 (restored). On the Mac:
`ffmpeg -f rawvideo -pix_fmt uyvy422 -s 720x480 -i revcam-frame.yuv f.png`
(try `yuyv422` if the colours are wrong; byte order [U]). Pass: a camera
picture; `status` shows ~240 lines × 720 samples, no deinterlace errors.

**Step 3 – display on reverse** (same conditions, CarPlay may run):
```
insmod … ark-revcam.ko mode=2
# shift into R and out several times
```
Pass: picture over the UI/CarPlay within ~0.3 s of `reverse on` in dmesg,
gone on release, CarPlay unaffected afterwards. Measure: timestamps of
`reverse on` → `picture shown`, and against the MCU log's 13/13 if the
listener runs. Fallback if VIDEO1 is not on top: `layer=4` (stock's layer;
then CarPlay's video must be stopped first).

## 6. Open questions

1. RN6752 variant and its state after a U-Boot cold start (GPIO 0 level) [U];
   step 1 answers both.
2. Priority direction (VIDEO1 on top) [I]; step 3.
3. Whether the address write takes effect at vsync (tearing) [U].
4. Byte order of the captured YUV422 in RAM vs. the layer's VYUY setting [U];
   stock's combination is kept, step 2 shows it.
5. PAL progressive vs interlaced on this vendor's V1 table [U]; irrelevant for
   the NTSC camera.
6. sys 0x64 bit0 meaning [U]; set as stock does and restored on stop.
7. Camera power-up time after the MCU switches PC10 [U]; decides whether
   starting on 13/13 bit1 helps.

## 7. On the unit (2026-12-07, install-nand kernel `77006203…`, root `78ff8b32…`)

User-approved steps over SSH; modules copied to `/tmp`, hashes as in section 3, unloaded and removed
afterwards.

- **Mode 0, parked, not reversing:** decoder `no answer (-6)`: GPIO 0 (decoder reset) output low, as
  section 6 question 1 expected after a U-Boot cold start. GPIO 5 high. ITU clocked, idle.
- **Mode 1:** the reset release works: ID 0401 = **RN6752**, NTSC table loaded (41 writes).
- **The MCU never reported reverse** with the engine running and R engaged: 13/13 payload `0c`
  (reverse=0) every 8 s, GPIO 5 high, no 16/16. Stock sends the car settings 16/83, 8A, 84, 87, 93,
  94 after 13/59 at every boot (`docs/vendor-system/MCU.md`); our firmware sends only 13/59, and no 16/83 or 16/8A
  was announced at start. The user's stock setting (userdata `/msncfg/carsetting.ini`, mounted
  read-only for the read) is `SetItem131=1` (aftermarket camera); `SetItem138` unset = 0 (Parking Key).
- **One frame sent (user-approved) through the TX gate: `fa 00 16 83 01 01 6f af`** (16/83 = 1,
  the stock value) at uptime 504.30. Within ~40 ms: 13/13 `0e` (reverse=1), 16/16 `01` (rear
  overlay) 400 ms later, GPIO 5 low, the driver's `reverse on` at 504.74. **So the MCU had lost or
  never had its camera setting; it does not use the backup-register value without the SoC sending
  it, or the value was None.** The second frame (16/8A `00`) was refused (`open` while the gate was
  still closing, EBUSY) and not sent; reverse detection did not need it.
- **No picture: the camera gives no video.** RN6752 status 0x00 `90 90 10 10 10 10 10 90` (bit 4 =
  no video) while reversing, after a fresh reset and setup with the camera powered; 0x26 `05`,
  channel 0. The user reports the car's camera may be broken (no signal for a while, on stock too).
  ITU656 configured (input 1, 720 samples, 0 lines). Pads as stock (0x1E8 `750`, 0x1EC `01ff0bbf`).
- **Proven chain:** MCU setting → MCU reverse (13/13 bit1, 16/16) → GPIO 5 → driver → decoder reset,
  ID, table → ITU input. **Open:** a picture (needs a working camera), mode 2 display, and sending the
  car settings from `carsetting.ini` at every boot (one gated session after 13/59, stock's order
  and spacing: 30 ms; a gate session per frame, or one `open 48`).

### 7.1 Car settings, steering and parking sensors (same session)

- The five other stock setting frames sent (user-approved), one gate session of 8 bytes each, 2 s
  apart: 16/8A `00`, 16/84 `00`, 16/87 `00`, 16/93 `01`, 16/94 `01` (values: stock defaults; only
  `SetItem131` is saved on this unit). All six are now set as stock sets them.
- **16/11 steering** began right after 16/93 = 1, **16/10 radar** right after 16/94 = 1; neither came
  before. So the MCU had none of the six settings (or not these values) under our firmware.
- **16/11** (3 bytes), every ~200 ms while the wheel moves, ~0.7 s otherwise: byte 0 = side (0 / 1),
  byte 1 = 0, byte 2 = magnitude 0..0x14 (20). The user turned lock to lock: 0 → 0x14 on side 0,
  back to 0, 0 → 0x14 on side 1, back. 20 steps per side, already scaled by the MCU (likely the guideline
  image index; stock `CarTrackImgMaxAngle`, `TrackAngleReverse` in the app). Which side is left: [U].
- **16/10** (8 bytes, about every 0.3–1.5 s): 34 frames, only two patterns: all zero, and
  `00 00 00 00 06 06 00 00` (bytes 4 and 5 = 6). Likely 4 rear + 4 front (or the reverse) sensor
  distances; byte meaning and scale [U] (stock `RadarDialog::updateRadarDatas`).
- **Reverse did not end when the user shifted out of R**: 13/13 stayed `0e` and 16/16 `01` kept
  coming, radar kept arriving (≥ 20 s after). With reverse condition 0 = Parking Key the MCU follows
  the park/PDC state from CAN, not the gear [I]; BMW PDC stays on after R until speed or its
  button. Option 2 (Gear Position) would follow the gear. Not yet checked which one stock showed.
- **16/8A = 2 (Gear Position) sent (user-approved; the user's stock choice was gear, lost from
  userdata).** The MCU kept reverse until the next gear change; the user shifted into R and out:
  13/13 `0c` (reverse=0), GPIO 5 high, 16/10 and 16/11 stopped. So with Gear Position reverse follows
  the gear; with Parking Key it follows the PDC state. Boot default for this unit: 0x8A = 2.
  Listener timestamps count from its own start (about 18.5 s after boot), not uptime.

## 8. Boot settings and listener signals (built offline, not yet run on the unit)

Status: written and host-tested only. No image rebuilt, nothing sent to or run on the unit.

- **`p2000-mcu-ready`** now sends the six stock car settings after the 13/59 ready frame (only
  with `--send`, so only where MCU ready sending is already enabled). One gate session per frame,
  8 bytes each, in stock order 16/83, 8A, 84, 87, 93, 94, at least 50 ms apart (stock 30 ms); it
  retries `open` while the gate answers EBUSY (up to 2 s) so each session starts idle. Every
  frame is logged in hex. If the ready frame fails nothing else is sent.
- **Values** come from the first existing of `/var/lib/openp2000/car-settings.conf` (persistent
  state, later) and `/etc/openp2000/car-settings.conf` (root image default, `rootfs-nand/car-settings.conf`
  with this unit's values 83=1, 8A=2, 84=0, 87=0, 93=1, 94=1); never merged. Neither present:
  ready frame only. Strict format `0xID=decimal`, the six IDs only, no duplicates, `#` comments,
  value = choice index bounded by the stock choice counts (83: 0..3, 8A: 0..2, 84: 0..6 sent
  as index x 5 s, 87: 0..2, 93/94: 0..1). Any invalid file: ready frame sent, no settings, exit 5
  (autostart reports it). `--settings-file PATH` replaces the lookup (tests); the dry run prints
  all frames.
- **`p2000-mculisten`** (k419/tools/mculisten.c, built into the k612 initramfs by `inner.sh`)
  now also writes to the `keys=` FIFO, on change only: `{"signal":"reverse","on":true|false}`
  (13/13 bit 1), `{"signal":"steering","side":0|1,"step":0..20}` (16/11 bytes 0 and 2),
  `{"signal":"radar","d":[8 raw bytes]}` (16/10). `headlight` is unchanged. The UI side
  (OpenP2000) does not consume the new lines yet.
- **Tests:** `tools/p2000-mcu-ready-test.py` (71 checks: the six frames byte for byte, session
  order, partial and 22 invalid files, dry run) and `tools/p2000-mculisten-test.py` (pty to
  FIFO, the captured frames, change-only, short payloads, bad checksum). Both pass on a Linux
  x86 host build in the `p2000-k419:0.3` container; the ARM static builds compile with
  `-Wall -Wextra -Werror`. The tests simulate the gate; the real EBUSY/idle behaviour with
  back-to-back sessions is unverified on hardware.


## 9. Car settings menu (offline, 2026-12-07; not on the unit, no image rebuilt)

Settings > Car > Car Setting in OpenP2000: the six stock rows (Reverse camera, Reverse condition,
Front camera time out, Dedicated right view, Reverse Guidelines, Reverse radar) with the stock
English choices of `docs/vendor-system/VEHICLE.md`, navigated by knob and touch like every settings row.
Patch `patches-proposed/ui-0008-openmmi-ui-car-settings.patch` (on fork `f6016df8`; independent
of ui-0007 reverse view except for the shared simulator file); renders `car-settings-*.png`.

- **Values** are not LIVI config. Read from `/var/lib/openp2000/car-settings.conf`, else
  `/etc/openp2000/car-settings.conf`, else the stock defaults (1,0,0,0,1,1; since ui-0037 the image's
  values, 1,2,0,0,1,1), the same lookup as the
  boot tool; a file the tool's strict parser would refuse is not believed either.
- **On a change** the UI writes all six lines (`0xID=index`, temporary file, fsync, rename), then runs
  `p2000-mcu-ready --settings-only --send --settings-file <that file>` on a helper thread (the UI
  never waits; 20 s bound). The title shows the result: `Car Setting - sent`, `- sending...`,
  `- not sent: <reason from the tool's exit code>`. The file is kept even when the send failed, so
  the next boot sends it.
- **`--settings-only`** (tools/p2000-mcu-ready.c): the same six gate sessions, validation, logging and
  exit codes, but no 13/59 and no 50 ms wait before the first frame; no settings (absent or empty file)
  opens nothing and exits 0; an invalid file sends nothing, exit 5. 13 more host checks in
  `p2000-mcu-ready-test.py` (84 in all, all pass; the existing ones unchanged).
- **Where the tool is**: the page appears only if `/run/p2000-modules/bin/p2000-mcu-ready` is
  executable (the modules image that p2000-autostart mounts; override `OPENP2000_MCU_READY`). On the
  desktop and in the simulator the page is absent. Caveat: that image is unmounted again when its
  kernel id does not match, and then the page is also absent. The MCU port transmit gate must be
  available as for the boot frame (exit 3 otherwise, shown in the title).
- **Persistence**: `var/lib/openp2000/car-settings.conf` is in `NAND_STATE_COPY` (install/nand-root.sh),
  next to LIVI's `devices.json`: copied in from the flash state at start, back by `p2000-state
  flash-sync` within 5 s of a change (rename-safe, no bind mount). Only with the flash state enabled
  (`state-flash.enable`); without it the file lives in RAM and the image default applies at the next
  boot. `install/nand-test.sh`: 101 ok, 0 failed (one new check). `nand/state-guest.sh` extended
  (sync, copy-in count 2, content after restart) but NOT run (needs the QEMU nandsim harness).
- **Tests run**: livi-ui-model 95 unit tests (incl. file format against the tool's rules, atomic
  write, fake tool call line, failure report); simulator `--check` on aarch64 glibc and on the unit's
  build (armv7 musl static, `qemu-arm-static -cpu cortex-a7`): navigate to the page, choose Reverse
  State and 15S with the controller, read back the file and the tool's calls, error path; 27 simulator
  unit tests.
- **Unverified**: touch on these rows (generic rows, not exercised), on the unit (the real tool through
  the gate with a settings-only run, whether the MCU applies a changed reverse condition live or only
  after a restart), the NAND copy on a flash state, non-English labels (plain English labels, no
  translation keys).

## 10. Reverse view on the unit (2026-12-07, kernel 58b5e468…, root 164baf13…)

- Boot: 13/59 then the six settings from `/newroot/etc/openp2000/car-settings.conf` (7 gate sessions,
  none dropped). The kernel before (ae12bad3…) carried a stale listener and looked for the file in
  the initramfs; fixed in dc456eb / 27faaaa.
- **User: the reverse view appears in R and goes on release; the guidelines follow the wheel
  correctly; PDC shows, but front and rear are swapped.** Log: the user turned left first = side 0
  (step 0 → 20), then side 1, so **side 0 = left** (the default) is confirmed.
- Radar near a wall behind the car: bytes 4..7 carried `03 02 03 02`, `04 03 04 03`, `00 06 00 06`,
  `00 05 00 05`, `00 02 03 02`, …; bytes 0..3 only occasionally (`05 00 00 00`, `00 00 04 04`). So
  **bytes 0..3 = front, bytes 4..7 = rear**; values 2..6, smaller very likely closer. Zone order inside
  a group unproven (interleaved `00 06 00 06`).
- Follow-up (user): OEM-style look with an E90-like top view drawn as vectors, PDC arcs, and rear
  obstacles drawn in perspective over the camera area: proposed patch ui-0009 (in progress).
- **2026-12-07, root f6cec5d9… (fork 3618d893, ui-0009) on the unit: user reports the reverse view
  works well with front/rear correct, and Car Setting changes are kept across power-offs** (boot read
  `/newroot/var/lib/openp2000/car-settings.conf`, copied in from the NAND state). Open: the car drawing
  does not look like an E90 (user); left/right zone order still unproven.
- Car graphic (user, 2026-12-07): stay with the ui-0009 car on the unit. ui-0010 (redrawn vector car)
  stays a proposed patch, not applied. No openly licensed E90 top view was found: Wikimedia has none
  from above; getoutlines' CC BY 4.0 E90 blueprint is evidently BMW's own dimension drawing (roundels,
  cutaway top view), so not shipped; the downloaded copy was deleted from scratch.
- **2026-12-07, root c234faf7… (fork cf64cdf6: ui-0011 home trim, ui-0012 P2000 settings profile) on
  the unit: user confirms the home screen and settings look as in the screenshots.** Found by the user:
  opening the CarPlay tile sends the phone to its CarPlay home screen (core `projection/screens.rs`
  `asked()` sends `Do::Home` when the main screen switches to projection); fix in progress as a config
  flag (off on the P2000).
