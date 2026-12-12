# Testers wanted

OpenP2000 is one unit's worth of evidence. It needs more, and you are
welcome here. I am looking in particular for:

- owners of a P2000 unit for another platform: BMW CCC or NBT, Audi MMI,
  Mercedes-Benz NTG, Porsche PCM, Jaguar or Land Rover
  ([COMPATIBILITY.md](COMPATIBILITY.md));
- owners of units in cars with a touchscreen;
- owners of a CIC unit with another MCU firmware version or hardware
  revision, in particular the older blue P2000 (never a P3000: see
  [Which unit you have](COMPATIBILITY.md#which-unit-you-have));
- anyone with a spare unit that can sit on a bench and be flashed often.

## Before you start

Testing means flashing experimental software onto your own unit. It can
leave the unit unusable, and nobody here can repair it for you. Read
[STATUS.md](STATUS.md#known-gaps-and-risks) and [SAFETY.md](SAFETY.md)
first, and get the vendor's update package for your unit before you start.
**Prepare and test the recovery stick first**, as [RECOVERY.md](RECOVERY.md)
describes, before you install anything.

## A useful test report

- the car, the head unit platform, and left- or right-hand drive;
- the unit's model, the colour of its case, and the MCU version it reports;
- knob or touchscreen, and whether the DSP option is fitted, if you know;
- which commit you built and how you installed it;
- what worked, what failed, and what you saw on the screen, step by step;
- logs if you have them.

Failures count as much as successes. A report from a unit that is still on
the original firmware helps too: the versions it shows tell me what to
expect. Leave out serial numbers, MAC addresses, Wi-Fi names and
passphrases.

## Contributions

Issues, patches, test reports and documentation are welcome. To get in
touch, open an issue in this repository.
[CONTRIBUTING.md](../CONTRIBUTING.md) has the few rules that matter: say
what was tested, send no vendor software, and send no secrets or unit
identifiers.
