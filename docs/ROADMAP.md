# Roadmap

No dates and no promises. Roughly in order:

## Next

- Fix echo cancellation at the Low profile and remove the Call quality page;
  wire the media page buttons, make every About row reachable, and give every
  page but the main menu a back chevron.
- Confirm on the car: per-unit Wi-Fi passphrase.
- Faster start-up: clearly under the original firmware's 30 s to the first
  CarPlay picture.
- Make the Wi-Fi access point come up reliably after every cold start.

## After that

- Boot logo: flash OpenP2000's own logo so the unit shows it from power-on.
- Over-the-air updates with signed packages, first run on a unit.
- A wider Wi-Fi channel (802.11ac, 80 MHz) and a Wi-Fi country setting that
  is not fixed at build time.
- Run the full recovery of the original system on a unit.
- A reproducible root build: Debian packages pinned to a snapshot, base
  images pinned by digest ([SOURCE.md](../SOURCE.md) lists the gaps).
- Publish the UI fork as a source repository, next to the patch series kept
  here.

## Later

- Other vehicle platforms, as testers come forward.
- Touch input.
- Wired CarPlay.
- Android Auto.
- Explore CarPlay Ultra. The phone offers it when it connects to the unit,
  but OpenP2000 runs standard CarPlay today. The useful part on a
  single-screen unit would be car information such as speed and fuel, if
  CarPlay can show it there; climate control is possible in principle but
  low value. Not started.
- Idea only: a Buildroot-based root file system in place of the Debian-based
  one.
