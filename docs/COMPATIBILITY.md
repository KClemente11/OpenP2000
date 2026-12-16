# Compatibility

## Which unit you have

Check this first. The units look alike and are sold under similar names,
but they are not the same hardware. **The colour of the unit's case** is the
quickest way to tell them apart.

| Case | Unit | OpenP2000 status |
| --- | --- | --- |
| **Grey** plastic | P2000, the latest revision: built-in DSP and a connection for the car's own (OEM) microphone. Sold by Mr12Volt, among others. | **Tested.** The only unit OpenP2000 has run on, in one right-hand-drive BMW with CIC. |
| **Blue** plastic | P2000, the revision before the grey one: built-in DSP, but no connection for the car's own microphone (it uses the supplied external microphone) | **Untested.** It has the same DSP and takes the same vendor updates as the grey unit, so it will probably work, but nobody has tried it. Calls use the external microphone, so the call audio path differs from the tested unit. |
| **Black** plastic, or **blue metal** | P2000, early revisions (as owners describe the order: blue metal, black plastic, blue plastic, grey plastic) | **Untested and unknown.** I have no information on whether these take the same updates. |
| **Green** | **P3000**, the successor | **Do not install.** Different hardware. OpenP2000 is built for the P2000 only; installing it on a P3000 would very likely leave the unit unable to start. |

If you are not sure which unit you have, **do not install**. Ask in an
issue first, with a photo of the case and the model name on its label (leave
out the serial number).

OpenP2000 has no connection to Mr12Volt, to any other seller or to the maker
of the unit; the names only identify the unit. None of them supports
OpenP2000.

## Car platforms

**BMW CIC only at the moment.** The vendor sells the same P2000 family for
several car platforms. The table lists every platform for which the vendor
publishes an MCU firmware package, with what I know about it.

| Platform | Vendor MCU package label | OpenP2000 status | Notes |
| --- | --- | --- | --- |
| BMW CIC | `LP2021_bmwCIC` | **Tested: my right-hand-drive BMW with CIC** | MCU firmware v3.8. iDrive knob, no touchscreen, 1280x480. The only platform OpenP2000 has run on. |
| BMW CCC | `LP2020_bmwCCC` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; key codes, CAN messages and screen timing not examined. |
| BMW NBT | `LP2022_bmwNBT` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; key codes, CAN messages and screen timing not examined. |
| Audi MMI 3G | `LP2012_MMI3G` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; not examined. |
| Audi MMI 2G High | `LP2010_MMI2G` | Untested — testers wanted | The vendor's configuration sets a different screen aspect ratio (`ScreenRatio=1`), so the picture geometry probably differs. Own MCU firmware; not examined. |
| Mercedes-Benz NTG 3.0 | `LP2030_NTG30` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; not examined. |
| Mercedes-Benz NTG 3.5 | `LP2031_NTG35` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; not examined. |
| Mercedes-Benz NTG 4.5 | `LP2032_NTG45` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; not examined. |
| Porsche PCM 3.0 and 3.1 | `LP2050_PCM3x` | Untested — testers wanted | The vendor's configuration switches on touch for Android Auto (`AndroidAutoUseTS=1`), which suggests touchscreen input. OpenP2000's touch input is untested. Own MCU firmware; not examined. |
| "XF" (vendor label). The vendor's system package for this group names Jaguar XF150 and XF250, Land Rover Discovery 4 and Range Rover. | `LP2060_XF` | Untested — testers wanted | Shares the vendor's configuration with the Porsche group, including the touch setting. The match between this MCU package and those cars is by file name only. Own MCU firmware; not examined. |

How to read this table:

- **The platform names are the vendor's.** They come from the vendor's
  package names. I have not checked which cars or model years each one
  covers.
- **What is shared, as far as I know.** The vendor ships one system image
  for all of these platforms. I compared its three vehicle-group packages:
  they differ in one configuration file only, and the boot loaders, kernel
  and root file system are identical. That suggests one SoC board for the
  whole family. It is evidence from the vendor's files, not from hardware:
  I have opened and run one unit.
- **What differs.** Each platform has its own MCU firmware, which speaks to
  that car's buses. OpenP2000 talks to the MCU over the serial protocol I
  mapped on the CIC firmware. Key codes, knob or touch input, reverse and
  parking sensor messages, screen timing and resolution may all differ on
  another platform. None of it has been examined.
- **Nothing but CIC is tested.** On any other platform, expect the first
  boot to need work, and read [STATUS.md](STATUS.md#known-gaps-and-risks)
  and [SAFETY.md](SAFETY.md) first.
- **Other variables on a CIC car.** Another MCU firmware version (the vendor
  has published CIC versions from v1.5 to v3.8), a unit without the DSP
  option and another hardware revision are also untested.
- **Wi-Fi country.** Without a country chosen the access point runs on
  2.4 GHz channel 6, allowed in a car in every market checked. The owner
  chooses the country in the web interface: Australia, New Zealand and the
  United States get 5 GHz channel 36, every other country stays on 2.4 GHz
  (in Canada 5 GHz is not allowed in an aftermarket unit in a car; in the
  EU only at 40 mW, which the unit's Wi-Fi driver cannot hold). Built, not
  yet confirmed on the car; only Australia on 5 GHz channel 36 has run on a
  car, with release 0.3.0's fixed setting
  ([SAFETY.md](SAFETY.md#radio)).
- **Left-hand drive** is a CarPlay layout setting, not a different system,
  and is expected to work. Only right-hand drive has run on a car so far.

If you have one of these units, see [TESTERS.md](TESTERS.md).
