# Wi-Fi country: 2.4 GHz by default, the owner's country for the next start (2026-12-12)

Status: **built, not yet confirmed on the car.** Offline tests only. Only
release 0.3.0's fixed setting (kernel parameter `cfg80211.ieee80211_regdom=AU`,
5 GHz channel 36) has run on a car. Not legal advice; the table below is a
summary of what I found, with its sources.

## 1. What changed

| | Before (0.3.0) | Now |
| --- | --- | --- |
| Kernel domain at boot | `AU` (command line, forced) | `00`, worldwide (no hint at boot) |
| Access point without a choice | 5 GHz channel 36 | 2.4 GHz channel 6, 20 MHz, no `country_code` |
| Owner's country | none (a build setting) | web interface, Wi-Fi page; kept in the state partition |
| Applied by | the kernel parameter | hostapd `country_code=` + `ieee80211d=1`, before the access point starts |
| Takes effect | at build time | at the next start |

The files:

- `install/wifi-country.tab`: the in-car table, one row per country, with
  its source. Copied into the NAND initramfs as `/lib/p2000/wifi-country.tab`
  (`install/inner.sh`).
- `install/flash-carry.sh`: `fc_country` (reads the setting), `fc_row` (one
  checked row), `fc_ap_band` (the hostapd lines), `fc_ap_apply` (rewrites the
  band keys of `/carry/hostapd.conf` for every source of the carry: kboot, a
  stick's `p2000-carry.cpio`, the flash carry; writes `/run/p2000-ap.info`).
  `carry_start` calls `fc_ap_apply` right before `net_up`.
- `install/nand-root.sh`: `var/lib/openp2000/wifi-country.conf` added to
  `NAND_STATE_COPY`, the existing list of root files that `p2000-state`
  copies into the root at boot and syncs back to the state partition. No new
  partition or path is written: the state partition is the one OpenP2000
  already writes.
- `webui/src/wifi.c`: `GET/POST /api/wifi-country`; `webui/ui/index.html`:
  the Wi-Fi tab.
- Kernel command line `cfg80211.ieee80211_regdom=00` in
  `install/config.fragment`, `install/nand.fragment`,
  `ark1668-p2000-install.dts` and `install/verify.sh` (which checks that the
  DTB's bootargs equal the forced command line). `zImage-spike` (BASE) has
  no regulatory parameter and is unchanged.

## 2. How the country is set: hostapd, not `iw`, not the command line

Three ways reach cfg80211's regulatory code:

- **Kernel parameter.** `regulatory_init_db()` (net/wireless/reg.c:4340 in
  6.12.118) turns `cfg80211.ieee80211_regdom` into
  `regulatory_hint_user(..., NL80211_USER_REG_HINT_USER)` unless it is `00`.
  The command line is `CONFIG_CMDLINE_FORCE`: per-unit values would need the
  U-Boot environment, which OpenP2000 never writes. Not usable per owner.
- **`iw reg set`.** There is no `iw` in the initramfs or the root (the root's
  package list has no `iw`). Adding one would add a binary for a single call.
- **hostapd `country_code=`.** hostapd 2.10 (`src/ap/hostapd.c`, setup of
  the interface, lines 1602-1620) sends `NL80211_CMD_REQ_SET_REG` with the
  code and waits up to 5 s for the channel list update before it configures
  the channel. The kernel side, `nl80211_req_set_reg()` (nl80211.c:8272),
  ends in `regulatory_hint_user(data, NL80211_USER_REG_HINT_USER)`
  (nl80211.c:8301): **the same call as the kernel parameter.** The car has
  shown that a user hint works on this unit: release 0.3.0's `AU` parameter
  is what opened channel 36 (`rtw88` accepts user hints because the chip's
  EFUSE says worldwide: `rtw88/regd.c`, states WORLDWIDE → SETTING; a
  programmed EFUSE would ignore them).

So hostapd sets the country itself, in the same process that starts the
access point, and the kernel starts in `00`. Under `00` every 5 GHz channel
is NO-IR (wireless-regdb 2026.09.03), so the radio cannot start an access
point on 5 GHz before a country is set: a failure fails safe (no access
point, not an access point on the wrong band).

hostapd does not reset the country when it stops; `wifi-watch.sh` restarts
it from the same `/carry/hostapd.conf`, so the domain stays consistent.

## 3. Transmit power: rtw88 does not honour a limit

The EU rule for 5150-5250 MHz inside a road vehicle is 40 mW (16 dBm) EIRP.
I checked whether OpenP2000 could hold that with the driver it has (Linux
6.12.118, `drivers/net/wireless/realtek/rtw88`):

- `rtw_ops_config()` (mac80211.c:74) handles `IEEE80211_CONF_CHANGE_IDLE`
  and `IEEE80211_CONF_CHANGE_CHANNEL` only. `IEEE80211_CONF_CHANGE_POWER`
  and `hw->conf.power_level` are ignored.
- Nothing in rtw88 reads `power_level`, `bss_conf.txpower`, a channel's
  `max_power` or `max_reg_power`. (`rtw_phy_set_tx_power_level()` is the
  driver's own function, fed by its own tables.)
- The power is the EFUSE calibration plus Realtek's limit tables per
  Realtek domain (`rtw8821c_table.c`, `rtw8821c_txpwr_lmt_type0[]` at line
  6013, in 0.5 dB steps). The country code only picks the domain (AU/NZ →
  ACMA, US → FCC, CA → IC, EU → ETSI, GB → UK, JP → MKK, 00 → WW).
- The one user power path is SAR (`rtw_ops_set_sar_specs()`, mac80211.c:919,
  `sar.c`), set through `NL80211_CMD_SET_SAR_SPECS`. No tool on the unit
  sends that, and a SAR value is a cap on the conducted power, not an EIRP
  that includes the antenna.

So `iw ... txpower` or hostapd's power settings would be accepted and do
nothing. For channel 36 at 20 MHz the ETSI table limit is 32 (16 dBm
conducted), but with the antenna gain unknown and nothing measured, that is
not a basis to claim 40 mW EIRP. **The EU/EEA, GB, CH and JP rows therefore
use 2.4 GHz.** The table's `cap_dbm` field must be `-`; a row with a cap is
refused by `flash-carry.sh` and not offered by the web interface, so a future
cap cannot silently be "applied" by a driver that ignores it.

Follow-up (not done): a small nl80211 SAR call before hostapd could cap
5 GHz on rtw88. It would need a measured antenna gain to claim an EIRP.

## 4. The in-car table

`install/wifi-country.tab`, summary (each row in the file has its source):

| Country | Band, channel | Why |
| --- | --- | --- |
| none (`00`) | 2.4 GHz, 6 | regdb `00`: access point only on 2402-2472 MHz; 2.4 GHz is allowed in a car in every market checked |
| AU | 5 GHz, 36 | ACMA LIPD Class Licence 2025 (F2025L01047): the digital modulation item for 5150-5250 MHz allows 1 W EIRP with no indoor condition; the separate 200 mW RLAN item is indoor only |
| NZ | 5 GHz, 36 | GURL for short range devices: allowed in a vehicle at normal power; regdb NZ 30 dBm, no indoor flag |
| US | 5 GHz, 36 | 47 CFR 15.407 (U-NII-1, outdoor use allowed since 2014); regdb US |
| CA | 2.4 GHz, 6 | RSS-247 s 6.2.1: 5150-5250 MHz indoor only; the vehicle exception (s 6.3.2/7.3.1) is for devices the vehicle maker installs. (The regdb allows CA 5150-5250 MHz without a NO-IR flag: this is why a table above the regdb is needed) |
| 27 EU members, IS, LI, NO | 2.4 GHz, 6 | Decision (EU) 2022/179 (amends 2005/513/EC): in road vehicles 5150-5250 MHz up to 40 mW; rtw88 cannot cap power |
| GB, CH, JP | 2.4 GHz, 6 | probably the same 40 mW in-car limit (not checked in the source text); same reason |
| any other | 2.4 GHz, 6 | not in the table: the `00` row, no country code |

Accepted channels: 2.4 GHz 1, 6, 11; 5 GHz 36 (non-DFS); always 20 MHz
(`ht_capab=[SHORT-GI-20][SHORT-GI-40]`, no HT40 flag). Anything else is
refused and the unit uses the `00` row; without a table, 2.4 GHz channel 6
all the same.

**Channel 6, not 11.** 1 to 11 are allowed everywhere listed. In rtw88's own
limit tables the worldwide domain is the minimum over all Realtek domains,
and channel 11 is held back at the band edge there: OFDM 22 / HT 20 (11 / 10
dBm) against OFDM 30 / HT 30 (15 / 15 dBm) on channel 6 (CCK 28, 14 dBm).
Under FCC, channel 11's HT limit is 28 against 34 on channel 6. Channel 6 is
also the furthest from the LTE/NR bands a phone may send on during a CarPlay
session (band 40 below 2400 MHz, bands 7/41 above 2496 MHz). LIVI's own 2.4
GHz choice is channel 6 as well, so its `wifi_options` check finds nothing
to correct.

## 5. Next start, not live; what the phone sees

The web interface writes `country=XX` (or `country=00`) into the root's
`/var/lib/openp2000/wifi-country.conf` (atomic, 0644, no link followed).
`p2000-state flash-sync` copies it to the state partition within 5 s. At the
next start the flash carry reads it from the state partition
(`$FC_STATE/root/var/lib/openp2000/wifi-country.conf`): a link, a file over
256 bytes or a value that is not two capitals counts as not set, with the
reason in the log.

Not live, because a live change would restart hostapd during a CarPlay
session (the phone loses the session), and the web server runs outside the
root with no reason to control hostapd. The phone sees the same SSID
(derived from wlan0's address) and the same per-unit passphrase. LIVI's iAP2
Wi-Fi information carries the channel at each session, and
`rootfs/outer/carplay-config.sh` already describes `hw_mode`, `channel`,
width and `country_code` from `/carry/hostapd.conf`, so no change there and
no new pairing is expected. **Not confirmed on the car.**

A unit updated from 0.3.0 has no setting and moves from 5 GHz channel 36 to
2.4 GHz channel 6 at its first start on the new image. That is the expected
"no setup" path; it has not run on the car.

## 6. Bluetooth on 2.4 GHz

Apple advises keeping Bluetooth quiet while wireless CarPlay runs on 2.4
GHz. The RTL8761B is a separate chip with its own antenna path (no shared
coexistence with the RTL8821CU). LIVI (`livi-helper-stack/src/bt.rs`) sets
the adapter `Discoverable=true` with `DiscoverableTimeout=0`, `Pairable=true`
and BLE advertising whenever wireless is on, also during a session.

Follow-up (not done here, a change in the LIVI fork through the patch
series): while a session is active on a 2.4 GHz access point, set
`Discoverable=false` and stop BLE advertising; restore both when the session
ends. Not done in this change because it belongs to the fork's patch flow,
which could not be run from this work tree.

## 7. On-screen setting

Follow-up: a LIVI settings row (Settings > System) that writes the same
`wifi-country.conf` would let an owner set the country without a phone
browser. It needs a fork patch (`research/patches-proposed/`), not a
hand-edited patch file. The web interface is the only way for now.

Done on 2026-12-15 on the branch `feature/wired-wifi-setup` (fork patch
0011): the first-start setup on the screen writes the same file, and puts the
country on the running access point when no phone is on it
(`first-start-setup-20261215.md`).

## 8. Limits and risks

- The "essential settings" fallback in `initramfs/init`'s `net_up` and in
  `install/wifi-watch.sh` (if hostapd refuses the full file) keeps only a
  fixed list of keys and drops `country_code`. With a 5 GHz country that
  fallback fails under `00` (no access point) instead of transmitting on 5
  GHz without a country. Both are unchanged: init is pinned in the spike
  BASE, and `wifi-test.sh` compares the two lists.
- The non-NAND install kernel (kboot rehearsal, not in a release) now also
  starts in `00` but has no flash carry, so it does not apply the country: a
  kboot carry with a 5 GHz `hostapd.conf` gets no access point there. Use a
  2.4 GHz carry with that kernel.
- The unit's radio output has never been measured.
- The table's legal summary is mine, from the sources named, and may be out
  of date. The owner chooses the country and is responsible for it.

## 9. Car test plan (owner, on the unit; each step needs the owner's go)

1. Install the new image. First start without a setting: the boot log says
   `wifi country: access point on 2.4 GHz channel 6, 20 MHz, no country set
   (worldwide domain 00)`; the phone joins and CarPlay starts with no
   re-pairing; `/run/p2000-ap.info` reads `country=00 band=2.4 channel=6`.
2. Web interface, Wi-Fi page: shows "Now: 2.4 GHz channel 6, no country
   set". Choose Australia, Save: the page says it takes effect at the next
   start. Wait 10 s (flash-sync), switch the car off, wait for the unit to
   shut down, start again.
3. Log: `access point on 5 GHz channel 36, 20 MHz, country AU`; CarPlay
   reconnects without pairing; the session is on 5 GHz.
4. Choose Germany (or "Not set"), next start: back to 2.4 GHz channel 6,
   CarPlay reconnects.
5. During a 2.4 GHz session: audio dropouts or video stutter compared with
   5 GHz (the Bluetooth question above).

Offline checks that ran are listed in the commit and the final report; the
QEMU NAND simulator (`install/nandsim-test.sh`, expectations updated to 2.4
GHz channel 6) was not run.
