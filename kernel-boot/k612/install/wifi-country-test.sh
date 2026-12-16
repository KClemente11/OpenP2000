#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# wifi-country-test.sh K612_DIR - offline checks of the Wi-Fi country
# (research/wifi-country-20261212.md): the in-car table install/wifi-country.tab
# (every row well formed and sourced, no power cap, 5 GHz only where it is
# allowed in a car: AU, NZ, US) and what flash-carry.sh's fc_ap_band makes of
# each row and of bad settings. The kernel command line and the install DTB
# carry the worldwide domain 00. Nothing is sent anywhere; files in a temporary
# directory only. Prints "ok:"/"FAIL:" lines; exit status = failures.
# Optional: WIFI_COUNTRY_REGDB=path/to/wireless-regdb/db.txt also checks that
# every code of the table is a country of the regulatory database.
set -u
export LC_ALL=C
K=$1
TAB=$K/install/wifi-country.tab
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok: $*"; }
bad() { echo "FAIL: $*"; fails=$((fails + 1)); }
rows() { grep -v '^[[:space:]]*#' "$TAB" | grep -v '^[[:space:]]*$'; }

# ---- the table ----------------------------------------------------------------------------
[ -f "$TAB" ] && ok "the table is there ($(rows | wc -l | tr -d ' ') rows)" || { bad "no $TAB"; echo "wifi country checks failed: $fails"; exit "$fails"; }
r=$(rows | awk -F'|' 'NF != 7 { print NR ": " NF " fields" }')
[ -z "$r" ] && ok "every row has 7 fields" || bad "rows with a wrong field count: $r"
r=$(rows | awk -F'|' '$1 !~ /^([A-Z][A-Z]|00)$/ || $2 == "" || $6 == "" || $7 == "" { print $1 }')
[ -z "$r" ] && ok "every row has a code (2 capitals, or 00), a name, a note and a source" || bad "rows without code, name, note or source: $r"
r=$(rows | cut -d'|' -f1 | sort | uniq -d)
[ -z "$r" ] && ok "no code twice" || bad "codes twice: $r"
r=$(rows | awk -F'|' '$5 != "-" { print $1 }')
[ -z "$r" ] && ok "no row has a power cap (rtw88 ignores mac80211's transmit power: the table's header)" || bad "rows with a cap: $r"
r=$(rows | awk -F'|' '!(($3 == "2.4" && ($4 == 1 || $4 == 6 || $4 == 11)) || ($3 == "5" && $4 == 36)) { print $1 }')
[ -z "$r" ] && ok "every row is 2.4 GHz channel 1, 6 or 11, or 5 GHz channel 36" || bad "rows with another band or channel: $r"
r=$(rows | awk -F'|' '$3 == "5" { print $1 }' | sort | tr '\n' ' ')
[ "$r" = "AU NZ US " ] && ok "5 GHz only for AU, NZ, US (allowed in a car there)" || bad "5 GHz rows: $r"
[ "$(rows | head -n 1 | cut -d'|' -f1-4)" = "00|Not set (worldwide)|2.4|6" ] && ok "the first row is 00: 2.4 GHz channel 6" || bad "the 00 row: $(rows | head -n 1 | cut -c1-60)"
r=
for cc in CA AT BE BG HR CY CZ DK EE FI FR DE GR HU IE IT LV LT LU MT NL PL PT RO SK SI ES SE IS LI NO GB CH JP; do
	[ "$(rows | awk -F'|' -v c="$cc" '$1 == c { print $3 "|" $4 }')" = "2.4|6" ] || r="$r $cc"
done
[ -z "$r" ] && ok "CA, the 27 EU members, IS, LI, NO, GB, CH, JP: each there, 2.4 GHz channel 6" || bad "not 2.4 GHz channel 6 or missing:$r"
r=$(rows | awk -F'|' '$3 == "2.4" && $1 != "00" && $1 != "CA" && $6 !~ /40 mW/ { print $1 }')
[ -z "$r" ] && ok "every European and JP row says why (the 40 mW in-car limit the driver cannot hold)" || bad "2.4 GHz rows without the reason: $r"
r=$(rows | grep -v '^[ -~]*$' | cut -c1-2)
[ -z "$r" ] && ok "plain ASCII (the web page and the log show it as it is)" || bad "non-ASCII rows: $r"
if [ -n "${WIFI_COUNTRY_REGDB:-}" ]; then
	r=
	for cc in $(rows | cut -d'|' -f1); do grep -q "^country $cc:" "$WIFI_COUNTRY_REGDB" || r="$r $cc"; done
	[ -z "$r" ] && ok "every code is a country of $(basename "$(dirname "$WIFI_COUNTRY_REGDB")")" || bad "not in the regulatory database:$r"
fi

# ---- fc_ap_band for each row and for bad settings ---------------------------------------
# band CC_SETTING: run fc_ap_band with that setting (a missing file when empty) in a subshell
band() {
	(
		say() { :; }
		. "$K/install/flash-carry.sh"
		FC_COUNTRY_TAB=${TABX:-$TAB} FC_COUNTRY_FILE=$T/cc.conf
		rm -f "$T/cc.conf"; [ -z "$1" ] || printf '%s\n' "$1" > "$T/cc.conf"
		fc_ap_band
		printf '%s\n' "$fc_ap_lines" | tr '\n' ' '
		printf '| %s\n' "$fc_ap_desc"
	)
}
r=
for row in $(rows | cut -d'|' -f1,3,4 | tr ' ' _); do
	cc=${row%%|*} b=${row#*|}; ch=${b#*|}; b=${b%|*}
	if [ "$b" = 5 ]; then hw=a; else hw=g; fi
	if [ "$cc" = 00 ]; then want="hw_mode=$hw channel=$ch ht_capab=[SHORT-GI-20][SHORT-GI-40] | $b GHz channel $ch, 20 MHz, no country set (worldwide domain 00)"
	else want="hw_mode=$hw channel=$ch ht_capab=[SHORT-GI-20][SHORT-GI-40] country_code=$cc ieee80211d=1 | $b GHz channel $ch, 20 MHz, country $cc"; fi
	[ "$(band "country=$cc")" = "$want" ] || r="$r $cc"
done
[ -z "$r" ] && ok "fc_ap_band: every row gives its band, channel, 20 MHz and its country code (none for 00)" || bad "fc_ap_band differs for:$r"
D="hw_mode=g channel=6 ht_capab=[SHORT-GI-20][SHORT-GI-40] | 2.4 GHz channel 6, 20 MHz, no country set (worldwide domain 00)"
[ "$(band '')" = "$D" ] && ok "no setting: 2.4 GHz channel 6, no country code" || bad "no setting: $(band '')"
[ "$(band 'country=ZZ')" = "$D (no usable row for ZZ in the in-car table)" ] && ok "a code without a row: the default, with the reason" || bad "ZZ: $(band country=ZZ)"
r=
for v in country=de 'country=D E' country=DEU 'country=`id`' 'country=AU;reboot' 'country=A'; do
	[ "$(band "$v")" = "$D (the setting is not a country code)" ] || r="$r [$v]"
done
[ -z "$r" ] && ok "malformed settings refused: the default" || bad "malformed settings accepted:$r"
[ "$(band "$(printf 'x=1\ncountry=US\r\ncountry=DE')")" = "hw_mode=a channel=36 ht_capab=[SHORT-GI-20][SHORT-GI-40] country_code=US ieee80211d=1 | 5 GHz channel 36, 20 MHz, country US" ] &&
	ok "the first country= line counts, a CR at its end is dropped" || bad "CR/other lines: $(band "$(printf 'x=1\ncountry=US\r')")"
printf 'AU|Australia|5|36|-|n|s\n00|Not set|2.4|11|-|n|s\nUS|United States|5|36|17|n|s\nNZ|New Zealand|5|52|-|n|s\nCA|Canada|2.4|13|-|n|s\nJP|Japan|5 |36|-|n|s\n' > "$T/t.tab"
TABX=$T/t.tab
[ "$(band country=AU | cut -d'|' -f2)" = " 5 GHz channel 36, 20 MHz, country AU" ] &&
	[ "$(band '' | cut -d' ' -f1-2)" = "hw_mode=g channel=11" ] && ok "another table's rows are used as written (00 on channel 11)" || bad "own table: $(band country=AU) / $(band '')"
r=
for cc in US NZ CA JP; do
	[ "$(band "country=$cc")" = "hw_mode=g channel=11 ht_capab=[SHORT-GI-20][SHORT-GI-40] | 2.4 GHz channel 11, 20 MHz, no country set (worldwide domain 00) (no usable row for $cc in the in-car table)" ] || r="$r $cc"
done
[ -z "$r" ] && ok "rows with a cap (US), a DFS channel (NZ 52), channel 13 (CA) or a malformed band (JP) are refused: the 00 row" || bad "bad rows accepted:$r"
TABX=$T/none
[ "$(band country=AU)" = "$D (no usable row for AU in the in-car table; no usable worldwide row in the in-car table)" ] &&
	ok "no table: 2.4 GHz channel 6 all the same, with the reason" || bad "no table: $(band country=AU)"
unset TABX

# ---- the kernel's domain is the worldwide one --------------------------------------------
r=
for f in install/config.fragment install/nand.fragment; do
	grep -q 'cfg80211.ieee80211_regdom=00\b' "$K/$f" && ! grep -q 'ieee80211_regdom=[A-Z]' "$K/$f" || r="$r $f"
done
grep -q 'cfg80211.ieee80211_regdom=00 ' "$K/install/verify.sh" || r="$r install/verify.sh"
D=$(ls "$K"/*/ark1668-p2000-install.dts "$K"/ark1668-p2000-install.dts 2>/dev/null | head -n 1)
[ -n "$D" ] && grep -q 'cfg80211.ieee80211_regdom=00 ' "$D" || r="$r ark1668-p2000-install.dts"
[ -z "$r" ] && ok "the install and NAND kernels start in the worldwide domain 00 (fragments, DTB bootargs, verify.sh)" || bad "regdom not 00 in:$r"

echo "wifi country checks failed: $fails"
exit "$fails"
