# Linux 6.12 and LIVI on the unit: status and plan

> **Naming (2026-12-08):** the product is **OpenP2000**: upstream LIVI (the
> software and its CarPlay/Android Auto stacks, GPL-3.0, credited) plus
> OpenP2000's design and a Linux system for the P2000 head unit (sold as the
> Mr12volt Box-P2000). "OpenMMI", "MrLIVI" and "OpenNBT" were earlier working
> names for the same thing. They survive in a few file names, in the patch
> series and in the fork checkout at `.local/mrlivi`.

**How to read this file.** It is a dated log, written from 2026-11-22 on.
Sections are not in date order, and later sections supersede earlier ones.
The first sections describe the state on 2026-11-22, when everything ran
from RAM and nothing was installed. Since 2026-12-06 the 6.12 kernel and the
OpenP2000 root are installed in the unit's NAND and start without a stick
([Stick-free install](#stick-free-install-on-the-unit-2026-12-06-our-kernel-and-root-in-nand)).
The current feature status is summarised in the [README](../README.md).
"Stock" and "vendor" mean the unit's original firmware, which is not part of
this repository. Some sections name files of the retired vendor-firmware
work (for example `audio/aec3/`); those files are no longer in the tree.

Details and evidence for each kernel step are in
[kernel-boot/k612/README.md](../kernel-boot/k612/README.md); the reasoning for
choosing 6.12 is in [KERNEL_419.md](KERNEL_419.md#kernel-choice).

## What ran on the unit under 6.12 (state of 2026-11-22)

| Piece | State |
| --- | --- |
| Boot, timer, interrupts, L2 cache | works |
| USB host (both controllers, Inventra DMA) | works |
| Wi-Fi access point (mainline `rtw88_8821cu`) and owner SSH | works, up 4 s after boot |
| Hantro G1 decode through the vendor interface (`hx170dec`, `memalloc`, stock `libmfc.so`) | works, 300 frames bit-exact |
| ARK LCD driver (`fb0`..`fb4`, video layer) | works, started on request |
| MCU link, receive-only, on mainline `amba-pl011` (`ttyAMA0`) | works: status frames every 8.1 s, `tx` 0 |
| LIVI's Slint UI (OpenP2000 UI, software renderer on `fb0`) driven by the iDrive controller | works; the user confirmed turns, tilts, push and Back. A focus move draws in 10–14 ms and a page scroll in 82 ms on the unit (first port: about 1.2 s for anything) |

The OpenP2000 UI is the P2000 port of the Rust/Slint LIVI
(upstream <https://github.com/f-io/LIVI>), kept in `.local/mrlivi` on branch
`codex/mrlivi-p2000`. Its UI is a static ARM binary that draws straight to a
Linux framebuffer; it needs no GPU driver and no vendor userspace.

## Direction

The user's aim (2026-11-22) is LIVI on the unit instead of the vendor UI, with
mainline drivers where they exist: the mainline Hantro driver for CarPlay
video and, if the hardware allows, the mainline Vivante driver (etnaviv) for
rendering. The stock-UI route (vendor `galcore` built for 6.12) is set aside.

Mainline drivers speak the standard Linux interfaces, not the vendor ones, so
they serve LIVI's stack (GStreamer, Slint) and not the stock apps:

| Function | Vendor interface (stock apps) | Mainline interface (LIVI) |
| --- | --- | --- |
| H.264 decode | `/dev/hx170dec` + `libmfc.so` (ported, works) | V4L2 stateless `hantro` driver + GStreamer `v4l2codecs` |
| Graphics | `galcore` + `libGAL` | `etnaviv` (DRM) + Mesa, only for a 3D-capable core |

## Plan

1. **MCU link, receive-only. Done (2026-11-22).** No vendor serial driver
   was needed: the UART is a register-compatible PL011, run by mainline
   `amba-pl011` as `arm,sbsa-uart` with a receive-only patch. The listener
   forwards controller keys (codes in [MCU.md](vendor-system/MCU.md)) to the UI. Nothing is
   sent to the MCU until the user approves two-way use.
2. **UI speed. First pass done (2026-11-22).** Partial repaint and
   changed-region writes brought a focus move from about 1.2 s to about 0.3 s
   (60,180 pixels: 317 ms to draw, 2 ms to copy). **Second pass done the same
   day:** profiling (`kernel-boot/k612/research/ui-render-profile.md`) found
   that Slint's software renderer re-rasterises every SVG on every frame,
   including the full-screen backdrop under each changed region. Rendering the
   home artwork once (fork commit `f0498dca`) gave, measured by the UI on the
   unit: focus move 10–14 ms (was 317), home page scroll 82 ms (was 700–777),
   first full frame 124 ms. Remaining: icons on the other pages still pay the
   per-frame SVG cost, and three large PNGs cost start-up time and about
   19 MB of RAM.
3. **GPU identity.** Read the Vivante chip identity registers at
   `0xE0F00000` (one read on the unit, with its clock gate checked first).
   A 2D-only core rules etnaviv's 3D path out; a 3D core makes it worth a
   DRM/KMS display driver for the ARK LCD controller, which etnaviv needs to
   show anything.
4. **A real root filesystem on the stick.** GStreamer, its plugins and LIVI's
   daemons do not fit the built-in initramfs. Build a small glibc or musl
   root for the stick (squashfs), mounted by the existing init.
5. **Mainline Hantro.** Add an ARK1668 variant to the mainline `hantro`
   driver (G1, H.264), enable V4L2 and the media controller, and decode the
   test clip through GStreamer; compare frame checksums with the vendor path.
6. **LIVI services.** Audio (ALSA on the ARK I2S and codec), Bluetooth
   (`ttyHS1` at 1.5 Mbaud), the MFi chip on `i2c-0`, then USB device mode for
   wired CarPlay.

Each step that touches the unit (module load, jump, register write) needs the
user's go-ahead.

## Research findings (2026-11-22, offline; not yet tried on the unit)

Three reports under `kernel-boot/k612/research/`, written by research agents
from the sources, the stock firmware and earlier logs. They are inputs to the
plan, not verified results.

| Area | Finding | Report |
| --- | --- | --- |
| GPU | Everything the vendor ships uses the Vivante core for 2D only (no EGL/GLES libraries, `libGAL` exports no 3D symbols); probably no 3D pipe, so etnaviv would give no OpenGL. One read of the identity/feature registers at `0xE0F0001C`–`0x34` settles it. The 1.2 s repaint is mostly avoidable work in the UI port (full repaint, fresh 2.4 MB buffer, whole-frame hash, per-pixel conversion, size-optimised build). | `gpu-etnaviv.md` |
| Hantro | The mainline G1 H.264 code's register fields match the vendor field table. A draft `arkmicro,ark1668-vdec` variant (own file, no shared code changed) applies to 6.12.118 and compiles. LIVI needs GStreamer 1.24 or newer. The main risk is the display hand-off: the fbdev video layer cannot import a dmabuf and gives no frame-retired signal. | `hantro-mainline.md` |
| Bluetooth | Realtek RTL8761B on a Feasycom module, H5 three-wire UART at 1.5 Mbaud, enable on gpio2 line 27; mainline `hci_h5` + `btrtl`. The high-speed UART's register map is the i.MX21 UART (mainline `imx.c`). | `bluetooth-audio-mfi.md` |
| MFi | DesignWare I2C at `0xE4300000`, chip at address `0x11`, reset on gpio2 line 31; mainline `i2c-designware` + `i2c-dev`. | same |
| Audio | SoC-internal DAC/ADC behind two I2S blocks, no mainline driver; port ArkMicro's ASoC files. The analog route (which control chip, which bus) is unresolved. LIVI expects PipeWire or PulseAudio. | same |

Consequences for the plan: step 3 shrinks to one register read and the UI
speed work (step 2) becomes the rendering track; steps 4 and 5 are confirmed
as the path to CarPlay video; Bluetooth and MFi are small kernel steps that
can be prepared offline.

## Results on the unit, later on 2026-11-22 (image `b2db5c17`)

- **External USB port and stick root:** with the vendor MUSB transfer
  behaviour on usb0 only (patches 0006/0007 behind `arkmicro,vendor-transfers`),
  the stick logged and served the 171 MB stick root through repeated heavy
  reads with no storage error. GStreamer 1.26.2 and BlueZ 5.82 run from it.
- **Wi-Fi under memory pressure:** with `vm.min_free_kbytes` at 16 MiB and
  only the decoder's CMA pool, free memory bottomed at 42 MB while the page
  cache filled, and Wi-Fi kept receiving (it had died at 7.7 MB free on the
  previous image). The rtw88 receive-URB patch (0008) was never exercised.
- **Mainline hantro:** probes (G1 `0x6731`), `/dev/video0`; GStreamer's
  `v4l2slh264dec` decodes the 300-frame clip in about 10 s. Every IDR frame is
  bit-exact, but a different subset of P-frames is wrong on each run (46 to
  160 of 300 match). In wrong frames the moving macroblocks differ slightly and
  some equal an older frame at the same position: inter prediction reads a
  stale reference. Clearing clock gating and the AXI read ID did not help; a
  single-reference clip fails the same way. Under investigation
  (`research/hantro-mainline-pframe-errors.md` when written). The
  vendor-interface path remains bit-exact.
- **OpenP2000 UI with pre-scaled artwork:** 2.7 s from process start to the
  first frame on screen (two runs: 2.76, 2.68 s), first full frame rendered in
  124 ms, focus moves 10–11 ms, resident memory 17.5 MB (peak 39 MB during
  start-up). The start-up time is the next UI target.
- **Start-up after the follow-up work (fork `ac11a714`, same day):** 0.24 s
  from process start to the first frame in three runs out of three (was
  2.7 s). The app's own trace on the unit: everything before rendering takes
  23 ms, the first full render 145 ms, the framebuffer write 22 ms, so the
  picture is on screen 190 ms after `main`; the remaining 25 ms is the demo's
  per-frame fingerprint. Resident memory 13.8 MB, with no start-up peak (was
  17.5 MB with a 39 MB peak).

## Mainline hantro fixed on the unit (2026-11-22, same day, later boot)

Same boot, same kernel image (`b2db5c17`), trimmed stick root, back to back:
the previous `hantro-vpu.ko` (`afc11164`) matched 132, 104 and 104 of 300
pictures; the reworked one (`3ba432e6`, commit `0fd057b`) matched 300 of 300
in eleven runs. So the rework of the ARK1668 variant cures the intermittent
P-frame errors. What exactly cures it is not pinned down: the result is the
same with its register read-back set to rewrite (`ark_verify=1`), log only
(`2`) and off (`0`), and the driver never logged a register that failed to
hold. The cure therefore lies in what the rework changes unconditionally (the
pre-start hook and the recording of written values, i.e. the timing between
programming and starting a picture), not in the rewrite itself. Trimmed stick
root: GStreamer's first registry scan took 12.9 s (about 60 s with the full
image), 0.2 s afterwards.

The standalone request-API test (`tools/h264sl-test`, no GStreamer) also
matched 300 of 300 with one and with two requests in flight, on its first run
on hardware. Its 44 s per run is dominated by reading each picture back to
checksum it, not by decoding.

## Bluetooth on mainline drivers (on the unit, 2026-11-22)

With the `bt` module group: the i.MX UART driver's ARK1668 variant bound the
high-speed UART as `ttymxc1` (baud dividers untouched), `hci_uart` (H5) bound
its serdev child, and after one fix `hci0` came up: `RTL: examining ...
lmp_subver=8761`, `rtl_bt/rtl8761b_fw.bin` and `rtl8761b_config.bin` loaded,
`fw version 0x9dc6d922`, port at 1.5 Mbaud. `btmgmt info` from the stick root
shows a primary controller, manufacturer 93 (Realtek), version 10, BR/EDR and
LE. The fix: `imx.c` sets `UCR3.RXDMUXSEL`, the vendor leaves it clear; with it
set the port sent H5 sync (3672 bytes) and received nothing. Cleared by hand
on the unit for this run; patch 0004 now keeps it clear for the ARK variant
. Re-run the same boot with the rebuilt `imx.ko`: `UCR3` reads `0x480` after
probe and `hci0` is up 1.2 s after `hci_uart` loads, with no manual step and
no parity errors. With `btmgmt` from the stick root: `le on`, `power on`, and a
16 s discovery reported 17 device-found events, all LE, strongest RSSI -54;
the first attempt without LE enabled was rejected (status 0x0b), which is the
tool's default discovery type, not a fault. Not done: classic inquiry on its
own, pairing, `bluetoothd`.

## Audio on the ported drivers (on the unit, 2026-11-22)

Image `e1e3b136`, RAM boot from stock, module group `modules/audio` loaded
with `unit.sh audio-612`. Procedure and background:
`kernel-boot/k612/research/audio-port.md` section 9, steps 1 to 7.

| Step | Result |
| --- | --- |
| Registers left by stock (read-only) | No DMA channel running. Stock's two playback channels carry `CFG_HI 0x1002`, which confirms the 5-bit request layout of patch `0009` on the hardware. Clock gates, clock mux and pad mux as predicted; audio NCO at the 48 kHz stock value. DAC volume register 0. |
| Module load | `dw_dmac`: 8 channels. Card `ARK-SDDAC`, `pcmC0D0p` and `pcmC0D1c`. DAC volume 96/127. No clock or pad-mux register changed. |
| Silence, 3 s, 48 kHz | Finished on time, 141 DMA interrupts (period 1024), no error. First run of the cyclic DMA code. |
| 440 Hz tone, -20 dBFS, 48 kHz | **Heard in the car** (user). 3.2 s, no underrun. Nothing was sent to the MCU. |
| Same at 44.1 kHz, volume 96 then 110 | Played without error; NCO `0x02001542`. Whether the level change was audible is not yet confirmed. |
| Capture, 5 s, 16 kHz stereo | Finished on time (79 DMA interrupts, 160,000 samples), so the external bit clock is present. Left channel carries a varying signal (peaks about +-2700, RMS 50 to 360 per half second); right channel is silent (RMS under 1). Played back through the DAC at 16 kHz, the user heard their own voice: the left channel is the microphone. |

PipeWire 1.4.2 from the stick root (step 8; `pipewire`, `wireplumber`,
`pipewire-pulse` and a session `dbus-daemon`, started by hand with the
configuration of `audio-port.md` section 6): up in under 5 s, sink `ark_dac`
(default) and source `ark_adc` at s16le 2ch 48 kHz, and the 440 Hz tone played
through `pulsesink` without error. Cost: MemAvailable fell by about 8 MB
(114.7 to 106.4 MB); resident sizes 7.4 MB (pipewire), 8.3 MB (wireplumber),
6.0 MB (pipewire-pulse), 1.8 MB (dbus-daemon), largely shared. WirePlumber
reports that PipeWire's BlueZ plugin is not in the stick root; Bluetooth audio
is not needed for CarPlay and was left out.

Limits: the MCU and DSP were in the state stock left them before the jump, so
this does not show that sound passes after a cold boot into 6.12. Playback
under Wi-Fi and video load was not run, and the daemons are not started by the
init. The DAC volume
register reads 0 after a stream closes and is restored when one opens (the
vendor's behaviour).

## Decoded video to the display without a copy (on the unit, 2026-11-22)

k612 patch `0010` adds `ARKFB_SET_FB_DMABUF` to the LCD driver's video layers:
it imports a dmabuf (a V4L2 capture buffer of the mainline Hantro driver),
checks that it is one contiguous chunk of RAM, queues its address like
`ARKFB_SET_FB_ADDR`, and keeps the buffer until a frame interrupt after it was
replaced. `h264sl-test --show /dev/fb4` and `unit.sh hantro-show-612` play the
test clip through it. Image `bf1aeb5f` (4,255,097 bytes), `VERIFIED`,
reproducible.

On the unit (image `8802f77b`, which adds IPv6 to `bf1aeb5f`): after `lcd-612`
and `hantro-612`, `hantro-show-612` showed 300 of 300 pictures in 9.97 s
(30.1 fps), none late by more than a frame, no wait for a buffer still on the
display, 291 shown while still a reference picture, no kernel message, and
`CmaFree` back at its starting value with no dmabuf left. The user watched the
clip and reported that it looked right. Not run: the stress cases (few capture
buffers, 60 fps, killing the player mid-run) and video under the UI. Whether
the address registers latch at a frame boundary is still not known. With IPv6
built in, `wlan0` has its link-local address in access-point mode. Notes, assumptions and the
test procedure: `kernel-boot/k612/research/video-display-dmabuf.md`.

## CarPlay services: daemons running on the unit, LIVI not yet run (2026-11-22)

`livi-core` (feature `p2000`), `livi-helperd` and `livi-gst-host` build for
armhf against the stick root's libraries (fork commit `d98cd39a`, artifacts
under `.local/mrlivi-build/artifacts/openp2000-app/`). Runtime map, dependency
tables and the bring-up procedure: `kernel-boot/k612/research/livi-services-build.md`.
Fixed offline for it: IPv6 and IPv4 multicast in the kernel and the AF_ALG
modules in the `bt` group (image `8802f77b`, 4,362,953 bytes, `VERIFIED`);
Avahi, a root-only `sudo` stand-in, `libgstcontroller`, `rfkill`,
`fbdevsink` and `openp2000-services` (starts D-Bus, `bluetoothd`, Avahi and
PipeWire without systemd; never makes the adapter discoverable unless asked)
in the stick root (`c1024211`, 72.2 MB; `rootfs-carplay-deps.md`). Still
open: the real LIVI UI has no framebuffer or key-FIFO path, and LIVI's video
output is not yet connected to the dmabuf display path.

On the unit (image `8802f77b`, stick root `c1024211`), after `audio-612` and
`bt-612`: `openp2000-services start` brought up the system D-Bus, `bluetoothd`
5.82 (management interface 1.23; adapter left unpowered, not discoverable, not
pairable), Avahi (joined the mDNS groups on `wlan0` over IPv4 and IPv6, host
name `openp2000.local`), the session bus and the PipeWire trio (default sink
`ark_dac`). From the Mac on the unit's network, `openp2000.local` resolves and
answers ping over both IPv4 and IPv6. MemAvailable went from 125.1 to 101.7 MB
with all seven daemons running. The AF_ALG modules load. The default source is the sink's monitor rather than
`ark_adc`.

Classic Bluetooth pairing, same boot: with the adapter powered and
`openp2000-services pairable on`, the user's iPhone connected over BR/EDR,
paired with numeric comparison and bonded; the UART counted 430 events and
142 ACL packets each way with no error. The phone's service list includes
the iAP2 UUID (`00000000-deca-fade-deca-deafdecacafe`). The first two attempts
failed only because the `bluetoothctl` agent waited for a typed "yes"; pairing
needs an agent that answers by itself (LIVI's helper registers its own).
Pairable and discoverable were turned off afterwards. The bond lives in the
stick root's RAM overlay and is lost on reboot. 
First LIVI run, same boot, headless (`LIVI_NO_UI=1`, `LIVI_GST_SINK=fakesink`,
settings written on the unit, the Wi-Fi passphrase copied there from the
access point's own configuration): `livi-core`, `livi-helperd` and
`livi-gst-host` started and stayed up; the helper found the MFi chip (bus 0,
address `0x11`), core opened its CarPlay listener on a dual-stack socket, the
GStreamer host reported hardware H.264, and the helper registered the CarPlay
BlueZ profile. Fifteen seconds later, with the already paired phone connected,
the kernel logged `hci0: Too short H5 packet` and `Out-of-order packet
arrived` repeatedly for 1.5 s (bytes lost on the Bluetooth UART's receive
side under sustained data at 1.5 Mbaud), then the stick log ends and the unit
was frozen: no ping, no SSH. The cause of the freeze is not established.
Offline analysis (`kernel-boot/k612/research/bt-uart-rx-loss.md`): the port
receives by interrupt only, with about 110 microseconds of FIFO headroom at
1.5 Mbaud, while stock uses receive DMA (request line 16); at `loglevel=8`
every kernel message is drawn on the framebuffer console with interrupts off,
so each error message causes more loss. Image `d604f5c4` (4,382,841 bytes,
`VERIFIED`) rate-limits and counts the H5 receive errors (patch `0011`) and
adds a soft-lockup panic and pstore; receive DMA for this port is designed in
that note but not implemented. Modules of the `bt` group from earlier builds
must not be loaded on this image.

Receive stress test on that image, no phone (loops of HCI Read Local Name,
a 252-byte event each, console quiet with `dmesg -n 1`; logs
`bt-rx-*.txt`): the UART loses bytes without any console output.

| Receive trigger (UFCR RXTL) | Load | Bursts | UART overruns (`oe`) | H5 frames dropped |
| --- | --- | --- | --- | --- |
| 16 (driver default) | 4 parallel loops | 4000 | 105 | 42 |
| 16 | 1 loop | 1000 | 9 | 3 |
| 1 (set with `devmem`) | 1 loop | 1000 | 4 | 2 |
| 1 | 4 parallel loops | 4000 | 20 | 9 |

The unit stayed up in every run and H5 recovered by retransmission. So the
console is an amplifier, not the root cause: something keeps the CPU from the
UART for more than 0.2 ms at times (not identified; the kernel has no latency
tracer). A one-byte trigger is a partial stopgap at about one interrupt per
byte; receive DMA remains the fix. No
iAP2 or MFi exchange with the phone was observed. `i2cget` with a repeated
start fails on the MFi chip; separate write and read transfers work.

## LIVI's video path on the display (on the unit, 2026-11-22)

Fork commit `7b54729f` adds an ARK video-layer sink to `livi-gst-host`
(feature `arkfb-sink`, selected with `LIVI_GST_SINK=arkfb`; design and tests in
`kernel-boot/k612/research/livi-arkfb-sink.md`). On image `d604f5c4`, the
`arkfb_smoke` example fed the 300-picture test clip through LIVI's own
`Player` at 30 per second: `v4l2slh264dec` negotiated `DMA_DRM` NV12 dmabufs
at 1280x480, the sink showed 294 pictures and dropped none (the rest were
discarded by LIVI's leaky low-latency queue), at most 7 buffers were held by
the layer, no kernel message, no dmabuf left afterwards. The user watched it
and reported that it looked right. About 3 s passed between the first decoded
picture and the first one shown; not investigated.

## First wireless CarPlay session (on the unit, 2026-11-22)

Image `d604f5c4`, stick root `c1024211`, LIVI fork `7b54729f` (`livi-core`
with feature `p2000`, `livi-helperd`, `livi-gst-host` with `LIVI_GST_SINK=arkfb`),
started headless by hand after `lcd-612`, `hantro-612`, `audio-612`,
`bt-612`, `i2c-612` and `openp2000-services start`; UART receive trigger set to
one byte with `devmem`, console quiet. The user paired their iPhone with
"OpenP2000", accepted the CarPlay prompt, and **CarPlay appeared on the car's
screen**. From LIVI's log (`livi-first-session.txt`): iAP2 over RFCOMM,
`CarPlayStartSession` with the access point's link-local address, the control
connection over IPv6, pair-setup and pair-verify, `auth-setup signed` and
`MFi auth succeeded` (the unit's MFi chip, bus 0 address `0x11`), main screen
stream `codec=H264`, the iAP tunnel and vehicle-state streams, clock sync at
5.3 ms round trip. No UART overrun and no H5 error was added during the
session. MemAvailable 60 MB with everything running. Nothing was sent to the
MCU.

Not working or not checked in this session: the iDrive controller does not
reach CarPlay (nothing forwards the key FIFO to core without a UI process);
the text console drew over the picture until fbcon was unbound; the
microphone was not checked; `carName` defaulted to "(none)" until the
hostname and the setting were set by hand; everything was started by hand
and lives in RAM.

CarPlay media audio in that session was choppy at first. The sound hardware
ran correctly (hardware pointer at 48 kHz, steady DMA interrupts), but a
recording of PipeWire's output was silent in 725 of 742 ten-millisecond
windows, and `/proc/net/udp6` showed the audio data socket dropping about
three of four datagrams with an empty queue (`Udp6RcvbufErrors`). Reading:
rtw88's USB receive path passes each packet up in its 32 KiB receive buffer,
the socket is charged that full size, and with `rmem_default` at 180 kB a
burst of more than about six packets is dropped. After
`net.core.rmem_default` and `rmem_max` were raised to 4 MiB and playback was
restarted (new socket), the user reported smooth audio. 
Offline follow-up (`kernel-boot/k612/research/rtw88-rx-truesize.md`): in
6.12 every received frame is a clone of a 32 KiB receive buffer that the
allocator rounds to a 64 KiB block, so each frame is charged about 65.7 KiB;
three datagrams fill a default socket. Patch `0013` backports the v6.14 fix
(copy each frame into a right-sized buffer, reuse a pool of receive buffers)
and keeps patch 0008's resubmit rule; the init now sets the hostname, receive
limits sized for that patch (`rmem_default` 524288, `tcp_rmem`
`4096 262144 2097152`) and the CarPlay key map. Image `c73fcf95` (4,380,341
bytes, `VERIFIED`, modules unchanged). Not yet run on the unit;
`RMEM_WORKAROUND=1 unit.sh carplay-612` restores the large limits.

With `projectionFps` changed from the profile's 30 to 60 and LIVI restarted
(the phone reconnected by itself), the user reported smoother video, but a
sampler during continuous swiping showed only 26 to 30 decoded pictures per
second with the CPU 60 to 70 % idle and no frame dropped on the unit: the
phone was sending half the allowed rate. `TCPWantZeroWindowAdv` stood at 65.
After `net.ipv4.tcp_rmem` was raised from `4096 131072 1350304` to
`4096 2097152 6291456` and LIVI restarted, the same test gave 57 to 70 decoded
pictures per second (mean 60) at about 25 % idle. Same reading as for audio:
rtw88's 32 KiB receive buffers are charged to the socket, the advertised TCP
window collapses and the phone lowers its frame rate. To do: make 60 the
`p2000` profile default. Siri hears the user (microphone uplink works) but
its spoken replies are not heard, nor the chime when it starts listening.
A GStreamer debug capture (`siri-gst-speech.log`, local) shows the speech
packets arriving complete (about 50 per second, no sequence gap) while the
jitter buffer of the low-latency pipeline releases only about 40 % of them in
real time and `pulsesink` logs underflows; media audio, which uses the same
chain with a 1 s latency and larger sink buffers, is fine. Larger sink buffers
for the low-latency streams (`LIVI_AUDIO_REALTIME_SINK_ARGS`, an uncommitted
change in the fork) did not help.

Offline follow-up (`kernel-boot/k612/research/livi-realtime-audio-fix.md`):
the device log shows the phone stamping the speech stream's Opus RTP at the
stream rate (480 ticks per 20 ms packet, 24 kHz) while LIVI declared 48 kHz,
and a reproducer on the stick root's GStreamer and PipeWire under qemu shows
the low-latency chain losing most audio once it falls behind real time
(`clocksync` in front of an unsynchronised sink). Fork commit `884b95cf`
scales the timestamps and synchronises realtime streams at the sink; in the
reproducer the device-like case went from 2.5 s to 5.4 s of 6 s heard. Why
the chain falls behind on the unit is not established, and total silence was
not reproduced. Not yet run on the unit.

## State for the next session on the unit (prepared 2026-11-22, not yet run)

Kernel image `c73fcf95` (patches up to 0013), stick root `772d887f`
(78,409,728 bytes, 181 image checks pass) with LIVI from fork `aa4f7439`
(`livi-core` `443aa136`, `livi-gst-host` `6b97a2e5`, `openp2000-keys`
`8166fe79`) in `/opt/openp2000`. One command:
`CP_HAND=rhd WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh up-612 --confirm`
(`CP_HAND=rhd`: the tested car is right-hand drive. The bring-up now asks the phone for a side dock, because the bottom dock left the icon rows touching on the 480-line screen; untested on the unit. `CP_DOCK=bottom` restores the old layout.)
(`kernel-boot/k612/research/carplay-bringup.md`). New and unproven on the
unit in that state: the rtw88 receive patch with the init's smaller receive
limits, the init's hostname and key map, the 60 fps profile default, the
microphone source set to `ark_adc`, the realtime audio fix, LIVI started from
the image by `openp2000-carplay`, and the `up-612` wait. Then, separately:
receive DMA on the Bluetooth UART (`bt-uart-rx-loss.md` section 8.5) and the
latency probe. The phone must forget "OpenP2000" and pair again.

Controls, same session: `openp2000-keys` (fork `dd542e7d`,
`kernel-boot/k612/research/livi-key-bridge.md`) was started next to core, and
the key listener was restarted with the map
`03:RotateLeft,04:RotateRight,01:Up,02:Down,0c:Left,0d:Right,05:Enter,06:Back,09:Next,08:Previous,17:Voice`.
The user reported that knob rotation (sent as CarPlay wheel steps), the four
tilts, push, Back, and the steering-wheel next, previous and voice buttons all
work in CarPlay. The MCU link stayed receive-only (`tx:0`).

## Second CarPlay session: receive patch, Siri audio (on the unit, 2026-11-23)

One command (`CP_HAND=rhd WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh
up-612 --confirm`) took the unit from stock to a CarPlay session: kernel
`c73fcf95`, stick root `772d887f`.

- **rtw88 receive patch (0013) confirmed.** Video and music were smooth with
  the init's small receive limits (`rmem_max` 1 MiB, `tcp_rmem` max 2 MiB);
  `RMEM_WORKAROUND=1` was not needed. `Udp RcvbufErrors` stayed 0.
- **Bluetooth UART.** 123 overruns before the phone connected, 125 after about
  twenty minutes of session: the WQ_BH receive path of 0013 did not make the
  UART loss worse. Receive DMA and the latency probe are still untested.
- **Key map from the init** works (the listener came up with the CarPlay map).
- **Siri replies: cause found and fixed in LIVI** (fork `96930b1f`). The Opus
  timestamp fix was active ("stamped at 24000 Hz, timestamps x2") and Siri was
  still silent. Measured on the unit:
  - every stream gets a new GStreamer output; `pulsesink` first opens a
    corked format-probe stream (alive about 1 s), then the real one. From the
    first packet to a running sink took about 2.3 s
    (`logs/session-20261123/gst-siri.log`);
  - with `sync=true` every buffer that reached the sink was "dropping late
    sample" (39 of 39 and 36 of 36); with `sync=false` a recording of
    `ark_dac.monitor` held about 1 s of sound for two Siri streams;
  - the same setup is what drops video frames when Siri opens.
  The fix parks the realtime Opus output running when its stream ends and
  reuses it. The phone starts every stream at the same sequence number and
  RTP timestamp, so the reused jitter buffer dropped the next stream as
  duplicates (`logs/session-20261123/gst-siri-warm.log`); the reused output
  now renumbers each stream to continue the series. Result on the unit: the
  second and third Siri replies after a connect are heard in full.
  `LIVI_AUDIO_WARM_REALTIME=0` turns the reuse off.
- **Still open:** the first Siri turn after a connect is cold (silent or cut
  off) until the output is created ahead of time; the microphone path is
  still built per turn; the image on the stick holds the older
  `livi-gst-host` (`6b97a2e5`), the fixed one (`87f9c83e`) was uploaded to RAM
  with `LIVI_UPLOAD=1`.
- **Layout.** The bring-up now asks for a side dock and takes the driving
  side (`CP_DOCK`, `CP_HAND`, also `CP_DPI`, `CP_SAFE`, `CP_VIEW`).
- **First Siri turn** fixed as well (fork `ff68e260`): with the first media
  stream the host builds the speech output on its own thread, feeds it half a
  second of Opus silence and parks it. On the unit the first Siri turn after a
  connect reused it ("low-latency output prewarmed", then "warm output
  reused"); the user reports Siri working from the first turn. Music is not
  decoded during Siri: the phone tears stream 102 down about 100 ms after
  "Siri speech active" and sets it up again afterwards.
- **Side dock** on the driver's side confirmed by the user (`CP_HAND=rhd`);
  the icon rows no longer touch.
- **Headlights to night mode** (fork `c29073b9`, listener in
  `k419/tools/mculisten.c`): MCU status frame 13/13 bit0, forwarded as
  `nightMode`. Without any `nightMode` the phone showed its dark look; lights
  off now gives the light look and lights on the dark one (user report).
- **Calls have no echo cancellation yet.** LIVI's microphone path is
  `pulsesrc ! audioresample ! opusenc`; the stick image has no WebRTC audio
  processing. The AEC3 + NS + AGC2 build in `audio/aec3/` is a hook into the
  stock app. The user reports (2026-11-23) that it handled a real call on the
  unit under stock 3.4 with NS and auto gain on, so the processing fits this
  CPU; porting it to the OpenP2000 path is open. A call under 6.12 is untested.
- **Images rebuilt with all of the above** (2026-11-23, not yet run on the
  unit): `zImage-spike` `07398dee…a6b8` (4,378,629 bytes, VERIFIED; listener
  with the headlight line) and `p2000-root.sqsh` `0135c465…a447`
  (78,422,016 bytes; `livi-gst-host` `dcaa9336`, `openp2000-keys` `97a69c03`,
  launcher with `--headlight-night`). The stick still holds `772d887f`.
- **Real UI beside CarPlay: prepared, not run.** Until now the Slint UI ran
  only as the simulator (fake model) and CarPlay only headless. Fork
  `11555ee0` adds `--core` to the framebuffer UI: a real core client that
  follows `front.main`, writes zeros to `fb0` while CarPlay is in front and
  takes the key FIFO itself (`research/livi-ui-carplay-switch.md`). Built for
  the unit (`openp2000-ui-armv7` `1345d95d`); `unit.sh carplay-ui-612` starts it
  on a running CarPlay session and `carplay-ui-stop-612` undoes it. Open for
  the unit: whether black UI pixels let video through, the phone's car icon
  on a knob display, UI speed while video decodes, and headlight night mode
  (paused in this mode, the key bridge is stopped).
- **NAND driver and call echo cancellation: researched offline**
  (`research/nand-driver-port.md`, `research/call-echo-cancel.md`).
- **Third session, same day: images and the UI switch.** One command from
  stock again, now with kernel `07398dee` and stick root `0135c465`: music,
  first-turn Siri, knob and wheel keys, headlight night mode and the side
  dock all work from the images (user report). `unit.sh carplay-ui-612` then
  started the framebuffer UI as a client of the running core: it adopted the
  CarPlay session with the knob still driving CarPlay, and the user switched
  between the home screen and CarPlay in both directions. Core logged three
  `requestUI → host UI requested` lines, so the phone shows and sends the car
  icon on this knob display. Not yet reported: video through black UI
  pixels, UI speed while video decodes, wheel keys on the home screen.
- **NAND reference from stock (read-only, before the jump).** `/proc/mtd`
  matches the 12 `mtdparts` entries; 2048/64/128 KiB; `ubi0` on mtd6 has 848
  PEBs, LEB 126976, no bad PEBs, max erase count 4. `mtd0`-`mtd6` and
  `mtd8`-`mtd11` were read twice through `/dev/mtdNro` and both passes are
  identical; `U-boot` and `U-boot_back` are byte-identical. Kept in the
  ignored `.local/nand-ref-20261123/`. `userdata` (mtd7) was not copied: it
  holds the unit's private SSH material. The stock boot log's NAND lines are
  not available (loglevel 3), so the chip ID is still unread.
- **First call under 6.12: incoming fine, outgoing very choppy.** The phone
  set up `audioType=telephony, format=0x10000000` (Opus 16 kHz, timestamps
  x3). Outside LIVI, `pulsesrc device=ark_adc ! opusenc` delivered packets in
  bursts with gaps of 460-600 ms. `pcm1c` showed `hw_ptr` advancing at
  48 kHz and `appl_ptr` at about 27 kHz: PipeWire read 1024 frames about
  every 38 ms instead of 21.3 ms, and the 32768-frame buffer overran every
  1.5 s. Cause: the build had `# CONFIG_HIGH_RES_TIMERS is not set` and a
  periodic-only clock event device, so every user-space timer was rounded to
  the 10 ms tick. Siri tolerated the gaps; a call does not.
  Fix built, not yet run: one-shot mode in `src/timer-arkmicro.c` (as
  ArkMicro's 4.19 driver programs it) and `HIGH_RES_TIMERS=y`, tick still
  periodic. `zImage-spike` `cc78ade4…d38c` (4,381,413 bytes, VERIFIED). It
  changes the core timer: a fault would show as a boot that stops; recovery
  is a power cycle. Coarse timers may also explain part of the earlier video
  pacing and late-audio findings; unmeasured.
- **First boot of the high-resolution-timer kernel (`cc78ade4`): Wi-Fi did
  not come up.** From the stick's `run29` (`logs/session-20261123/
  stick-run29-hrt/`): the kernel ran normally for over 100 s (uptime and the
  `ark-timer` interrupt count agree at about 130 interrupts per second), so
  one-shot clock events work. During the rtw8821cu firmware download, 1 s
  after it started, musb logged `ep2 RX three-strikes error` four times and
  every register access then failed with -71 (`invalid fw checksum`, `failed
  to download firmware`, `ifconfig wlan0 failed`). No such failure is on
  record for the earlier boots; the last good one (`run28`) had `wlan0 up`
  at 3.1 s. One occurrence: whether the timer change causes it (sleeps in the
  driver are now as short as written) or it is intermittent is not known.
  The user power-cycled. Alternative for the microphone alone, not yet
  tried: `api.alsa.disable-tsched = true` on the two ALSA nodes, so PipeWire
  wakes on the period interrupt instead of a timer.
- **Second boot of the timer kernel: Wi-Fi came up, microphone fixed.** Same
  image `cc78ade4`, no `three-strikes` or -71 lines: the firmware-download
  failure is intermittent (1 of 2 boots so far), cause still unknown.
  `/proc/timer_list` shows `.resolution: 1 nsecs`. On `pcm1c` `appl_ptr`
  now follows `hw_ptr` (avail 60-310 frames). A test call: the far end
  reports the outgoing voice steady (user report).
- **Side effect of precise timers: PipeWire quantum.** A plain `pulsesrc`
  client pulled the graph to quantum 256: 85 % system time, WirePlumber
  35 %, xruns. `pw-metadata -n settings 0 clock.min-quantum 1024` on the
  unit, and `default.clock.min-quantum = 1024` in
  `rootfs/files/etc/pipewire/pipewire.conf.d/50-p2000-ark.conf` (image not
  yet rebuilt).
- **Echo: present without a canceller (far end hears itself). The AEC3 SPA
  plugin is too heavy as loaded.** `audio/aec3-spa` (`ns-agc2`, 16 kHz,
  monitor mode, in a `pw-cli` process) took 53 % of the CPU with BUSY 10.6 ms
  per 20 ms cycle while only music was playing, and it runs whenever the
  speaker is active, not only in calls. With LIVI pointed at `p2000_mic` the
  unit and its sound became very slow and choppy (user report); unloaded
  before a call was made. Open: load it only for the duration of a call,
  drop NS/AGC2, or a lighter canceller.
- **The UI is now started with CarPlay by default** (`CP_UI=0` for headless):
  in headless mode the phone's car icon leaves CarPlay without control, as
  predicted from the source and now seen by the user.
- **Call-only canceller, `fast` profile: does not fit beside the video.**
  Third boot of `cc78ade4` (Wi-Fi up: 2 of 3). Fork `37909e62` starts
  `openp2000-call-aec` on a telephony SETUP. By hand the helper was ready in
  1.9 s and idle at 0 % with nothing playing. In the call
  (`logs/session-20261123/call-top-aec.log`): 0 % idle throughout;
  `livi-gst-host` 36-46 %, the canceller 18-38 %, `pipewire` 5-14 %,
  `pipewire-pulse` up to 7 %; 65 % system time in the first seconds. The
  helper missed its 4 s limit under that load ("call microphone helper is
  not ready, plain microphone") while its process kept running, so the CPU
  was spent and the plain microphone used. The user heard no call audio (a
  cold 16 kHz output, not prewarmed, on a saturated CPU) and the far end
  heard choppy speech. Without the canceller the same set-up has about 24 %
  idle with music and video, so the budget left in a call is smaller than
  the `fast` profile's estimated 25-30 %. Switched off again. Open, in
  order of leverage: what `livi-gst-host` spends 40 % on at 60 fps; prewarm
  the 16 kHz call output; the helper must not leave a canceller running when
  it reports failure; the `aecm` profile as the affordable canceller.
- **Where the CPU goes in `livi-gst-host`, per thread (`/proc/<pid>/task`).**
  Video is cheap: its threads take a few percent each at 30-60 pictures per
  second. The audio threads are not:
  - microphone uplink (`audio-source:sr`: resample 48 kHz stereo to 16 kHz
    mono, `opusenc` at its default complexity 10): 36 % during a call. With
    `LIVI_UPLINK_OPUS_ARGS=complexity=2` it is 14 %, and idle during a call
    rose from 21-25 % to 37-42 %. Now the launcher's default.
  - the music pipeline's streaming thread (`rtpjitterbuffer0:src`: depay,
    `faad`, convert, resample): about 15 % while music plays.
  - the call's downlink thread (Opus decode, resample 16 to 48 kHz): 17-22 %.
  - `audioresample` alone, measured with `gst-launch` against a 6 % source
    baseline: 16 to 48 kHz 12 % at quality 4 and 4 % at quality 1; 44.1 to
    48 kHz 15 % and 9 %; 48 to 16 kHz 11 % and 8 %. LIVI uses the default 4.
  Correction: the 15 % thread was first taken for the parked warm speech
  output and two fork commits (`4ef5e6ad` paused parking, plus a flush before
  it) were made on that reading. Per-thread numbers by thread id show the
  parked output at 0 % and the music thread at 13-15 %; the parking changes
  were not needed for CPU and their effect on Siri reuse is not yet checked.
- **Stick read errors, then the session was lost.** At 574 s uptime the
  kernel logged `I/O error, dev loop0` and SQUASHFS read failures and a
  program on the stick root failed with EIO; what was in memory kept running.
  The lines before them were not captured, the SSH link dropped and the user
  power-cycled. Cause unknown. Next session: keep `dmesg -w` streaming to the
  Mac from the start.
- A `pactl subscribe` left running for a measurement kept WirePlumber at
  about 11 % of the CPU and made video choppy: do not leave one running.

## Third CarPlay session: interface fixes, NAND raw dump, silent Siri traced (on the unit, 2026-11-24)

Run from stock with `CP_HAND=rhd WIFI_COUNTRY=AU FB=0x0b400000 LIVI_UPLOAD=1 sh kernel-boot/unit.sh up-612 --confirm`,
kernel `cc78ade4…` (high-resolution timers), stick image `560b4cb3…`, fork `d1dd9d3f`,
interface `388e53d7…`. Logs: `kernel-boot/build/k612/logs/session-20261124/` (ignored).

- **Interface stage 2, confirmed by the user:** no flicker at start-up, no garbled line,
  Devices list shows the paired phone, first knob push after CarPlay works, wheel keys
  work from Home.
- **Wi-Fi firmware loaded** on this boot of the timer kernel (the failure of 2026-11-23
  did not recur; still unexplained).
- **NAND raw dump under stock (read-only, `mtd_rawdump` uploaded to RAM):** mtd11, 4, 3,
  0, 1 and 5 read with OOB to `.local/nand-raw-20261124/` (ignored). No read errors; data
  equals the reference of 2026-11-23. `decode_rawdump.py` finds, on mtd1 and mtd5, a BCH
  code correcting 7 bits per 1024 bytes over GF(2^14) (primitive polynomial 0x4443, 98
  parity bits in 13 bytes, stored with a fixed offset); every programmed step of mtd5 is a
  codeword. Open: the stock kernel's ECC layout ioctl reports 13 ECC bytes at OOB 3..15
  where the model has 26 at 3..28 (the checker reports "model not confirmed" for that
  alone); mtd0 (S-Loader) is not in this code (no common generator; stock logged "Read
  Data err more than 8 bit" 30 times during the dump, consistent with those pages).
- **Siri silent again; cause traced.** The audio host decoded every reply and reused the
  warm output, and the stream node was running, yet nothing was heard. With
  `GST_DEBUG=basesink:5,audiobasesink:5,rtpjitterbuffer:4,pulse:4`: buffers reach the
  low-latency sink 0.7 s (steady) to 8 s (start of a reply) behind the pipeline clock, and
  the sink writes them by timestamp to a position already played, without reporting a drop
  (50 "dropping late sample" lines in all). The lag was measured with logging on, which
  itself loads the CPU. Lowering `clock.min-quantum` to 256 at runtime changed nothing.
  With `LIVI_AUDIO_REALTIME_SINK_ARGS=sync=false` the user hears Siri again, with some
  choppiness and delay remaining. The launcher now sets it by default (not yet in a stick
  image). Why the path runs behind is being analysed offline
  (`k612/research/livi-realtime-audio-backlog.md`, when written).
- **Debug logging froze the unit for about three minutes:** the audio host's log grew to
  16 MB in the RAM overlay with the host at 68 % system time, reads from the stick stalled
  (a thread in `squashfs_readahead`, one request in flight on `sda`, load 18) and
  `openp2000-carplay restart` hung until the host was killed. The stick read errors of
  2026-11-23 may have been the same starvation. Do not run GStreamer debug levels of 5 on
  the unit for more than one short reply, and write the log off the unit.
- **Not done:** the plain call, the call-only echo canceller, per-thread CPU. The user
  asked to stop and work offline on a faster AAC decoder and on freeing CPU first.

## Fourth CarPlay session: flush on reuse, per-thread CPU, FFmpeg AAC decoders (on the unit, 2026-11-24)

Stick image `900ed3a6…`, fork `b9c489e1`, kernel `cc78ade4…`. Logs and the per-thread
sampler output: `kernel-boot/build/k612/logs/session-20261124b/` (ignored; `threads.py`
there turns the samples into per-thread shares).

- **Defaults (arrival order, flush on reuse):** user: "mostly ok but Siri is still choppy
  and frames drop when I activate it". The plain call was not reported separately.
- **Per-thread CPU, 3 s windows, share of the one core.** Music only: idle 53-64 %;
  music streaming thread (`rtpjitterbuffer0:src`, faad) 14 %, `tokio-rt-worker` in
  livi-core 6 %, PipeWire data loops 4 %, pulse client thread 3 %, pipewire-pulse 1-2 %,
  `out:src` 1-2 %: about 29 % for music in all. During Siri: idle 0 % throughout, system
  time 24-36 %; audio decode threads 15-24 %, WirePlumber 11-23 %, microphone thread
  10-15 %, PipeWire and its Pulse layer 12-15 %, video threads 15-20 %, audio host main
  thread 7-8 %. WirePlumber also took 22 % for about 3 s when the music stream started.
- **FFmpeg AAC decoders (`LIVI_AUDIO_AAC_DECODER` in `/etc/openp2000/carplay.env`):** music
  streaming thread 11-12 % with `avdec_aac_fixed` and about 11 % with `avdec_aac`,
  against 14 % with `faad` (libavcodec mapped in the host, libfaad not). The emulated
  ratio of 3-4x does not carry over: the decoder is not the bulk of that thread. What
  the remaining 11 % is has not been measured (the kernel has no perf events).
- **Not done:** delay cap, thread priority, paused parking, echo canceller. Stopped to
  build a profiling kernel and to look at WirePlumber and the music chain offline.

## Fifth CarPlay session: profiling kernel, xz refaults found (on the unit, 2026-11-24)

Profiling variant `c64527e9…` (first boot on the unit: boots, modules load, Wi-Fi and
CarPlay as on the default spike), stick image `3425dec9…` (xz), fork `a7480699`. Thread
samples: `kernel-boot/build/k612/logs/session-20261124c/`; perf data and reports:
`kernel-boot/build/k612/logs/perf/` (`music.*`, `siri.*`; ignored).

- **perf works on the unit:** static `perf` in the stick root's tmpfs, `cpu-clock` at
  249 Hz system-wide, 2333 samples in 10 s (284 KiB), `report.sh` resolves kernel and
  Debian libraries (debug files by build ID); LIVI's binaries resolve to addresses only.
- **Trimmed sound setup is live:** default source `ark_adc`, WirePlumber on the reduced
  profile, no `pactl subscribe` child of livi-core, the music stream reaches the server
  as float32. User: music level and sound fine.
- **Music thread 8-9 % of the core** (14 % with faad in the morning, 11 % with
  `avdec_aac` before mu-0001 and raw caps).
- **Siri start: 77-78 % system time for about 6 s**, charged to livi-gst-host, pipewire
  and pipewire-pulse. In the 30 s capture `lzma_main` is 13.9 % of all samples, with
  `dict_repeat`, `lzma_len` and `crc32_body` about 18 %: xz decompression of squashfs
  blocks. `/proc/vmstat` at 510 s: `workingset_refault_file 11802`, `pgsteal_kswapd
  32745`; MemAvailable 30 MiB of 174. Code pages are evicted and read back, each read
  decompressing a 256 KiB xz block. User: Siri still a bit choppy, video stuttered.
- **RAM held by the bring-up:** 16 MiB of LIVI binaries uploaded into the overlay
  although the image holds the same files (`LIVI_UPLOAD=1`), 19 MiB for the uploaded UI,
  2 MiB perf; CMA 64 MiB, 21 free.
- **init's diagnostic loop:** PID 1 and its children (`cat`, `exe`, `ps`, `sh`) were
  about 9-11 % of the samples: for the first 150 rounds it wrote a snapshot to the
  sync-mounted stick every 2 s. Every test of 2026-11-24 ran inside that window.
- **livi-core's `tokio-rt-worker` (6-7 %)**: mostly `memcmp` and `free` in libc; no
  symbols for the callers yet.
- **Reported by the user, not yet examined on the unit:** no picture at all, not even
  the OpenP2000 UI, until the phone has connected and CarPlay starts; Bluetooth takes long
  to become discoverable.

**Changes made offline since (nothing run on the unit):** stick image in LZ4 with 64 KiB
blocks and the UI inside (`a95521a3…`, 134,811,648 bytes, image check 0 failed); kernels
with `SQUASHFS_LZ4`/`ZSTD` and an init that goes quiet once the stick root and network
are up, `p2000.diag=1` restoring the diagnostics (default `e637868c…`, profiling
`9852d1da…`, both VERIFIED; `k612/research/squashfs-refault-cpu.md`); `unit.sh` runs the
image's UI instead of uploading it. Drop `LIVI_UPLOAD=1` from the bring-up unless a new
build is being tried. An xz image no longer needs to be used; the old kernels cannot
mount the LZ4 image.

## Sixth session on the unit (2026-11-24 night): LZ4 image, autostart kernel

Profiling kernel `2a09dc22…` with the stick image `e4de1b93…`, jumped without uploads.

- **Autostart partly failed:** LCD at 10.9 s, UI at 11.0 s (home page shown), bt/i2c/audio
  modules by 13.0 s, services 16.5 s, hantro 16.8 s; `prep`, `config` and `keys` failed and
  LIVI was not started. Cause: the initramfs list had `dir /lib/p2000` before `dir /lib`;
  the kernel unpacks in order and does not create parents, so `/lib/p2000` and both helper
  scripts were dropped. Visible effects: kernel text over the UI and over the CarPlay video
  (fbcon still bound), and Bluetooth only when `unit.sh` started LIVI itself (~77 s after
  boot). The phone's session came about 5 s after LIVI started. `verify.sh` compared
  file contents, not order; it now fails any entry that precedes its parent directory.
  The key listener already had the CarPlay map (init starts it); the UI reads the FIFO.
- **Siri:** clear and responsive, the UI no longer slows down badly (user). After one Siri
  exchange at ~357 s uptime: `workingset_refault_file 4041` (11802 in the fifth session),
  MemAvailable 58 MiB (about 30 MiB with the uploads). No perf capture this time.

## Seventh session on the unit (2026-11-24 night): the autostart on its own

Profiling kernel `1df4cb95…`, stick image `e4de1b93…`, no Mac steps after the jump
(the bring-up timed out waiting for the login; it changed nothing). Uptime under 6.12:

| step | s |
|---|---|
| LCD, console prep, UI (home page) | 11.2, 11.3, 11.4 |
| bt / i2c / audio modules | 12.9 / 13.0 / 13.4 |
| services, hantro, LIVI config | 17.1, 17.4, 17.5 |
| key FIFO into the root, LIVI started (`done 0`) | 19.6, 24.7 |
| core listening, `openp2000-ui connected` | 20.5, 22.2 |
| Bluetooth adapter up, CarPlay published over Bluetooth | 23.5, 24.0 |
| phone connected, MFi auth | 33.3, 33.9 |
| CarPlay session, SETUP screen (clock stepped by the phone just before) | ≈34.6, ≈39.3 |

Bluetooth is ready at about 24 s (about 106 s with the Mac-driven sequence) and the
phone's picture is requested about 39 s after the kernel starts. LIVI's log shows no
bluetoothd restart. It did write `99-livi-hfp.conf` and asked systemctl to restart
WirePlumber, which the chroot ignores ("Running in chroot, ignoring command 'restart'"):
that HFP setting is not loaded on this boot; check it before the call test. Text console unbound (no kernel text). At ~541 s:
`workingset_refault_file 2177`, MemAvailable 65 MiB.

The missing `99-livi-hfp.conf` reload does not matter: it only limits the roles of
WirePlumber's BlueZ monitor, and our profile (`50-p2000.conf`) runs no BlueZ monitor;
LIVI's helper registers HFP itself.

**First call on the autostart image** (39 s, CarPlay telephony stream, Opus, 80 ms
latency): the user heard the other side well; the other side heard the user as "a bit
sharp" and heard an echo of themselves; video smooth, no stutter. The echo is expected: no
echo canceller runs yet. The sound card exposes only playback volume (no capture gain
control), so the sharpness has to be looked for in the ADC driver's capture setup or in
LIVI's uplink chain, not in a mixer.

## Eighth session on the unit (2026-11-25 morning): microphone probe, echo canceller

Profiling kernel `98cd42c7…`, stick image `06b80727…`. Autostart `done 0` again (LIVI at
25.0 s). Logs and recordings: `kernel-boot/build/k612/logs/session-20261125/`,
`logs/mic-probe-20261125/` (ignored).

- **Microphone probe** (pw-record from `ark_adc`, 48 kHz stereo): the car has one mono
  microphone, delivered on the left channel; the right channel is digital silence
  (-96 dBFS). Speech peaks -16 to -17 dBFS, 90th-percentile 10 ms frames about -36 dBFS.
  The path is bright: 2–4 kHz about as loud as 0.3–1 kHz, a steep fall above 4 kHz
  (4–6 kHz about 17–28 dB down). Registers: `0xE8200000 = 0x06FF0F41`, ADCR0 `0x1FF`.
- **ADCR0 comparison** (parameter changed, input reopened with `pactl suspend-source`,
  register read back during each take; restored 0x1FF): 0x0FF and 0x100 are 5–8 dB
  quieter and at least as bright (centroid 1.8 kHz against 1.66 kHz). ADCR0 is not the
  cause; 0x1FF stays. Writing the parameter alone does nothing while WirePlumber keeps the
  input open (`hooks.node.suspend = disabled`): the driver reads it when the PCM opens.
- **Echo canceller `fast`** (`LIVI_CALL_MIC_*`, `OPENP2000_CALL_AEC_GAIN_DB=12`): the helper
  started at the telephony SETUP and the canceller process ran from the first ring; its
  data loop took about 40 % CPU (estimate was 21–27 %), idle 0 % for about 9 s: the video
  stuttered at call start. LIVI's `gst-device-monitor` also started (6–8 %).
- **Echo canceller `aecm`** (`OPENP2000_CALL_AEC_PROFILE=aecm`), 46 s answered call: no
  stutter, **the far end heard no echo**. Data loop about 30 % during the call (about
  25 % above the 4–5 % baseline of the main PipeWire loop), idle 10–20 %, 0–3 % only in
  the first 3–6 s while the process starts.
- The settings were in a RAM-only `/etc/openp2000/carplay.env` (overlay); gone after a
  reboot. The user judged the voice fine with `aecm`; it is now the launcher default
  (`LIVI_CALL_MIC_HELPER=` empty turns it off).
- **NAND read-only driver, first runs** (modules built against the running profiling tree
  with `NAND_TARGET=perf kernel-boot/k612/nand/build-scratch.sh`: zImage prefix equals
  `zImage-spike-perf`, Image unchanged by the MTD options; `ark_nand_ro.ko d0c14352…`):
  - `register_mtd=0`: READID `01 f1 80 1d`, ONFI; `NAND_CR 0x006fffff`, `BCH_CR 0x182`,
    `BCH_NAND_STATUS 0x00040040`, **`BCH_INT_MASK 0x0`** (stock's probe writes 0xf; harmless,
    the driver polls).
  - `register_mtd=1`: the core names the chip **Spansion S34ML01G2**, 128 MiB SLC, and warns
    that 7 bits per 1024 bytes is below the chip's stated 4 bits per 512 (stock uses the
    same code, so reads must match it; relevant for any future write). 13 read-only
    partitions with stock's names and sizes plus `tail`; **0 bad blocks** (RAM scan).
  - `mtd4` (arkdata) and `mtd11` (Unicode) read through `/dev/mtdNro`: 256 pages,
    0 corrected, 0 failed, 0 timeouts, 0 blocked commands; **byte-identical** to the stock
    dumps of 2026-11-23 (`.local/nand-ref-20261123/mtdN.a.bin`, ignored).
  - `mtd0`–`mtd3`, `mtd5`, `mtd6` (rootfs, 106 MiB), `mtd8`–`mtd10`, read twice (60,352
    pages per pass, about 85 s each over Wi-Fi): both passes equal and **byte-identical to
    stock** for every partition. 0 corrected bits, 0 timeouts, 0 blocked commands.
    32 uncorrectable 1024-byte steps per pass, all in the boot area: 28 in S-Loader
    (pages 0–19; 20 in pages 0–15) and one page each at the start of U-boot (page 64) and
    U-boot_back (page 320), which use the boot ROM's own code. No other partition reported
    one. `userdata` (mtd7) was not read (private SSH material).
  - **UBI and UBIFS, read-only:** `ubi.ko mtd=6` attached in read-only mode ("MTD device 6
    is write-protected"): 848 good PEBs, 0 bad, 0 corrupted, one volume `rootfs`, max/mean
    erase counter 4/0, image sequence 1659688843; UBI warns that only 8 PEBs are reserved
    for bad-block handling where it would like 20. `ubifs.ko` first failed ("cannot
    initialize compressor lzo"): the kernel had no crypto LZO; `build-scratch.sh` now also
    builds `lzo`, `deflate`, `zstd` and their libraries as modules (Image unchanged). Then
    `mount -t ubifs -o ro`: R/O mode, 99 MiB, media format w4/r0, 96 % used. All 1,041
    files hashed on the unit: 1,037 equal to the files extracted on the Mac from the stock
    dump `mtd6.a.bin` (ubi_reader); the other 4 are man pages that differ only in case
    (`md5.3`/`MD5.3`…), which the Mac's case-insensitive disk merges. Unmounted, UBI
    detached. The extract was deleted afterwards (it holds the stock adb key).
  - After all of it: `failed_steps 124` (all in the boot area as above), 0 corrected bits,
    0 timeouts, 0 blocked commands. The driver stays loaded until the next reboot.

## State for the next session on the unit (prepared 2026-11-24 late night; run as the eighth session)

Nothing below had run on the unit.

- **Kernels:** default `zImage-spike b3d597c3…`, profiling `zImage-spike-perf 98cd42c7…`,
  both VERIFIED; the only change against the seventh session's kernels is the ADC driver's
  `adcr0` parameter, now writable at run time (`/sys/module/…/parameters/adcr0`, read at
  each capture start; default unchanged 0x1ff).
- **Stick image `06b80727…`** (135,065,600 bytes, image check 0 failed / 220 ok): the
  call-only echo canceller (plugin `libspa-aec-p2000.so 28d8e65f…`,
  `/etc/openp2000/call-aec.conf`, `/usr/local/sbin/openp2000-call-aec`), inert until the
  `LIVI_CALL_MIC_*` lines are in `/etc/openp2000/carplay.env`; `livi-gst-host 359a6a4e…`
  with fork `2d464d73` (mic-0001: `LIVI_UPLINK_MIC_CHANNEL=left`, `LIVI_UPLINK_MIC_GAIN`,
  both unset = unchanged). Other LIVI binaries as before. Lines: `carplay.env.example`.
- **Call microphone findings** (`k612/research/call-mic-sharp.md`, offline): the call
  uplink is 16 kHz mono Opus 48 kbit/s; resampling and Opus complexity 2 are clean; the
  right ADC channel is silent and the mono average loses 6 dB; speech peaked near
  -22 dBFS against stock's AGC to -2 dBFS with HPF and NS; the driver writes ADCR0=0x1ff
  (max gain + mic enhance) at every capture start, which stock never did.
- **Plan, one change at a time, each with the user's go-ahead:** (1) the microphone probe
  `research/call-mic/unit-capture-probe.sh` (RAM recording, copied off and analysed on the
  Mac); (2) a call with `LIVI_UPLINK_MIC_CHANNEL=left`, then `LIVI_UPLINK_MIC_GAIN=2.0`;
  (3) the echo canceller (`fast`), with per-thread CPU sampling and video smoothness;
  (4) `aecm` if `fast` costs too much; (5) ADCR0 values (0x0ff, 0x100, 0x000) only if the
  probe points at the converter.

## State for the next session on the unit (prepared 2026-11-24 night; run as the seventh session)

- **Kernels with the initramfs order fixed:** default `zImage-spike 8eed3a46…`, profiling
  `zImage-spike-perf 1df4cb95…`, both VERIFIED (including the new parent-order check).
  The stick image `e4de1b93…` and `p2000-openmmi.conf` stay as they are.
- **To check:** the autostart reaches `livi started` with no failed step; no kernel text on
  the UI or the video; time to Bluetooth discoverable and to the phone's session without
  the Mac; then a call, the remaining audio trials and the echo canceller.

## State for the next session on the unit (prepared 2026-11-24 evening; run as the sixth session)

Superseded kernels: the hashes below have the initramfs order bug (see the sixth session). Details: `k612/research/autostart.md`,
`squashfs-refault-cpu.md`.

- **Kernels with the autostart and their own modules embedded:** default
  `zImage-spike 8d2d06c2…` (5,008,485 bytes), profiling `zImage-spike-perf 2a09dc22…`
  (5,154,925 bytes), both VERIFIED. They read LZ4/ZSTD/XZ images; init goes quiet after
  start-up (`p2000.diag=1` restores the diagnostics).
- **Stick image `e4de1b93…`** (LZ4, 134,815,744 bytes, image check 0 failed / 203 ok):
  fork `f0b13f40` (UI `c4cabb07…` with st-0001: home page until the phone's picture
  exists), the bluetoothd drop-in pre-seeded so the helper need not restart it.
- **On the stick, beside the image:** `p2000-openmmi.conf`
  (`kernel-boot/k612/rootfs/p2000-openmmi.conf`: rhd, side dock, knob).
- **Autostart:** after the stick root is mounted, `/bin/p2000-autostart` (initramfs) runs
  LCD, console prep, the UI, modules bt/i2c/audio, services, hantro, LIVI's config, the key
  listener, LIVI. Status in `/run/p2000-autostart.status`, log
  `/var/log/p2000-autostart.log`. Off with `p2000.autostart=0` (`CP_MANUAL=1` on the
  jump) or a file `p2000-autostart.off` on the stick. `unit.sh up-612` waits for it and
  prints the status; `LIVI_UPLOAD=1`, `UI_UPLOAD=1` and `CP_*` still override.
- **To check on the unit:** time to the first picture and to Bluetooth discoverable (the
  estimate is about 35 s for Bluetooth against about 106 s); home page until CarPlay
  video; `workingset_refault_file` and `lzma_*` in a perf capture of the Siri start; init
  quiet and the stick remounted read-only; MemAvailable; then Siri, a call, the remaining
  audio trials and the echo canceller.

## State for the next session on the unit (prepared 2026-11-24 afternoon; run as the fifth session)

Offline after the fourth session; nothing below has run on the unit. It replaces the
morning's list that follows.

- **Stick image `3425dec9…`** (79,151,104 bytes, image check: 0 failed): fork `a7480699`
  (`livi-gst-host 9b95e316…`; mu-0001 attaches the volume controller only while a ramp
  runs), trimmed WirePlumber profile and lean PipeWire/pipewire-pulse files
  (`k612/research/wireplumber-cpu.md`), `ark_adc` as default source, launcher defaults
  `LIVI_AUDIO_AAC_DECODER=avdec_aac LIVI_AUDIO_SINK_CAPS=audio/x-raw` beside
  `sync=false` for the low-latency sink. `carplay-config.sh` writes
  `huVolumeLinkSystem: false` (no `pactl subscribe` watcher in livi-core).
- **Profiling variant** `kernel-boot/build/k612/perf/zImage-spike-perf` (`c64527e9…`,
  VERIFIED with its own modules), static `perf` (`d167daf7…`), `k612/perf/perf-capture.sh`
  and `report.sh` (`k612/research/profiling-perf.md`). Boot it with
  `K612_OUT=kernel-boot/build/k612/perf K612_IMAGE=zImage-spike-perf` in front of the usual
  `unit.sh up-612 --confirm`. Never mix its modules with the default spike's.
- **Offline findings behind these** (`k612/research/livi-music-path-cpu.md`): GStreamer's
  `volume` runs a per-sample double-precision C path whenever a control binding is
  attached, and with `avdec_aac` the conversion to S16 costs about as much as the decoder;
  instruction counts under qemu: music thread 42.9 (faad) / 24.4 (avdec_aac) today, 12.6
  with mu-0001 and raw caps. WirePlumber costs nothing idle and rescans every stream on
  each stream add or remove; the volume watcher spawned 21 `pactl` per Siri-like cycle.
- **Order on the unit:** bring up on the profiling variant; per-thread sampler and a 10 s
  `perf` capture with music, then during Siri; listen for music level and ducking (mu-0001
  changes the fade path); a plain call; then the remaining trials (delay cap, thread
  priority, paused parking) and the call-only echo canceller.
- **Unverified:** that the variant boots and perf records; every CPU figure above on the
  real core; no idle suspend of the ADC; `support.dbus=false` and real-time scheduling.

## State for the next session on the unit (prepared 2026-11-24 morning; run as the fourth session)

Offline after the third session; nothing below has run on the unit.

- **Stick image `900ed3a6…`** (79,147,008 bytes): fork `b9c489e1`
  (`livi-gst-host 19c5fbf1…`), launcher default `LIVI_AUDIO_REALTIME_SINK_ARGS=sync=false`,
  slim FFmpeg 7.1.1 with `avdec_aac` and `avdec_aac_fixed`
  (`k612/research/aac-decoder-ffmpeg.md`; under qemu 3.1x and 4.2x less CPU than `faad`,
  relative figures only). The launcher still decodes music with `faad`.
- **Fork patches rt-0001…0004** (`k612/research/livi-realtime-audio-backlog.md`): a reused
  warm output is flushed before the next stream (on by default); optional
  `LIVI_AUDIO_REALTIME_MAX_DELAY_MS`, `LIVI_AUDIO_REALTIME_THREAD_PRIO`,
  `LIVI_AUDIO_WARM_PARK=paused`. The analysis found that late buffers are accepted and
  played as silence by pulsesink/pipewire-pulse, that the backlog forms upstream of the
  sink, and that a parked output's clock was 5.8 s behind (inferred: one graph period lost
  per xrun of the parked node).
- **Order on the unit**, each step with per-thread CPU readings and nothing left running:
  Siri twice and a plain call on the defaults (flush on reuse); then, one line at a time in
  `/etc/openp2000/carplay.env` (listed in `carplay.env.example`): the sink buffer settings,
  the 80 ms delay cap, thread priority 5, `avdec_aac` against `avdec_aac_fixed` against
  `faad` with music, paused parking; then the call-only echo canceller.

## State for the next session on the unit (prepared 2026-11-23, not yet run)

Built offline after the sessions above; none of it has run on the unit.

- **Kernel** `zImage-spike` `cc78ade4…d38c` (one-shot clock events,
  high-resolution timers). Wi-Fi came up in 2 of its 3 boots; the firmware
  download failure of the first one is unexplained.
- **Stick root** `p2000-root.sqsh` `560b4cb3…fc0a` (78,426,112 bytes, 181
  checks, 0 failed), **not yet on the stick**: PipeWire `min-quantum` 1024;
  launcher with `LIVI_UPLINK_OPUS_ARGS=complexity=2` and
  `LIVI_AUDIO_PREWARM_OPUS_RATES=24000,16000`; LIVI fork `d1dd9d3f`
  (`livi-gst-host` `d2f95f52`, `livi-core` `f7ffc125`, `openp2000-keys`
  `cc8fb0b5`): optional output caps and resampler quality, optional AAC
  decoder element, prewarm list, telephony helper hook (off unless set).
- **UI** `openp2000-ui-armv7` `388e53d7` (uploaded by `unit.sh`, started with
  CarPlay by default): first frame only after core's state, seam row 49 and
  colour-key holes, key release follows its press, headlight night mode,
  settings and status from core (`research/livi-ui-carplay-switch.md` §6).
- **Call echo canceller**: `audio/aec3-spa` with profiles and the fixed
  helper; not in the image; switched on per session through
  `/etc/openp2000/carplay.env` (`LIVI_CALL_MIC_HELPER`, `LIVI_CALL_MIC_DEVICE`).
  Budget measured without it: about 40 % idle in a call.
- **NAND**: `kernel-boot/k612/nand/` (read-only driver, `check_dump.py`,
  `mtd_rawdump`, `decode_rawdump.py`); first step is a raw dump of small
  partitions under stock (`research/nand-driver-port.md` §6).
- Optional settings to try one at a time: `LIVI_AUDIO_SINK_CAPS=audio/x-raw`,
  `LIVI_AUDIO_RESAMPLE_QUALITY=1` (`research/livi-audio-cpu.md`).
- Open from 2026-11-23: stick read errors at 574 s (one session), the Siri
  recheck after the fork's parking changes were reverted, wheel keys and
  speed of the home screen, bond persistence.

## GPU identity (read on the unit, 2026-11-22)

Read-only `devmem` reads at `0xE0F00000` under 6.12: model `0x00000300`
(**GC300**), revision `0x4650`, date `0x20140504`, features (`0x1C`)
`0xE02C7ECA`, minor features `0xE1399FFF` / `0xBE13B219` / `0xCE190000` /
`0x08000001`, specs `0x92108864`, identity (`0x18`) `0x08010000`. Feature bit 2
(3D pipe) is clear and bit 9 (2D pipe) is set: a 2D-only core, as the offline
report inferred. So etnaviv cannot give OpenGL here; plan step 3 is closed and
the UI stays on the software renderer. The 2D engine could still accelerate
fills and blits later (see `kernel-boot/k612/research/gpu-etnaviv.md`).

## MFi chip over mainline I2C (read on the unit, 2026-11-22)

With the `i2c` module group loaded (`i2c-designware` platform driver and
`i2c-dev`; controller identity `0x44570140`, interrupt on VIC low 17),
`/dev/i2c-0` appeared and the Apple authentication coprocessor answered at
7-bit address `0x11` (nothing at `0x10`): device version `0x05`, firmware
version `0x01`, authentication protocol `2.0`, device ID `00 00 02 00`. Read
with separate write and read transfers and retries, as the chip NAKs while
busy. The chip's reset line (gpio2 line 31) was already released.

## Knob, checkbox and boot-screen fixes in NAND (on the unit, 2026-12-07): work

Stick-free install, one cold start (`update` = kernel + filesystem): kernel
`zImage-install-nand-mcutx` `77006203…` (OpenP2000 splash, NAND state support present but
off), root `kernel-boot/build/k612/rootfs-nand-knob-ui/rootfs.img` `78ff8b32…` (fork
`f6016df8`: knob rotation on CarPlay's wheel, checkbox tick, focus and touch; `MCU_READY=1`,
`STATE_FLASH=0`). The user reports:

- **CarPlay controls fixed**: the iDrive knob reaches the on-screen CarPlay buttons
  (`research/carplay-knob-input.md`, `research/knob-fix-build.md`).
- **Settings checkboxes work** (`research/ui-checkbox-toggle.md`).
- **Boot screen works**: the OpenP2000 picture instead of kernel text (the `ring` design built in;
  U-Boot's logo in mtd8 is still stock, no logo stick run).
- **Reverse: nothing**, as expected: `ark-revcam.ko` is compiled only, not in the image and never
  loaded (`research/reverse-camera.md`).
- **No persistence**, as expected: NAND writing stays off without an opt-in; a paired phone is
  forgotten at power-off (`research/persistent-state.md`, section 7 rehearsal not run).

## OpenP2000 boot branding (2026-12-06, offline; kernel splash confirmed on the unit 2026-12-07)

`kernel-boot/k612/research/boot-branding.md`, `kernel-boot/k612/branding/`.

- **U-Boot's logo** (mtd8): read with `bootlogo_size` bytes to 0x0E000000, decoded by the ARK
  hardware JPEG block (0xE0200000, polled for at most 100,000 rounds), shown unscaled and centred
  on OSD2. The stock logo is a baseline 4:2:0 400x240 JPEG; `branding/make-bootlogo.py` writes
  that exact form (standard library only) and `make-stick.sh logo` / `logo-stock` write the
  stick (`update` = `bootlogo`). Not flashed.
- **Kernel splash**: the cold-boot fixups draw the OpenP2000 picture (OMS1 in the device tree,
  9.4 KiB) into OSD1's buffer before switching from U-Boot's logo; the text console runs as
  before but hidden on the second half of the vendor buffer, shown on `p2000-diag.on`, autostart
  off, no root (~18 s), a panic, an LCD driver failure or 60 s without handover. The autostart
  starts the LCD driver with fbcon kept off it and the picture redrawn until the UI's first
  frame. Command line unchanged; root image unchanged; kernel ids unchanged.
- Kernel for the unit: `zImage-install-nand-mcutx` `94d6cd1d…` (kernel-only flash). Three
  design proposals (`wordmark`, `ring` in the build, `stacked`) await the user's choice.

## L2 cache fix and Wi-Fi watcher on the unit (2026-12-06, evening): calls and Siri better

Kernel-only flash of `zImage-install-nand-mcutx` `f8b3611e…` (stock's PL310 set-up in the
device tree, Wi-Fi watcher, RAM diagnostic record, early init quiet; kernel id unchanged, so
the root in mtd6 stayed). Read over the control session.

- `L2C: DT/platform modifies aux control register: 0x02020000 -> 0x22020000`, `L2C-310 I
  prefetch enabled, offset 1 lines`, `AUX_CTRL 0x26020000`, as the build expected.
- Boot without the stick: NAND root 3.50 s, UI started 5.33 s, wlan0 7.48 s, access point
  11.14 s, SSH 11.24 s, init quiet at 12.84 s (was 135 s), `done 0` 22.41 s.
- **User: a call "seemed better", Siri "much better"** (canceller on, aecm).
- Baseline with CarPlay connected: 47 % busy (the UI thread was active, 7.7 %); a call was
  not sampled on this boot.
- The Wi-Fi watcher is running; it had nothing to repair on this boot.

## Stick-free install (on the unit, 2026-12-06): our kernel and root in NAND

`install-root` stick (`make-stick.sh --allow-rootfs`): `zImage-install-nand-mcutx` `0c3e49cc…`
+ `rootfs.img` `a854ba16…` (trimmed root, `MCU_READY=1`, the access point template, DHCP
settings and Dropbear copied from the pinned r10 root at build time), `update` = `kernel` +
`filesystem`. Flashed by U-Boot on a cold start; the kernel renamed `update` once it ran
from the flashed root. mtd5 and mtd6 are now ours; userdata and the bootloaders untouched.
The way back is `make-stick.sh --allow-rootfs recovery-root` (never run on the unit yet).

- **First boot with no stick:** UI and Bluetooth up, **no access point** (no Wi-Fi, so no SSH
  or CarPlay). No log: with no stick the unit has nowhere to save one.
- **Next cold start, no stick:** everything up. `root NAND (UBI volume rootfs on mtd6,
  read-only)` 4.59 s, flash carry from `our root image (usr/share/p2000-stock ...)` 6.30 s,
  `mcu-ready sent (enabled by /etc/openp2000/mcu-ready.enable in the root)` 5.18 s, UI started
  6.45 s, wlan0 up 8.19 s, access point 12.20 s, SSH 12.38 s (same host key), `done 0` 25.26 s.
- So the access point is **intermittent** on cold starts (the cold-boot contract's "Wi-Fi
  chip on usb1 from reset" risk is the main suspect; unconfirmed). In progress: a RAM
  diagnostic record saved to any stick plugged in later, and a bounded Wi-Fi recovery loop.
- Also seen: init went quiet only at 135 s (cause under investigation).
- **2026-12-09, r2 (`bb4da9c8…`), with the watcher installed:** one cold start again showed the
  home screen but, from the phone's side, no Wi-Fi and no CarPlay for some minutes; the next
  start was fine. No record (RAM only). Ranked causes, the watcher's gaps (a network start that
  hangs had no step; hostapd's `-f` log was never written: no `CONFIG_DEBUG_FILE`) and the
  change built for a later image, not installed and not run on the unit: a boot history and the
  records of failed or session-less boots kept in the flash state (`install/bootlog.sh`,
  `p2000-bootlog`): `kernel-boot/k612/research/wifi-no-start-20261209.md`.
- **CPU, stick-free boot, CarPlay connected** (per-thread sampler over the control socket,
  2 s windows, one read of all `/proc/*/task/*/stat` per window; outputs in
  `logs/session-20261206/cpu-stickfree/`):
  - Baseline (session up): 45 % busy (user 26, system 16, softirq 3); top threads
    `rtpjitterbuffer` 11 %, `tokio-rt-worker` 9 %, PipeWire loops about 7 %.
  - **Call** (aecm canceller running, `pipewire -c openp2000-call-aec.conf`): **99-100 % busy**
    for the whole minute (user 62, system 33, idle 1); canceller loop 15.8 % plus main
    PipeWire loop 13.1 % (about 29 %, as in the 2026-11-25 benchmark), downlink
    `rtpjitterbuffer` 16.8 %, uplink `audio-source:sr` 14.8 %. The benchmarked aecm call had
    10-20 % idle; the 10-20 % extra is not located yet.
  - **Siri:** 91 % busy (user 52, system 33, idle 8), six of ten windows at 100 %; WirePlumber
    7 % (stream set-up), as in earlier sessions (0 % idle during Siri on 2026-11-24).
  - **Ruled out:** root compression (0 major faults in every run, the trimmed root is zstd);
    CPU/bus clocks (sys 0x40 and 0x14C-0x158 equal to stock's; 0x174/0x178 are the audio
    NCOs the driver sets per stream; only sys 0x140 differs, in an unknown bit).
  - The first call of the boot logged `call microphone helper is not ready, plain
    microphone` (ran without the canceller).
  - **A/B, call without the canceller** (`LIVI_CALL_MIC_HELPER=` in a RAM-only
    `/etc/openp2000/carplay.env`, CarPlay services restarted; no `pipewire -c` during the call):
    about 80-85 % busy during the call (two windows at 100 %, call ended after 38 s, 41-49 %
    after it). Downlink `rtpjitterbuffer` 7.3 % and uplink `audio-source:sr` 7.2 %, half of
    their values with the canceller (16.8 % and 14.8 %). So the canceller costs about 20 % of
    the core directly and doubles the two LIVI call threads. The call without it is still
    about 20 % heavier than the 2026-11-25 benchmark's (about 40 % idle then).
  - User: without the canceller the call and the UI were smoother but the far end heard
    echo again; Siri's reply is stuttered or late (not silent).
  - **Likely cause of the extra ~20 %: the L2 cache is set up differently on a cold start.**
    After a kboot jump from stock (every earlier benchmark, and the 2026-12-06 rehearsal):
    `L2C-310 I prefetch enabled, offset 1 lines`, `AUX_CTRL 0x2e020000`. After U-Boot
    (now): no prefetch, `AUX_CTRL 0x06020000`. Mainline keeps an already-enabled L2's
    settings, so after kboot it inherited stock's; U-Boot never enables the L2. Fix in
    progress: stock's PL310 settings as device-tree properties in the install trees.
  - (A `devmem` read of 0xB0000100/0xB0000104 was made during this check, without asking
    first; a read only, nothing written. Not repeated.)

## Trimmed root on the stick, cold start (on the unit, 2026-12-06): boots to a CarPlay session

Same kernel in NAND (`dc21568e…`); the stick's `p2000-root.sqsh` replaced by the trimmed
`rootfs-nand/p2000-root-nand.sqsh` `9a04df08…` (79,998,976 bytes, zstd; the file inside
`rootfs.img` `2a6832cd…`); no `p2000-diag.on`, no `update`.

- `stick root mounted ... (p2000 NAND root: Debian trixie armhf, trimmed (rootfs-nand))`;
  `modules from the root image (usr/lib/p2000-kmod/f5577820…)`, so the modules image on the
  stick is no longer needed with this root.
- Autostart: start 12.88, MCU ready 13.33, UI started 13.97, bt 16.33, audio 17.87, services
  22.56, media 23.58, livi started 29.34, `done 0` 29.38 s; SSH ready 16.89 s; `active
  session #1`, H.264 screen set up, MFi auth succeeded. MemAvailable 65 MB with the session up.
- The only "No such file" lines in the logs (LIVI's udev rule template and unit templates, the
  `cp-bt` socket at start, bluetoothd's uinput) name nothing in the trim list
  (`removed-files.txt`, 423 entries).
- **Start-up cost found:** even without `p2000-diag.on`, init saves the kernel log and the
  cold-boot register log to the stick before it mounts the root (4.2 to 10.5 s here). That is
  about 6 s before the autostart that a normal boot does not need.
- User: music, Siri and a call all worked on this root.

## Cold start with Wi-Fi, SSH and CarPlay from the unit's own flash (on the unit, 2026-12-06): works

`zImage-install-nand-mcutx` `dc21568e…` (3,761,941 bytes; UBIFS read-only built in,
`install/flash-carry.sh`, `research/cold-start-credentials.md`) flashed by U-Boot from the
stick and started cold. Read over the SSH control session at 7 min uptime.

- **Credentials, read-only, into RAM:** `ubi1: attached mtd7`, userdata mounted `R/O mode` at
  9.65 s and unmounted, the stock root (mtd6) mounted `R/O mode` at 10.36 s and unmounted;
  `flash carry: SSH identity from userdata, access point (ssid carplay_<4 hex>), DHCP and
  Dropbear from the stock root, read-only; login: owner credential`.
- **Network:** wlan0 up at 12.70 s, access point at 15.74 s, `SSH ready ... at 15.97 s (same
  host key as the stock system)`; the user logged in and the control session opened with no
  host-key warning.
- **Autostart status:** start 12.18, MCU ready sent 12.76 (gate: 9 sent, 0 dropped, idle; sysfs
  `closed sessions=1 sent=9 dropped=0 stale=0 idle=1`), LCD 12.94, UI started 13.36, bt 15.72,
  i2c 16.14, audio 17.07, services 22.57, media 23.95, config 24.21, keys 26.58, livi started
  31.69, `done 0` at 31.84 s. About 5 s of the first 9 s are the `p2000-diag.on` writes.
- **CarPlay:** `active session #1`, `SETUP screen NATIVE (... codec=H264)`, `MFi auth
  succeeded`: a wireless CarPlay session came up on a cold start with no stock Linux involved.
- All 13 MTD partitions present; root still the stick's `p2000-root.sqsh` (stock volume
  refused, as designed); MemAvailable 61.8 MB with the session up. No oops.
- User: CarPlay is on the screen with sound.
- Not yet checked on this boot: calls, `reboot`, start-up time without `p2000-diag.on`.

## First cold boot from NAND (on the unit, 2026-12-06): works

`zImage-install-nand-mcutx` `5e4632ec…` (3,678,885 bytes) was written to the kernel partition
by U-Boot's updater from the stick (`update` = `kernel`; upgrade screen seen) and started cold
by U-Boot. The stock root file system is still in mtd6. Logs:
`kernel-boot/build/k612/logs/session-20261206/coldboot-run2/` (local, ignored).

- **Result (user):** it booted, the OpenP2000 UI started, the iDrive controller works. No Wi-Fi,
  SSH or CarPlay, as expected with no carry archive.
- **Cold-boot fixups did real work** (`coldboot.txt`): sys 6 of 18 registers changed (+064,
  +06c, +1e0, +1e4, +1ec, +1f0), uart2 fully programmed from U-Boot's reset state (6 of 6),
  lcdc +004 `03600101 -> 03600081`; no block skipped, no error.
- **Built-in read-only NAND driver:** READID `01 f1 80 1d`, S34ML01G2, 0 bad blocks; MTD ready
  at 0.63 s; `ubi0: MTD device 6 is write-protected, attach in read-only mode`, scan 1.42 to
  2.64 s (848 PEBs), `ubiblock0_0` created. The stock volume was refused (`NAND root not used:
  volume rootfs is dynamic, not static (stock UBIFS?)`) and the stick root used, as designed.
- **MCU ready frame:** `p2000 tx gate open: budget 9 bytes, 0 stale bytes discarded`, 24 ms
  later `closed (request): 9 bytes sent, 0 dropped, transmitter idle`. Keys arrived afterwards
  (user). The ARK UART's idle bits behave as assumed.
- **Timeline:** console 0.19 s; init 3.09 s; stick mounted 3.2 s; diagnostics written to the
  stick until 8.6 s (`p2000-diag.on`); `update` renamed to `update.done` 8.80 s; stick root
  mounted 10.79 s; autostart from 10.84 s; LCD driver 11.5 s; Bluetooth controller firmware
  loaded 14.2 s; video decoder registered 22.4 s. Wi-Fi chip enumerated and loaded its
  firmware at 1.77 s. `ark-restart` loaded (restart not triggered).
- **Known messages:** the BCH strength warning (7b/1024 vs 4b/512, as before) and `ubi0
  warning: cannot reserve enough PEBs for bad PEB handling, reserved 8, need 20` (stock image's
  reserve; read-only, harmless).
- **Not tested this boot:** sound, Bluetooth pairing, CarPlay, `reboot`, a boot without the
  stick (the kernel would show the no-root banner while mtd6 holds the stock root).
- **Unit state now:** 6.12 in mtd5; stock rootfs, userdata and bootloaders untouched. Stock
  comes back with `make-stick.sh recovery` and a cold start.

## Install build (2026-12-06, built and verified offline)

Stage 1 of the install: the 6.12 kernel in the 4 MiB kernel partition, written by U-Boot's
own updater from a stick; the root file system stays on the stick. Stage 2 (root in NAND,
no stick needed) is planned in `kernel-boot/k612/research/nand-rootfs-plan.md`.

- **Recovery is proven on the unit**: a cold start with a stick holding `update` = `kernel`
  and the stock `zImage` rewrites the kernel partition with no help from Linux
  (`kernel-boot/k612/research/uboot-recovery.md`, end).
- **Artifacts** (`kernel-boot/build/k612/install/`, `sh kernel-boot/k612/install/build.sh`,
  271 checks, reproducible): `zImage-install` 3,592,435 bytes `eeb5286a…` (MCU link
  receive-only), `zImage-install-mcutx` `b780debd…` (may send the one MCU ready frame, only
  with `p2000-mcu-ready.enable` on the stick), `p2000-modules.sqsh` `a75c05a8…` (modules,
  Bluetooth firmware, hostapd; must come from the same build as the zImage).
- **Cold-boot contract** (`research/cold-boot-contract.md`): forced built-in command line,
  U-Boot's ATAGs ignored (its 64 MiB memory tag and stock bootargs would break the boot),
  one simplefb on OSD1 at 0x0B400000, a start-up fixup table (`src/ark1668-coldboot.c`,
  `/coldboot` in `ark1668-p2000-install.dts`) for what U-Boot leaves unset (MCU UART, BT and
  MFi pads, clock selects), each logged; a block is only touched once its clock and reset
  are confirmed.
- **MCU ready frame and restart** (`research/mcu-ready-and-restart.md`): `fa 00 13 59 02 02
  00 b0 af`, tool `p2000-mcu-ready` (prints only unless `--send`); watchdog restart module
  `src/ark-restart` (compiled, never loaded on the unit).
- **Stick**: `install/make-stick.sh` (install and recovery modes, refuses anything but the
  `kernel` token), `install/README-stick.md`. The install kernel renames `update` to
  `update.done` on first boot when the stick's zImage is the running kernel.
- **Before flashing**: the kboot rehearsal in `install/REHEARSAL.md` (fixups must be no-ops
  on stock state except OSD1's address). Open for a cold start: no keys without the ready
  frame; no Wi-Fi, SSH or CarPlay until `p2000-carry.cpio` (access point and SSH material,
  user-provisioned, only the reading side exists) or stage 2 provides them.

## Installing on the unit: deferred research and known gaps

Recorded 2026-11-22 at the user's direction: come back to this after audio,
CarPlay and the remaining hardware work. Nothing here has been started.

**Constraints.** No serial console is available on the unit. The P2000 has
one SD slot and it belongs to the MCU, so an SD-card root filesystem (as
the P305 project uses on its board) is not an option.

**Mechanism and rollback (as understood, not re-verified).** The vendor USB
updater, run by U-Boot, writes whole partitions from an update package; it is
how the current custom firmware was flashed. Rollback is the original vendor
package through the same updater. Rule: never write the bootloader partitions
(S-Loader, U-boot, U-boot_back) or U-boot-Env. The updater resets userdata.
To verify before any kernel flash: from the bootloader source (the P305
project publishes it; our boot chain matches that unit's), what triggers the updater and
that it runs without a working kernel in flash. That has not been shown on
this unit. With no console, a damaged bootloader would mean opening the unit.

**Gaps before a flashed 6.12 can boot by itself:**

| Gap | State |
| --- | --- |
| NAND controller driver | **Not in mainline.** UBIFS, UBI and the raw NAND framework are mainline; the ARK controller driver is not. The NAND API changed heavily between 4.19 and 6.12, ArkMicro's 4.19 driver is unproven beyond a bad-block scan, the ECC layout must match stock exactly, and a wrong write can damage data. Approach when taken up: full NAND dump from stock first (reference and backup), read-only port compared block for block, writes last. |
| Hardware set-up at cold boot | Clocks, pin mux and the display are inherited from the stock kernel through kboot today. Without a console, rehearse by resetting them to the bootloader's state before a kboot jump. |
| MCU ready message | After a cold start the MCU sends keys only after the SoC's ready command (13/59); the link is receive-only so far. |
| Watchdog, restart handler | Not ported. |
| Kernel size | 48 kB over the 4 MiB partition with the initramfs and firmware inside; fits once those move to the root filesystem. |
| Reverse camera | Not started on 6.12. |

**Order when resumed.** A soft install first (stock kernel stays in flash and
jumps to OpenP2000 at start-up: no NAND driver needed, same flashing path and
rollback as today, slow boot), then the real install once NAND and cold boot
are proven. The first real boot must report on screen (console on the
bootloader's framebuffer) and to the stick, since there is no console.

## Open points

- **CarPlay focus navigation with the controller**: fixed (fork `47544671`, knob rotation on the
  HID wheel), confirmed on the unit 2026-12-07.

- **Hardware DSP option (gap).** The P2000 has a DSP option, fitted on the
  test unit (user, 2026-11-22). It is not handled in the SoC's software: the
  MCU controls it. This fits the audio port's finding that this unit's stock
  setting is `SoundType=5` (MCU sound backend) and that the EQ path reaches an
  ADAU1701 through the MCU. For OpenP2000 this means volume, routing and EQ after
  the DAC are MCU matters: which MCU messages select the unit's audio and set
  volume or EQ must be identified, the 6.12 MCU link is receive-only so far,
  and units without the DSP option may behave differently. Not started.

- **The external USB port fails with a stick under real I/O (2026-11-22,
  image `dff5d13b`).** The stick enumerates, mounts, and the stick root
  filesystem mounts, then reads fail; a single-block read then hangs with no
  controller interrupts and port resets do not recover it. The kernel-log
  writer to the stick amplified it (every error line caused another write).
  The stick root, and so the mainline Hantro test, BlueZ and GStreamer, are
  blocked on this. Under investigation: vendor 4.19 MUSB core changes versus
  mainline, and the glue.
- `LCD_BOOT=1` (LCD driver probing at boot) is untested.
- kboot's dry run can fail for lack of memory on a long-running stock system;
  `jump-612` stops in that case.
