# k612: the OpenP2000 system on Linux 6.12

This directory builds the OpenP2000 system for P2000 head units: the Linux 6.12 kernel with
the ARK1668 drivers (`src/`, `patches/`, `nand/`), the initramfs (`initramfs/`), the root
images (`rootfs/` for a stick, `rootfs-nand/` for the unit's NAND), the installer stick
(`install/`, see [`install/README-stick.md`](install/README-stick.md)), the OTA tool (`ota/`),
the web interface (`webui/`) and the boot branding (`branding/`). `research/` holds the dated
notes and the patch series for the OpenP2000 fork of LIVI (`research/patches-proposed/`).
The overview is [docs/KERNEL_612.md](../../docs/KERNEL_612.md).

No vendor file is a build input. Results that name "stock" or "vendor" software below were
measured with the original firmware during bring-up; none of it is in the repository or in
the images.

The rest of this file is the record of the first 6.12 experiment (the "spike") and of the
drivers that followed it. Each section keeps the status words of the day it was written ("not
run on the unit" and the like); what is confirmed on the car today is in the
[README](../../README.md).

## Linux 6.12 spike

A small experiment to check whether a current long-term kernel (6.12 LTS,
supported to at least December 2028) is a realistic base for the unit, instead
of the ArkMicro 4.19 SDK, P305 project copy (whose upstream LTS ended in December 2024). The reasoning
is in [docs/KERNEL_419.md](../../docs/KERNEL_419.md#kernel-choice).

## What it is

- **Source:** kernel.org `linux-6.12.118.tar.xz`, checked against the published
  SHA-256 (`08308460…`), unpacked fresh for every build.
- **ARK1668 support added (`src/`):**
  - `mach-arkmicro/`: a one-line `DT_MACHINE_START` for `arkmicro,ark1668`
    that selects the PL192 VIC and the timer, after ArkMicro's 4.19 machine file.
  - `timer-arkmicro.c`: the ArkMicro timer ported from the ArkMicro 4.19 tree (P305 project copy),
    ARK1668 only (24-bit down counters, clock events on timer 0, clocksource
    and `sched_clock` on timer 1), `request_irq()` instead of the removed
    `setup_irq()`. The Cortex-A5 has no ARM generic timer, so this is the one
    driver a boot cannot do without.
- **Mainline as is:** PL192 VIC (`irq-vic`), PL310 L2 cache, `simplefb` and the
  framebuffer console.
- **Device tree (`ark1668-p2000-spike.dts`):** self-contained, not the P305 project's
  4.19 `.dtsi`. It describes only the CPU, L2, both VICs, the timer on a fixed
  81 MHz APB clock (the rate 4.19 read on this unit) and the vendor framebuffer
  as two simple framebuffers. No NAND, MMC, USB, watchdog, PWM, clock or
  pin-control node exists, so nothing else can probe or reprogram hardware.
- **Config:** `allnoconfig` plus the minimum; ARM (not Thumb-2) like the 4.19
  build; no modules, SMP, networking, USB, MMC, MTD or watchdog.
- **Initramfs:** the same static BusyBox as the 4.19 image. `init` prints the
  kernel version, CPU, memory, clocksource and framebuffers, then a heartbeat
  every 5 s with uptime and the timer interrupt count.
- **Reproducible:** build time, user, host and build number are pinned.

Build: `rtk proxy sh kernel-boot/k612/build.sh` (needs the `p2000-k419:0.3`
image from `k419/build.sh`). Output: `kernel-boot/build/k612/zImage-spike` with
`verify.txt`, which checks the config, the expected symbols, the zImage layout
and that the device tree contains nothing beyond the listed compatibles.
`kernel-boot/build.sh` (kboot) clears `kernel-boot/build/`, so build kboot first.

## Result so far

zImage-spike `25978ec4…`, **2.0 MB including its initramfs** (the 4.19
diagnostic image is 4.66 MB; the stock kernel partition is 4 MiB).

**Runs on the unit (2026-11-19).** From the stock system: `dry-run-612` passed
(appended DTB found, image placed at `0x1000000`, 180 MiB, command line as
expected), then `jump-612` booted it. The user saw the stripes, the 6.12 boot
log and the heartbeat lines. The heartbeat only prints through the ported
ArkMicro timer and the mainline PL192 VIC, so 6.12 with mainline interrupt,
L2-cache and framebuffer code runs on the ARK1668 with one ported driver. Only
the screen was observed (the spike has no USB or network); exact uptime and
interrupt counts were not recorded.

## Result on the unit, 2026-11-22 (image `a6970c70…`, kboot `42b8c558…`)

All of the steps below ran on the unit in one kboot session from stock:

| Step | Result |
| --- | --- |
| Boot | `Linux 6.12.118`, clock correct (100 timer interrupts per second) |
| USB | both MUSB controllers in host mode with the Inventra DMA engine |
| Wi-Fi | mainline `rtw88_8821cu`, firmware 24.11.0; `wlan0` up at 3.0 s, access point at 4.0 s |
| SSH | owner Dropbear ready at 4.1 s, the unit's host key; the Mac rejoined by itself |
| Decoder modules | `memalloc.ko`, `hx170dec.ko` loaded; clock gates already on (`0x44/0x4c/0x50` all `ffffffff`), product ID `0x6731` rev 2.57.8 |
| Decode | stock `libmfc.so`: 300 pictures, 0 errors, every CRC equal to the ffmpeg decode (`H264_CRC_MATCH`) |
| Display | `lcd-612`: console moved from simplefb to the ARK driver's `fb0`, `fb0`..`fb4` registered, 60 Hz frame interrupt, no errors |
| Video layer | clip shown on `fb4`: 300 pictures in 10.0 s (30.0 fps), 0 errors; the user confirmed the picture looked right |

Not yet checked: the stick with this image (it was not plugged in on the final
run; an earlier run mounted it and wrote the log line by line), decode speed
without display pacing, `LCD_BOOT=1`.

Bugs found on the way, each fixed in the files named:

- **`IRQ mc not found` (both controllers dead):** a device-tree platform device
  has no interrupt resources to copy to the `musb-hdrc` child; the glue now
  resolves and passes "mc" and "dma" (`src/musb_ark.c`). The Wi-Fi network
  seen in the Mac's list during those runs was a stale scan entry.
- **Userspace sleeps returned at once:** `allnoconfig` leaves
  `COMPAT_32BIT_TIME` off, so the 32-bit time system calls of our static
  userspace failed; the Wi-Fi wait loop gave up before `wlan0` existed and
  the heartbeat raced (`inner.sh`). First misread as a slow kernel clock.
- **Large stick writes lost under PIO-only USB:** switched to the Inventra DMA
  engine as in 4.19 (`src/musb_ark.c`, `inner.sh`); not re-tested in isolation
  after the sleep fix.
- **kboot `-ENOMEM` reading the image:** its page table held 2048 entries, too
  few for a 3.8 MB image plus the low pages it must set aside; now 8192
  (`../src/kboot_main.c`). `jump-612` runs a dry run first and stops if it
  fails.
- **`scripts/config` upper-cases option names:** mixed-case options
  (`FONT_8x8`) need `--keep-case` (`inner.sh`).

The sections below describe each step as built.

## Second step: USB-stick logging, Wi-Fi and SSH

Image `ca761dec…` (VERIFIED, 3.8 MB, reproducible; it also carries the
third step's CMA pool and decoder node and the fourth step's LCD driver) adds:

- **`gpio-arkmicro.c`:** the ARK GPIO banks as plain gpiochips (direction,
  get, set), ported from ArkMicro's `gpio-ark.c` without interrupts or a pinctrl
  range, so requesting a line never changes a pad's mux.
- **`musb_ark.c`:** the ARK MUSB glue, host mode only, ported from ArkMicro's
  `musb_ark.c` onto 6.12's MUSB core: the same controller soft reset through the
  system register block, interrupt handling and VBUS power cycle as the 4.19
  glue (which enumerated the stick and the Wi-Fi chip on this unit), with VBUS
  and ID as device-tree GPIO descriptors (global 126/76 for usb0, 117/1 for
  usb1) and the no-op transceiver by phandle. PIO only for now (the 4.19 build
  used Inventra DMA); peripheral/OTG mode is left out.
- **Mainline as is:** MUSB core, usb-storage, SCSI disk, VFAT, cfg80211,
  mac80211 and `rtw88` with `rtw88_8821cu` (access-point mode is supported over
  USB; only SDIO is station-only). For a chip whose EFUSE says "worldwide", as
  ours does, `rtw88` accepts a user regulatory hint. The command line passes
  `cfg80211.ieee80211_regdom=00` (worldwide; it was `AU` until the Wi-Fi
  country setting) and hostapd sets the owner's country before the access
  point starts (`research/wifi-country-20261212.md`).
- **Pinned inputs:** the RTL8821C firmware from linux-firmware tag `20261019`
  (`2ef409bc…`; linux-firmware publishes no per-file hash, so this is the hash
  downloaded from kernel.org) and wireless-regdb `2026.09.03` (`b22e0901…`, from
  its published `sha256sums.asc`), with signature checking of `regulatory.db`
  left on (kernel-built-in wireless-regdb key).
- **init:** the 4.19 diagnostic image's `net_up` unchanged (carry archive:
  seed, access point with the unit's `hostapd.conf`, DHCP, owner Dropbear with
  the unit's host key), the 4.19 stick logging (`p2000-diag/runN/`, streamed
  kernel log and snapshots) and the on-screen heartbeat, now every 6 s with the
  timer and USB interrupt counts, `wlan0` state and the stick.

- **Loadable modules and netconsole:** boot-critical drivers (USB glue, Wi-Fi)
  stay built in; module support is there so further drivers (`hx170dec`/
  `memalloc`, the ARK LCD driver, a receive-only MCU UART, later the iAP2
  gadget) can be built against this exact kernel and loaded over SSH one at a
  time, each as its own approved step, without another jump. `verify.txt`
  checks a test module (`p2000_hello.ko`) built against the image has the
  kernel's version magic `6.12.118 mod_unload ARMv7 p2v8`. init mounts
  configfs for netconsole and debugfs for the GPIO table.

`W=1` builds of the four ported files are warning-free.

## Third step: hardware video decoder modules

The two kernel pieces the stock video path needs, ported from the P305 project's 4.19
tree as loadable modules (`modules/`, built against the exact image with
`W=1 -Werror`, output `build/k612/modules/`), so they never load at boot:

- **`memalloc.ko`** (`/dev/memalloc`): physically contiguous buffers for the
  decoder. Same ioctl and mmap ABI as 4.19. Fixed on the way: the 4.19 driver
  allocated and copied user memory while holding a spinlock, and leaked the
  lock when a flush request faulted.
- **`hx170dec.ko`** (`/dev/hx170dec`): register access and interrupts for the
  Hantro G1 decoder, same ioctl ABI as 4.19, which the unit's own `libmfc.so`
  used to decode H.264 on this hardware. The in-kernel JPEG boot-animation
  decoder is left out (it calls the vendor LCD driver).
- **No clock driver on 6.12:** `hx170dec` reads the decoder's three clock
  gate bits (the ones 4.19's clock driver set for `mfcclk`) before touching the
  decoder. If one is clear it stops and says so; `enable_clock=1` sets them as
  4.19 did. It also refuses anything whose product ID is not `0x6731`.
- **Image changes:** a 64 MiB CMA pool fixed at `0x04000000` (where the 4.19
  image had it) and the decoder node (`on2,ark-vdec`, `0xe0900000`, VIC low
  IRQ 24). No decoder driver is built in; `verify.txt` checks both modules'
  version magic, the decoder alias and the device-tree nodes.
- **Test without a display:** 6.12 has no ARK LCD driver yet, so
  `p2000-h264test` gained a `crc` mode. It decodes the test clip with
  `libmfc.so` and prints a CRC-32 of every picture. `k419/h264/build.sh` now
  also writes `clip.crc` from an ffmpeg software decode; H.264 decoding is
  bit-exact, so a hardware decode should match every picture.

On the unit, after the jump, SSH, and each step approved separately:

```sh
sh kernel-boot/unit.sh decoder-612      # upload and load memalloc.ko, hx170dec.ko
sh kernel-boot/unit.sh h264-test-612    # decode the clip, compare all CRCs
```

If the decoder clock turns out to be gated, `HX_CLOCK=1 sh kernel-boot/unit.sh
decoder-612` after `rmmod hx170dec memalloc` is the next step. `decoder-612`
prints the gate and clock-select registers either way.

Netconsole, once SSH works (the Mac listens with `nc -u -l 6666`):

```sh
cd /sys/kernel/config/netconsole && mkdir mac && cd mac
echo wlan0 > dev_name; echo <Mac IP> > remote_ip; echo 6666 > remote_port; echo 1 > enabled
```

## Fourth step: the ARK LCD controller driver

The vendor display driver (`fb0`..`fb4`: three OSD layers and two video
layers, the ARKFB ioctls the stock UI and the video path use), built into the
image. It is ArkMicro's 4.19 driver, not a rewrite: `inner.sh` reads the files
at the pinned commit from the k419 source volume, applies the three P2000
patches that made it work on this unit under 4.19 (`k419/patches/0002`–`0004`:
keep the firmware's layer priorities and timing bits, console palette, start
on request, interrupt-safe init order) and then
`patches/0001-ark1668-lcdfb-linux-6.12.patch`:

- **fbdev API:** current helper ops, `.remove` returning void.
- **Console handover:** the driver's framebuffer is the firmware buffer the
  boot console (simplefb) draws in. Just before registering, the driver
  removes simplefb through the kernel's aperture helpers, so its layers are
  `fb0`..`fb4` (the numbers userspace and the layer ioctls rely on) and the
  console continues on its `fb0`.
- **Fixes found while porting:** the copies the driver makes of `fb0` for
  `fb1`..`fb4` no longer share locks, mode lists and console state; a data
  table marked init-only, read when the driver starts late, is kept.
- **Not ported:** PWM backlight, panel power GPIOs (a device tree asking for
  them is refused) and the pad-mux rewrite (now read and reported only). The
  panel clock is a fixed 40.5 MHz clock node, so nothing reprograms it.
- **Device tree:** the 4.19 diagnostic image's LCD node unchanged (timings
  read back from the stock kernel's registers); `verify.txt` compares it
  field by field.

By default the driver does **not** probe at boot (`ark1668_lcdfb.boot=0`), as
learned under 4.19: the boot console and heartbeat stay on simplefb, and
`sh kernel-boot/unit.sh lcd-612` starts the driver over SSH, where a fault
shows in the log, on netconsole and on the stick. `LCD_BOOT=1` on `jump-612`
probes it at boot instead. With the driver running,
`H264_SHOW=1 sh kernel-boot/unit.sh h264-test-612` plays the clip on `fb4`.

`patches/0010` adds `ARKFB_SET_FB_DMABUF`: a video layer shows a dmabuf
(a mainline Hantro capture buffer) without a copy, the driver holding it
until the frame interrupt after the next switch; `sh kernel-boot/unit.sh
hantro-show-612` plays the clip that way with `tools/h264sl-test --show`.
Built and verified, not yet run on the unit:
[research/video-display-dmabuf.md](research/video-display-dmabuf.md).

## Sixth step: audio (built, not run on the unit)

Kernel side of ALSA card 0 "ARK-SDDAC" (`hw:0,0` playback on the SoC's
internal DAC, `hw:0,1` capture), all modules, details and the unit test plan in
[research/audio-port.md](research/audio-port.md):

- **DMA:** mainline `dw_dmac` with an ARK1668 variant
  (`patches/0009`: 5-bit request fields as the stock platform data shows,
  cyclic transfers ported from the vendor driver), `arkmicro,ark1668-dma`.
- **ASoC:** ArkMicro's 4.19 I2S, DAC and capture-stub drivers ported to 6.12
  (`src/sound-arkmicro/`, generic dmaengine PCM), `simple-audio-card`.
- **Modules:** `build/k612/modules/audio/` (13, with `load-order.txt`) and
  `modules/audio-bus/` (`i2c-algo-bit`, `i2c-gpio`).
- **BD37033:** the stock kernel's bit-banged bus is in the device tree but
  disabled; `zImage-spike-i2cgpio2` is the same kernel with it enabled.
  `tools/bd37033ctl.c` (built to `build/k612/tools/bd37033ctl`) prints and
  sends the init sequence recovered from the stock kernel, volume, mute and
  input writes, with a dry-run mode. On this unit the stock userspace uses
  the MCU sound backend (`SoundType=5`), not the BD37033.
- **Cost:** built-in dmaengine core, +11.9 kB zImage (now 4,254,273 bytes).

## Running it

`WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh dry-run-612` stages the
image and the carry archive and lets kboot check them without jumping.
`WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh jump-612 --confirm` does
the jump exactly like `jump-419`: carry archive built on the unit, Wi-Fi
released, cyan stripes, no device shutdown, RAM only. A power cycle returns the
unit to the stock system. Both are unit actions that need the user's go-ahead.
The first (screen-only) image is in Git history (commit `7ff0962`).

Expected on screen: kboot's coloured stripes, the 6.12 boot log, the
`P2000: Linux 6.12.118 spike is running` banner with `ark-timer` as the
clocksource, then a heartbeat line every 5 s whose uptime and timer interrupt
count keep rising.

## If it works: next steps for a fuller 6.12 picture

USB host (mainline MUSB core plus the ARK glue, with the `usb%d-phy` node-name
quirk) for stick logging; the RTL8821CU through mainline `rtw88` for the access
point and SSH; then the ARK LCD driver (fbdev) and `hx170dec`/`memalloc`, the
two pieces the stock video path depends on.
