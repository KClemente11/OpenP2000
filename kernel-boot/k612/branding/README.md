# OpenP2000 boot branding

This directory holds OpenP2000's own boot pictures and the tools that make them. They are the
project's artwork; no vendor picture is included.

The picture the unit shows from power-on until the OpenP2000 UI draws its first frame: U-Boot's
boot logo (the `bootlogo` partition, mtd8) and the kernel's boot splash (drawn by
`src/ark1668-coldboot.c` from the install device tree). How both work, what they cost and
what is not yet seen on the unit: `../research/boot-branding.md`.

**Design status: three proposals, none approved.** The wordmark reads "OpenP2000" since the
rename (2026-12-08; it read "OpenMMI" before, `make-brand.py` `WORD1`/`WORD2`); the sizes were
reduced so that the longer word fits the 400 px tile (`ring`: 353 px wide). The build uses `ring` (the `DEFAULT` in
`make-brand.py`) until the user picks one. Changing it: set `DEFAULT`, run
`python3 -I make-brand.py render`, rebuild the install kernels, and (for U-Boot's logo) write a
new logo stick.

The default picture of CarPlay's button back to the car (2026-12-16, `carplay-icon-*.png`) is the
`ring` variant's ring alone, so it is a proposal too, not an approved design; picking another
variant does not change it (`carplay_icon` in `make-brand.py` always draws the ring). The owner can
replace it on the unit from the web interface (`../research/carplay-hand-and-button-20261216.md`).

| Variant | U-Boot (400x240 window, centred) | Kernel splash (1280x480) |
| --- | --- | --- |
| `wordmark`: "Open" light + "P2000" medium, an orange bar under "P2000" | `previews/uboot-wordmark.png` | `previews/splash-wordmark.png` |
| `ring` (default): an open orange ring with a light dot in its gap, then the wordmark | `previews/uboot-ring.png` | `previews/splash-ring.png` |
| `stacked`: the ring above a smaller wordmark | `previews/uboot-stacked.png` | `previews/splash-stacked.png` |

The kernel splash is U-Boot's picture at the same place plus one quiet line at the bottom,
"based on LIVI": the credit LIVI's NOTICE asks for, and the visible sign that the kernel has
taken over from U-Boot (with the OpenP2000 logo in mtd8 the switch is otherwise invisible).
Colours are the UI's dark theme (`theme.slint`): text `#f3f1ed`, secondary text (84 %) for
"Open", primary `#ed6628` for the accent; the background is black, as U-Boot leaves the panel
around its logo window (the UI's own background `#050506` is indistinguishable on the panel).
The ring is our own shape; nothing imitates BMW's, Apple's or any other brand's marks.

## Files

| File | What | Made by |
| --- | --- | --- |
| `src/openp2000-{wordmark,ring,stacked}.svg` | the vector masters: the mark in the 400x240 tile, glyphs as outlines (no font needed) | `make-brand.py outlines --fonts DIR` |
| `src/credit.svg` | the credit line, 1280x480 panel coordinates | same |
| `previews/splash-*.png`, `previews/uboot-*.png` | what the kernel and U-Boot show, per variant | `make-brand.py render` |
| `bootlogo.png` | the selected variant's 400x240 tile | same |
| `bootlogo.jpg` | the same in the exact JPEG form U-Boot decodes (10,611 bytes) | same (`make-bootlogo.py`'s encoder) |
| `splash.oms` | the selected kernel splash, OMS1 (9,255 bytes; the install build includes it in the device tree) | same |
| `carplay-icon-{120,180,256}.png` | the default picture of CarPlay's button back to the car: the `ring` variant's ring and dot alone, on a dark square (RGBA, every pixel opaque; the phone rounds the corners). The LIVI fork carries the same bytes as `livi-core-proto/res/icon-*.b64` (patch 0016) | `make-brand.py carplay-icons` (and `render`) |
| `make-brand.py` | outlines from the Roboto TTFs, SVG masters, an anti-aliased rasteriser, PNG and OMS1 writer and reader, `check` | - |
| `make-bootlogo.py` | PNG to U-Boot's JPEG form and back, the gates, the comparison with the stock logo | - |

Both tools use the Python standard library only (no Pillow, Cairo or libjpeg), so the output
is the same on any machine; `python3 -I make-brand.py check` re-renders everything into a
scratch directory and compares it byte for byte with the committed files (`install/verify.sh`
runs it, and `make-bootlogo.py check` on `bootlogo.jpg`).

```sh
python3 -I make-brand.py render                      # previews, bootlogo.png/.jpg, splash.oms
python3 -I make-brand.py check                       # byte-for-byte against the committed files
python3 -I make-bootlogo.py encode my.png my.jpg     # any 400x240 (or smaller, x16) picture
python3 -I make-bootlogo.py check my.jpg --png my.png --stock <mtd8 dump>
python3 -I make-bootlogo.py decode <mtd8 dump> /tmp/stock.png   # the stock logo, scratch only
sh ../install/make-stick.sh logo <volume> [my.jpg]   # U-Boot updater stick: bootlogo + update
```

The vendor's own logo is not in this repository (it is the vendor's brand); `logo-stock` reads
it from a dump of mtd8 and checks its pinned SHA-256.

## Licences

| Element | Licence |
| --- | --- |
| The designs (the ring, layouts, colours chosen, the three variants) and every file in this directory made from them | OpenP2000's own artwork, Copyright (C) 2026 Yoni Gozman: `GPL-2.0-only OR GPL-3.0-or-later`, at the recipient's choice. GPL-3.0-or-later is the licence of OpenP2000's other original artwork (the LIVI fork's NOTICE); GPL-2.0-only is offered as well because the install build embeds `splash.oms` in the device tree of the GPL-2.0 kernel image. The SVG masters carry the SPDX expression (`make-brand.py` writes it). See `LICENSING.md` at the top of the repository. |
| Glyph outlines in the SVG masters and the rendered pictures | Roboto (version 3.015; name table: "Copyright 2011 The Roboto Project Authors (https://github.com/googlefonts/roboto-classic)", licence URL https://openfontlicense.org), SIL Open Font License 1.1, from the LIVI fork's `native/crates/livi-ui/ui/fonts/Roboto-{300,400,500}.ttf` (SHA-256 `92c7866e…`, `b88bfc35…`, `01435ecd…`; OS/2 fsType 0, installable embedding). The OFL allows using the font in pictures and documents and converting glyphs to outlines; no font file is redistributed here. Roboto has no Reserved Font Name. |
| Colours | the values of the UI's `theme.slint` (LIVI fork, GPL-3.0-or-later, SPDX header there); colours themselves are not copyrightable. |
| "based on LIVI" | LIVI's name, used as its NOTICE asks: OpenP2000 is based on LIVI by Lasse Heitgres (https://github.com/f-io/LIVI). |
| `make-brand.py`, `make-bootlogo.py` | this repository's tools, GPL-3.0-or-later (their SPDX lines). The JPEG tables in `make-bootlogo.py` are the example tables of ITU-T T.81 Annex K. |
