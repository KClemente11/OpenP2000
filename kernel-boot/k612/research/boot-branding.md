# OpenP2000 boot branding: U-Boot's logo, the kernel splash, the hidden console

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Date: 2026-12-06. Offline work only: nothing was sent to, read from or written on the unit,
no real stick was written. Labels: **[V]** verified in a file (path:line, or a run address in
`uboot.bin`) or by a test here, **[I]** inference, **[U]** unknown / not seen on the unit.

Goal (user): a clean, OpenP2000-branded boot. No kernel text on the screen during a normal boot,
an OpenP2000 picture instead until the UI's first frame, and optionally an OpenP2000 logo in place
of the vendor logo U-Boot shows. Errors must still show; `p2000-diag.on` keeps the text console.

Sources: `uboot.bin` (SHA-256 `4096889a…6601f8`) from the vendor update package
`vendor-update-v20221121.zip` (not in this repository), disassembled with
`arm-linux-gnueabihf-objdump -D -b binary -marm --adjust-vma=0x30000` (image `p2000-k419:0.3`),
**run addresses** below; the unit's bootlogo partition dump `.local/nand-612-20261125/mtd8.a.bin`
(SHA-256 `7e417a73…`, identical to `mtd8.b.bin`); the arkdata dump
`validation/hw-survey-20261116/arkdata.bin` (limcet worktree); the 6.12 tree in the docker
volume `p2000-k612-src`.

## 1. The boot logo: what U-Boot reads, decodes and shows

### 1.1 Format and storage [V]

| Item | Value | Where |
| --- | --- | --- |
| Partition | `bootlogo`, mtd8, 512 KiB at NAND 0x075A0000 | `mtdparts` string 0x77230; kernel log of 2026-12-06 |
| Content (stock) | a JPEG at offset 0, 0x3B33 = 15,155 bytes (EOI `FF D9` at 0x3B31), rest erased (0xFF) | `mtd8.a.bin` |
| Stock JPEG | JFIF APP0, Exif APP1, ICC APP2 (3,160 bytes), 2 DQT (8-bit), **SOF0 baseline, 8-bit, 400x240, 3 components: Y 2x2 q0, Cb 1x1 q1, Cr 1x1 q1 (4:2:0)**, the four Annex K Huffman tables (byte-identical to ITU-T T.81 K.3), one interleaved scan, no DRI; a grey "Mr12volt" wordmark on `#0f0f0f` | `make-bootlogo.py check --stock` |
| Length used | env `bootlogo_size` (hex); unset or <= 0: the partition size | 0x6bf58-0x6bfd8 |
| Writer | updater token `bootlogo` (0x31408): `0x30bd0("bootlogo", file "bootlogo")`: `bootlogo_size` = file size, `nand scrub` of the whole 512 KiB, `nand write` of the file size, `saveenv` at the end; **no size check** | 0x31408-0x31430, `uboot-recovery.md` section 7 |

### 1.2 Load, decode, display [V unless marked]

1. `disconfig` (0x68c64), only if the logo flag (0xc2470) is 1 (it is: the logo shows):
   `0x6bf58` finds partition `bootlogo`, reads `bootlogo_size`, runs
   `nand read 0xE000000 0x75a0000 <size>` and requires `FF D8` at 0x0E000000. Otherwise it tries
   `fatload mmc 0..2 0xE000000 bootlogo` (no SD slot is used on this unit [I]); on failure no
   logo is shown and the boot goes on.
2. `0x69b00(&w, &h, src 0x0E000000, dst 0x0BE00000)`: the **ARK hardware JPEG decoder at
   0xE0200000** (interrupt 10, handler 0x69970), not the Hantro block the cold-boot contract
   guessed: source address at +0x5C, output Y plane at +0x24 = 0x0BE00000, CbCr plane at +0x28 =
   0x0C000000 (dst + 2 MiB), start at +0x00. Then it **polls a done flag at most 100,000 times**
   (0x69bcc-0x69bf0) and takes width and height from the handler (status bit 0: `+0x04 >> 16`,
   `+0x0C >> 16`). Error bits print `Jpeg Decode error!` / `Jpeg error int!`; the flag stays 0.
   On a timeout or an error the size stays 0 (bss) and an empty window is shown [I].
3. Display: OSD2 (layer 1): format 0x12 (`0x6d12c`: low nibble 2 = YUV, bit 16 set), size
   `w | h << 12` at LCDC +0x8C, address +0x94 = 0x0BE00000 (`0x6d564`), position +0x90 =
   `((W - w) / 2, (H - h) / 2)` (`0x6cf9c`); **unscaled and centred**. W and H come from the
   screen table entry, which arkdata sets to `ScreenType=2 Width=1280 Height=480 interlace=0`
   [V arkdata; the parse into the table is I]: the stock 400x240 logo sits at (440, 120).
   OSD1 (ARGB, 0x0B400000, zeroed) is the black around it.
4. `bootanimation` is erased on this unit: `Not found boot animation file addr.`; nothing else
   is drawn until Linux.

So a usable logo is: **baseline JPEG, 4:2:0, at most the panel, centred unscaled, read with
exactly `bootlogo_size` bytes**. Because the decode is polled for a bounded time whose length
in real time is unknown [U], `make-bootlogo.py` keeps **the stock logo's 400x240 pixels** as the
limit (the proven case) and refuses more unless `--allow-large`; width and height must be
multiples of 16 (one 4:2:0 MCU), the file at most 64 KiB (partition 512 KiB). Colour: the stock
logo is grey, so how OSD2's YUV path renders the orange accent (arkdata `osd2Saturation=64`,
the LCDC's Y2R range) is **not seen** [U].

The 2026-12-02/06 rehearsals wrote the stock JPEG plus erased padding (16 KiB,
`bootlogo_size=0x4000`): U-Boot read 16 KiB and the hardware decoder stopped at EOI; the boots
went on normally [V `uboot-recovery.md`]. Whether the logo looked the same then was not
recorded [U]; the content was byte-identical, so nothing visible could change [I].

### 1.3 Tool: `branding/make-bootlogo.py` [V, tests here]

Standard library only. `encode` writes exactly the stock structure: SOI, JFIF APP0, 2 DQT
(IJG quality 92), SOF0 4:2:0, the 4 Annex K DHT (byte-identical to the stock file's), one SOS,
EOI; nothing else. `decode` is a baseline decoder (also takes the 512 KiB partition dump and
cuts at EOI). `check` applies the gates, decodes, compares with a source PNG (PSNR) and with the
stock structure. `extract-stock` cuts the stock JPEG from a dump and checks its pinned SHA-256
(`3220d3cc…`, 15,155 bytes).

- The OpenP2000 logo `branding/bootlogo.jpg`: 400x240, 9,921 bytes, SHA-256 `c037df81…`; round trip
  41.5 dB against `bootlogo.png`; structure "same as stock" in every field (DQT count, DHT
  tables, no DRI, sampling, SOF0, scan, pixels <= stock).
- The decoder agrees with libjpeg-turbo 3.1.3 `djpeg -nosmooth`: 60.0 dB on the stock logo,
  60.5 dB on ours (scratch check; the decoded stock picture stayed in scratch).

### 1.4 Stick modes (`install/make-stick.sh`) [V on a disk image]

- `logo VOL [file]`: `bootlogo` (default `branding/bootlogo.jpg`) + `update` = `bootlogo\r\n`
  (10 bytes, SHA-256 `736e934e…`, the same as the rehearsal's). Gates: FF D8, at most 512 KiB,
  `make-bootlogo.py check`, no runtime files, existing `update` selecting any other token
  refused without `--force`, files named for other tokens refused without `--force`, the
  internal/removable/virtual gates as for the kernel modes.
- `logo-stock VOL dump`: the vendor logo from the mtd8 dump (or the cut JPEG), pinned SHA-256;
  the vendor package carries no `bootlogo`, and the vendor's brand does not go into this repo.
  Restores mtd8 and `bootlogo_size=0x3b33`.
- Nothing renames a `bootlogo` update: every cold start with the stick rewrites mtd8 (512 KiB
  scrub + write). Remove the stick (or `update`) after the first start; `fw_printenv
  bootlogo_size` = the file size is the proof of the write (0x26c1 for ours).

## 2. Early boot: the options and the choice

What a normal boot showed until now [V `research/cold-boot-contract.md` section 4, kernel log of
2026-12-06]: U-Boot's logo, then at about 0.11 s after the kernel starts the cold-boot fixups
switch the display to OSD1 (green stripe), fbcon replays and prints the log from 0.19 s, init's
banners and heartbeats follow, and the UI covers it at 5.3 s (NAND root).

| Option | Boot-time cost | Errors visible? | Verdict |
| --- | --- | --- | --- |
| A. Keep U-Boot's OSD2 logo up and keep fbcon off the screen (deferred takeover, `loglevel`/`vt.global_cursor_default`) | 0 | **No for panics**: deferred takeover runs from a workqueue, which never runs after `panic()` (`fbcon.c` 3379-3391); needs its own panic path anyway; and the picture is whatever mtd8 holds (the vendor logo until the logo flash) | rejected |
| B. Draw from init (raw picture in the initramfs) | none at the kernel, but the picture comes only at init (~2.8-3.1 s): black or text before it; fbcon must also be kept off | only what init prints | rejected |
| **C. The kernel draws the picture at the cold-boot fixups (~0.1 s), the console runs hidden on the other half of the vendor buffer, one register write shows it** | picture: 2.4 MB of framebuffer writes once (estimate 5-20 ms [I]; the kernel logs the time, `splash: ... drawn in N us`); device tree +9,404 bytes; the console's own cost unchanged (fbcon at loglevel 8 is about 0.2 ms a line from the 2026-12-06 timestamps [I]) | yes: on request, panic, deadline, LCD failure | **chosen** |

`loglevel`, `fbcon=` and the forced command line are **unchanged**: the console draws exactly
as before, so `p2000-diag.on` shows the same screen, history included.

### 2.1 How C works [V code and tests; not run on the unit]

Kernel (`src/ark1668-coldboot.c`, install device trees only; the spike and perf builds do not
use the file or the tree):

- `/coldboot` gains `p2000,splash = <0x0b400000 1280 480 5120>`,
  `p2000,splash-image = /incbin/("openp2000-splash.oms")` (`branding/splash.oms`, copied by
  `install/inner.sh`), `p2000,splash-console = <0x0b658000 0xe0500080>`,
  `p2000,splash-timeout-ms = <60000>`; the green stripe is gone.
- The simple framebuffer (console) moves to the second half of the vendor buffer, 0x0B658000
  (the spike's own first node; the node at 0x0B400000 is deleted instead).
- Before the register blocks: OMS1 checked, then decoded into 0x0B400000 (`ioremap_wc`, kept).
  The lcdc block then points OSD1 there and turns OSD2 off, as before: U-Boot's logo is replaced
  by the splash directly.
- After the blocks: the flip is armed. State `splash`; `console` = OSD1's address register
  (LCDC +0x080) written with 0x0B658000, from any context:
  - `echo console > /sys/module/coldboot/parameters/splash` (init, below);
  - a panic notifier (`oops=panic`: every oops); if simplefb has not bound yet (fbcon never
    drew), a red band is painted along the bottom of the splash instead;
  - a 60 s timer, cancelled when the LCD driver binds;
  - the LCD driver failing to probe (`BUS_NOTIFY_DRIVER_NOT_BOUND`).
- `BUS_NOTIFY_BIND_DRIVER` for `arkmicro,ark1668-lcdc` releases the display (`off`): nothing
  here writes a display register again. `redraw` paints the picture into 0x0B400000 again: the
  LCD driver's first page, which its probe keeps (the 6.12 driver zeroes only the pages after
  the first, `ark1668_lcdfb.c:1284` in the build tree [V]; this zeroes the hidden console's
  page), but which fbcon blanks when it takes the new framebuffer over [I, `fbcon.c`
  `do_fb_registered`/`do_fbcon_takeover`: a sysfs unbind does not stop that take-over].
- Picture invalid or not drawn: the console is shown at once (today's behaviour).
- Dry run (`p2000,dry-run`): picture drawn, flip not armed (it writes a register).

Init (`install/init.patch`, both variants through `init-nand.patch`): `splash_console` shows the
console when `p2000-diag.on` is found at the stick mount, when the autostart is off
(`p2000-autostart.off`), and when there is still no root at the third heartbeat (~18 s, beyond
the NAND init's longest stick wait of 15 s) or when init goes quiet without one.

Autostart (`install/p2000-autostart`, also in the NAND autostart): with the state `splash` and
`CP_UI=1`, the shared "lcd" step becomes: `dmesg -n 1`, the console's screen cleared and the
cursor hidden (fbcon redraws that screen on the LCD's framebuffer when the driver registers),
the LCD driver started, fbcon unbound at once, the "prep" mark set so `carplay-outer.sh prep`
does not clear fb0 again, then `redraw`; the UI's first frame replaces the picture. Status
lines are unchanged (details in `/var/log/p2000-autostart.log`). `ui failed` after a redraw
rebinds fbcon and prints a line; `lcd failed` asks for the console. With the console showing
(diagnostics) the step is exactly as before.

### 2.2 What a normal boot should show [I, to be seen]

1. U-Boot's logo (the vendor's until the logo flash; then the OpenP2000 mark, same place).
2. ~0.1 s into the kernel (after the XZ decompression): the splash; with the OpenP2000 logo in mtd8
   only the "based on LIVI" line appears, which marks the kernel taking over.
3. ~5 s: a short black blink when the LCD driver registers (fbcon blanks its first page, then
   unbind and redraw: tens of ms [I]), the splash again, then the UI's first frame. Keeping
   fbcon off the new framebuffer altogether (no blink) would need the console's take-over
   suppressed (e.g. the VT in graphics mode); not done.

With `p2000-diag.on`: splash until the stick mounts (~0.5-3 s after init), then the console
with its full history, as before. Kernel panic: the console with the panic text (or the red
band before 0.19 s). Hang with no panic: the console after 60 s.

## 3. Artifacts and tests

Branding (`kernel-boot/k612/branding/`, README there with every licence): three proposals
(`wordmark`, `ring`, `stacked`), previews of what U-Boot and the kernel show for each; the build
uses `ring` until the user chooses. `splash.oms` 9,404 bytes (SHA-256 `ffc16e37…`), `bootlogo.jpg`
9,921 bytes (`c037df81…`). `make-brand.py check` re-renders all from the SVG masters and compares
byte for byte (CHECK PASSED).

Install build (`install/ARTIFACTS.md`): all four zImages changed (device tree +9,404 bytes,
kernel code); kernel ids, module images, the kmod tar and therefore `rootfs.img` are unchanged.
**The root image does not change.** Two full rounds gave identical hashes; verify VERIFIED for
both variants (new checks: one simple framebuffer at 0x0B658000, the splash properties and
image bytes equal to `branding/splash.oms`, OSD1 pointed at the splash, no stripe, the splash
symbols, `make-brand.py check`, `make-bootlogo.py check`; `coldboot.c` W=1 clean).

Tests added (all pass): `install/autostart-test.sh` 6 splash cases (sequence quiet, start,
unbind, redraw, prep without clear, UI; console showing; no splash; `CP_UI=0`; UI failure brings
fbcon back; LCD failure asks for the console); `install/init-test.sh` 5 (no console request on a
normal boot; `p2000-diag.on` before the root; no root from the third heartbeat only; a stick
without a root; autostart off); `install/nand-test.sh` 1 (NAND root boot never asks). A host
build of the kernel's OMS1 decoder (scratch) reproduced `make-brand.py`'s decode of
`splash.oms` pixel for pixel and refused truncated data, an extra run, a wrong width, a zero run,
a bad magic, too many colours, an out-of-range index. `make-stick.sh` logo modes: 21 cases on a
64 MB FAT32 MBR disk image (section 1.4; image deleted).

## 4. Not verified on the unit

- How long the splash takes to draw and to redraw; that OSD1 shows it after the lcdc block as
  it showed the stripe [I: same buffer, same register].
- That the LCD driver's fb0 scans 0x0B400000 at 1280x480x32, stride 5120, so the redraw is
  visible until the UI's first frame [I: driver source, `prep`'s 5120x480 clear of fb0].
- The flip itself (OSD1 address write to the console buffer) [I: one register, same format and
  geometry as the stripe/console buffer]; the panic notifier and the red band.
- fbcon's behaviour across the unbind before `prep` [I: `fbcon.c` 2838-2900, 3050-3094].
- The OpenP2000 JPEG through U-Boot's hardware decoder and OSD2: decode time vs the 100,000-round
  poll (same pixel count and less entropy data than the stock logo [I]), the orange's colour.
- Position: (440, 120) relies on arkdata's 1280x480 reaching U-Boot's screen table [I].

## 5. For the user to decide

1. The design: `wordmark`, `ring` (current build) or `stacked` (`branding/previews/`), and the
   licence of the mark (proposed: GPL-3.0-or-later like OpenP2000's other artwork).
2. Flashing the logo: `make-stick.sh logo VOL` writes `bootlogo` + `update`; one cold start
   writes mtd8 (no upgrade screen for a small file); take the stick out afterwards. The way back
   is `logo-stock VOL .local/nand-612-20261125/mtd8.a.bin`.
3. The kernel: `zImage-install-nand-mcutx` with `update` = `kernel` (kernel-only flash; mtd6
   stays).
