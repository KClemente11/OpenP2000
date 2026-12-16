# Legal notices

This page collects the notices that are spread over the other pages. It is
written in plain words on purpose. It is not legal advice, and laws differ
from place to place.

## No warranty

OpenP2000 is experimental software that I publish free of charge, as a
hobby, for people who want to study it, change it or try it on their own
unit.

- It comes **as is**, with **no warranty of any kind**: no promise that it
  works, that it is fit for any purpose, that it is free of faults, or that
  it suits your unit or your car.
- There is no promise of support, of fixes or of further releases.
- As far as the law allows, I and the other contributors accept **no
  liability** for damage or loss that comes from installing or using it. That
  includes a unit that no longer starts, lost settings, and anything that
  happens in or to the car.

The licences say this in full, and they are the terms that apply: sections
15 to 17 of the GPL version 3 in [LICENSE](../LICENSE), and sections 11 and
12 of the GPL version 2 for the kernel parts ([LICENSING.md](../LICENSING.md)).

Some laws give people rights that no notice can take away. Nothing here is
meant to limit such rights.

## Your decision, your responsibility

Nobody needs OpenP2000. If you install it, you do so by your own choice,
knowing what [SAFETY.md](SAFETY.md) and
[STATUS.md](STATUS.md#known-gaps-and-risks) say:

- it has run on one unit in one car, and unless a release's notes say
  otherwise, the exact release image has not been run on a car;
- installing can leave the unit unable to start, and I cannot repair it;
- going back to the original system needs the vendor's update package, which
  you have to get yourself;
- expect that the seller and the vendor will not support a unit that runs
  it.

In the car, you are responsible for:

- **Driving.** Keep your attention on the road. Follow the rules where you
  drive on screens and phones. The reverse view, its guide lines and the
  parking sensor display are aids only and can be wrong, late or missing.
- **Radio.** The unit transmits on Wi-Fi and Bluetooth. Without a country
  chosen it uses 2.4 GHz Wi-Fi only. You choose the Wi-Fi country in the web
  interface; choosing the one where the car is driven, and checking that
  its setting is allowed there, is your responsibility
  ([SAFETY.md](SAFETY.md#radio)).
- **Your car.** Whether a change to in-car electronics matters for your
  insurance, a warranty or an inspection depends on where you live. Ask if
  you are unsure.

## Independent project, names and trademarks

OpenP2000 is my own project. It is not affiliated with, sponsored by or
endorsed by BMW, Apple, Google, the maker of the unit, Mr12Volt or any other
seller, ArkMicro, or the LIVI project.

Their names appear only to say what the software runs on and works with.
"P2000" is the vendor's model name for the hardware. "OpenP2000" means an
open system for that hardware; it is not a product of the unit's maker.

BMW and iDrive are trademarks of BMW AG. Apple, CarPlay, iPhone and Siri are
trademarks of Apple Inc., registered in the U.S. and other countries and
regions. Android Auto is a trademark of Google LLC. Other names belong to
their owners.

OpenP2000 works with CarPlay. It is not certified by Apple and is not part
of any Apple programme.

The user interface is based on LIVI by Lasse Heitgres
(https://github.com/f-io/LIVI). That is a credit, not an endorsement by
LIVI.

## How the original system was studied

OpenP2000 has to work with parts of the unit that it does not replace: the
boot loaders, the updater and the MCU firmware. To make that possible I
studied the original system on my own unit: I observed what it does,
recorded the serial messages between it and the MCU, and analysed its
programs where observation was not enough. The purpose was interoperability:
an independent system that works with the same hardware.

- The repository and the images contain none of the head unit vendor's
  software. The system still boots through the unit's original boot loaders,
  installs through the original updater and talks to the original MCU
  firmware, none of which is in an image, and some kernel drivers are ports
  of the chip maker's GPL source. The values taken from the original system
  are listed in [kernel-boot/PROVENANCE.md](../kernel-boot/PROVENANCE.md).
- [docs/vendor-system/](vendor-system/README.md) describes the original
  system in my own words: behaviour, protocol facts and frame layouts, with
  names and short strings quoted where needed. It holds no vendor programs
  and no decompiler dumps.
- The project does not distribute the vendor's update package. You need
  your own copy to go back.

If you own rights in something here and think it should not be here, open
an issue in the repository and I will look at it promptly.

## Privacy

I collect nothing. OpenP2000 has no account, no server and nothing that
reports to me. What the unit itself stores, and what passes through it, is
described in [SAFETY.md](SAFETY.md#security-and-privacy).

If you open an issue or send a report, what you write is public on GitHub.
Leave out serial numbers, MAC addresses, Wi-Fi names and passphrases.

## Money

OpenP2000 is free. I do not sell it, and I do not sell units, installation
or support. If I ever accept donations, they will be gifts towards the
project's costs. A donation buys no product, no support, no priority and no
warranty, and it changes nothing on this page.
