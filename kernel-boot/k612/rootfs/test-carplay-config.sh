#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# test-carplay-config.sh - outer/carplay-config.sh: LIVI's config.json as the autostart writes
# it, the settings kept across a power-off that it takes from the UI's small file
# (research/settings-simplify-and-persist.md), the driving side among them, and the phone's
# button back to the car from the web interface's files (research/carplay-hand-and-button-20261216.md).
#
#   docker run --rm --network none -v "$PWD":/w:ro -w /w p2000-k419:0.3 \
#     sh kernel-boot/k612/rootfs/test-carplay-config.sh          (the real test)
#   sh kernel-boot/k612/rootfs/test-carplay-config.sh             (any host: the host mode)
#
# Real mode (the image's /opt/busybox-armel/bin/busybox runs): the script is run by that
# BusyBox's ash with a search path of its applet links only, as in the initramfs.
# Host mode: the host's sh, with a search path of only those host tools that are named in
# initramfs/busybox-applets.txt.
# Nothing is sent anywhere; every path is in a temporary directory. The passphrase here is a
# made-up test value. Exit status = failed checks.
HERE=$(cd "$(dirname "$0")" && pwd)
K=$(cd "$HERE/.." && pwd)
CC=${OPENP2000_TEST_CARPLAY_CONFIG:-$HERE/outer/carplay-config.sh}
LIST=$K/initramfs/busybox-applets.txt
BB=${OPENP2000_TEST_BUSYBOX:-/opt/busybox-armel/bin/busybox}
fail=0
ok() { echo "ok    $*"; }
bad() { echo "FAIL  $*"; fail=$((fail + 1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/cpcfg.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
trap 'exit 1' INT TERM
applets() { grep -v '^#' "$LIST"; }

echo "== the shell and the tools of the initramfs"
mkdir -p "$T/bin"
if "$BB" true 2> /dev/null; then
	cp "$BB" "$T/bin/busybox"
	for a in $("$BB" --list); do [ "$a" = busybox ] || ln -s busybox "$T/bin/$a"; done
	"$BB" --list | sort > "$T/have"; applets | sort > "$T/want"
	if cmp -s "$T/have" "$T/want"; then ok "real mode: $("$BB" 2>&1 | head -n 1); its applets are the unit's ($(wc -l < "$T/have" | tr -d ' ') names)"
	else bad "the applet list differs from the unit's: $(diff "$T/want" "$T/have" | grep '^[<>]' | tr '\n' ' ')"; fi
else
	n=0
	for a in $(applets); do
		case $a in busybox | sh | ash) continue ;; esac
		p=$(command -v "$a" 2> /dev/null) || continue
		case $p in /*) ln -s "$p" "$T/bin/$a"; n=$((n + 1)) ;; esac
	done
	ln -s "$(command -v sh)" "$T/bin/sh"
	ok "host mode: the host's sh and $n of its tools, by the unit's applet names only (the real BusyBox: run this in p2000-k419:0.3)"
fi
SECRET='dummy "not\real-0123'
printf 'ssid=x\nhw_mode=a\nchannel=44\nieee80211n=1\nht_capab=[HT40+][SHORT-GI-40]\ncountry_code=AU\nwpa_passphrase=%s\n' "$SECRET" > "$T/hostapd.conf"
S=$T/state/ui-settings.conf
mkdir -p "$T/state"
B=$T/button	# the web interface's files for the button back to the car (none in most cases)
BR=$K/branding	# real pictures of the three sizes: the default ring
# run [VAR=value...]: the script as the autostart runs it (sh FILE), the unit's tools only;
# config in $T/config.json, messages in $T/out, the notes in $T/log, exit status in $rc
run() {
	rm -f "$T/config.json" "$T/out" "$T/log"
	env -i "PATH=$T/bin" "HOSTAPD_CONFS=$T/hostapd.conf" "OUT=$T/config.json" "UI_SETTINGS=$S" "UI_SETTINGS_LOG=$T/log" "CARPLAY_BUTTON_DIR=$B" \
		CP_HAND=rhd CP_DPI=134 CP_SAFE=1,2,3,4 "$@" "$T/bin/sh" "$CC" > "$T/out" 2>&1
	rc=$?
}
# What the script wrote before it knew of the settings file (2026-12-09, main 1b56844), for
# the same input: the first part and the last two lines; the kept settings go in between.
cat > "$T/head" << 'EOT'
{
  "wirelessCpEnabled": true,
  "wirelessAaEnabled": false,
  "wifiInterface": "wlan0",
  "wifiPassword": "dummy \"not\\real-0123",
  "carPlayMfiI2cBus": 0,
  "carPlayMfiPowerGpio": -1,
  "btAdapter": "hci0",
  "carName": "OpenP2000",
  "projectionFps": 60,
  "wifiType": "5ghz",
  "wifiChannel": 44,
  "wifiChannelWidth": 40,
  "country": "AU",
  "carPlayDockPosition": "side",
  "hand": 1,
  "carPlayPrimaryInput": "knob",
  "projectionDpi": 134,
  "projectionSafeAreaTop": 1,
  "projectionSafeAreaBottom": 2,
  "projectionSafeAreaLeft": 3,
  "projectionSafeAreaRight": 4,
  "projectionViewAreaTop": 0,
  "projectionViewAreaBottom": 0,
  "projectionViewAreaLeft": 0,
  "projectionViewAreaRight": 0,
EOT
cat > "$T/tail" << 'EOT'
  "audioInputDevice": "ark_adc",
  "huVolumeLinkSystem": false
}
EOT
cat "$T/head" "$T/tail" > "$T/golden"
# expect LINE...: the config is the old one with exactly these lines in between (and with
# "hand": $HAND in its place, when HAND is set)
expect() {
	{ sed "s/^  \"hand\": 1,\$/  \"hand\": ${HAND:-1},/" "$T/head"; for l in "$@"; do printf '%s\n' "$l"; done; cat "$T/tail"; } > "$T/want.json"
	[ "$rc" = 0 ] && cmp -s "$T/want.json" "$T/config.json"
}
# with_hand H LINE...: expect, with "hand": H (a prefix assignment to a function call would
# stay set in some shells)
with_hand() { HAND=$1; shift; expect "$@"; r=$?; HAND=; return $r; }
same_as_before() { [ "$rc" = 0 ] && cmp -s "$T/golden" "$T/config.json"; }
shown() { diff "$T/want.json" "$T/config.json" 2>&1 | head -n 6 | tr '\n' '|'; cat "$T/out" 2> /dev/null | head -n 4 | tr '\n' '|'; }
quiet() { ! grep -q 'dummy\|real-' "$T/out" && { [ ! -e "$T/log" ] || ! grep -q 'dummy\|real-' "$T/log"; }; }

echo "== without the settings file: what it always wrote"
rm -rf "$T/state"; mkdir -p "$T/state"
run
same_as_before && ok "no file: config.json is byte for byte the old one ($(wc -c < "$T/config.json" | tr -d ' ') bytes, mode $(ls -l "$T/config.json" | cut -c1-10))" || bad "no file: config.json changed: $(diff "$T/golden" "$T/config.json" | head -n 5 | tr '\n' '|')"
[ "$(wc -l < "$T/out" | tr -d ' ')" = 1 ] && grep -q "^carplay-config: wrote $T/config.json (wifiPassword taken from $T/hostapd.conf; not shown; access point: 5ghz channel 44 40 MHz AU)\$" "$T/out" &&
	ok "no file: the one message it always printed, nothing about settings" || bad "no file: messages: $(cat "$T/out")"
[ ! -e "$T/log" ] && ok "no file: no notes file either" || bad "no file: a notes file was written"
run UI_SETTINGS=
[ "$rc" = 0 ] && cmp -s "$T/golden" "$T/config.json" && ok "an empty UI_SETTINGS means the default path, which is not there: unchanged" || bad "empty UI_SETTINGS: rc $rc"
: > "$S"; run
same_as_before && ok "an empty file: unchanged" || bad "empty file: $(shown)"
printf '# Settings kept across power-offs\n\n# nothing yet\n' > "$S"; run
same_as_before && ok "comments and blank lines only: unchanged" || bad "comments only: $(shown)"

echo "== the eight kept settings"
printf '# written by the settings pages\nautoConn=false\nappearanceMode=night\naudioVolume=0.60\nnavVolume=0.35\nvoiceAssistantVolume=1.00\ncallVolume=0.05\nhand=0\nautoSwitchOnReverse=false\n' > "$S"; run
with_hand 0 '  "autoConn": false,' '  "appearanceMode": "night",' '  "audioVolume": 0.60,' '  "navVolume": 0.35,' '  "voiceAssistantVolume": 1.00,' \
	'  "callVolume": 0.05,' '  "autoSwitchOnReverse": false,' &&
	ok "all eight: seven added between the generated values and the last two lines, in the fixed order; hand=0 in CP_HAND's place" || bad "all eight: $(shown)"
grep -qx "applied: autoConn=false appearanceMode=night audioVolume=0.60 navVolume=0.35 voiceAssistantVolume=1.00 callVolume=0.05 hand=0 autoSwitchOnReverse=false" "$T/log" &&
	[ "$(wc -l < "$T/log" | tr -d ' ')" = 1 ] && ok "the notes file says what was applied, nothing else" || bad "notes: $(cat "$T/log" 2>&1)"
[ "$(sed 's/^  "\([A-Za-z0-9]*\)":.*/\1/' "$T/config.json" | sort | uniq -d | wc -l | tr -d ' ')" = 0 ] && ok "no key twice in config.json" || bad "a key is there twice"
if command -v python3 > /dev/null 2>&1; then
	python3 -I -c '
import json, sys
c = json.load(open(sys.argv[1]))
want = {"autoConn": False, "appearanceMode": "night", "audioVolume": 0.6, "navVolume": 0.35, "voiceAssistantVolume": 1.0, "callVolume": 0.05, "autoSwitchOnReverse": False}
bad = [k for k, v in want.items() if c.get(k) != v or type(c.get(k)) is not type(v)]
sys.exit(1 if bad or c["carPlayDockPosition"] != "side" or c["hand"] != 0 or len(c) != 34 else 0)' "$T/config.json" &&
		ok "it is JSON: 34 keys, the eight with their values and types, the generated ones as they were" || bad "config.json does not parse as expected"
else
	ok "(no python3 here: the JSON reading is skipped)"
fi
printf 'autoSwitchOnReverse=true\ncallVolume=1\nautoConn=true' > "$S"; run
expect '  "autoConn": true,' '  "callVolume": 1,' '  "autoSwitchOnReverse": true,' && ok "any order in the file, a last line without a newline: fixed order out" || bad "order: $(shown)"
for v in 0 1 0.0 0.5 0.05 0.99 1.0 1.00 0.00; do
	printf 'audioVolume=%s\n' "$v" > "$S"; run
	expect "  \"audioVolume\": $v," || bad "audioVolume=$v refused: $(shown)"
done
ok "volumes 0, 1, 0.0, 0.5, 0.05, 0.99, 1.0, 1.00, 0.00 are taken as written"
for v in auto day night; do
	printf 'appearanceMode=%s\n' "$v" > "$S"; run
	expect "  \"appearanceMode\": \"$v\"," || bad "appearanceMode=$v refused: $(shown)"
done
ok "appearanceMode auto, day, night"

echo "== only those keys"
cat > "$S" << 'EOT'
wifiPassword=evil
carPlayDockPosition=bottom
carName=evil
wirelessCpEnabled=false
wifiInterface=eth0
carPlayMfiI2cBus=7
btAdapter=hci9
audioInputDevice=none
darkMode=false
language=de
AUTOCONN=false
 autoConn=false
autoConn =false
mcuCar.reverseRadar=0
a line without the sign
=true
"autoConn": false,
EOT
run
same_as_before && ok "17 lines of other keys (the passphrase, the dock, the name, the bus, ...): config.json is the old one" || bad "other keys got in: $(shown)"
[ "$(grep -c 'ignored' "$T/log")" = 17 ] && grep -qx 'unknown key wifiPassword ignored' "$T/log" && grep -qx 'a line without = ignored' "$T/log" && grep -qx 'applied:' "$T/log" &&
	ok "each of them has a note (17), then 'applied:' with nothing" || bad "notes: $(tr '\n' '|' < "$T/log")"
grep -q evil "$T/out" "$T/log" "$T/config.json" && bad "a refused value was printed" || ok "no refused value is printed anywhere"

echo "== only those values"
cat > "$S" << 'EOT'
autoConn=True
autoConn=1
autoConn=
autoConn=false, "wifiPassword": "x"
autoSwitchOnReverse=yes
autoSwitchOnReverse=FALSE
appearanceMode=Auto
appearanceMode=night"
appearanceMode=dark
audioVolume=1.5
audioVolume=2
audioVolume=-0.5
audioVolume=0.555
audioVolume=1.01
audioVolume=.5
audioVolume=0.
audioVolume=0,5
audioVolume=1e0
audioVolume=abc
audioVolume=
navVolume=0.5%
navVolume=$(touch PWNED)
voiceAssistantVolume=`touch PWNED`
callVolume=0.5; touch PWNED
callVolume=0.5", "hand": 0, "x": "
hand=rhd
hand=2
hand=01
hand=-1
hand=true
EOT
printf 'callVolume=0.4\r\nautoSwitchOnReverse=false \nnavVolume= 0.5\nhand=0 \nhand=1\r\n' >> "$S"
back=$(pwd); cd "$T" || exit 1; run; cd "$back" || exit 1
same_as_before && ok "35 values outside the lists (case, numbers out of range, JSON and shell text, CR LF): config.json is the old one" || bad "a bad value got in: $(shown)"
[ "$(grep -c 'ignored' "$T/log")" = 35 ] && ok "each has a note (35)" || bad "notes: $(grep -c ignored "$T/log") of 35: $(tr '\n' '|' < "$T/log")"
[ ! -e "$T/PWNED" ] && ok "no text of the file was run" || bad "text of the file was run"
printf 'audioVolume=0.30\naudioVolume=7\nnavVolume=9\nnavVolume=0.20\nnavVolume=0.25\ncallVolume=x\nhand=lhd\nautoConn=false\n' > "$S"; run
expect '  "autoConn": false,' '  "audioVolume": 0.30,' '  "navVolume": 0.25,' &&
	ok "valid lines among bad ones still count; the last valid line of a key wins, a later bad one does not undo it" || bad "mixed: $(shown)"
[ "$rc" = 0 ] && ok "none of that is an error (exit 0 every time)" || bad "exit $rc"

echo "== a file that is not the UI's"
i=0; : > "$S"; while [ $i -lt 70 ]; do echo "autoConn=false" >> "$S"; i=$((i + 1)); done
printf 'x' >> "$S"; i=$(wc -c < "$S" | tr -d ' '); run
same_as_before && grep -q "has $i bytes (more than 1024): ignored" "$T/log" && ok "longer than 1024 bytes ($i): ignored whole, with a note" || bad "long file: $(shown)"
head -c 1024 /dev/zero | tr '\0' '\n' > "$S"; printf 'autoConn=false\n' | dd of="$S" conv=notrunc 2> /dev/null; run
expect '  "autoConn": false,' && ok "exactly 1024 bytes: read" || bad "1024 bytes: $(shown)"
rm -f "$S"; mkdir "$S"; run
same_as_before && grep -q 'is not a readable file: ignored' "$T/log" && ok "a directory in its place: ignored, with a note" || bad "directory: $(shown)"
rmdir "$S"
head -c 300 /dev/urandom > "$S" 2> /dev/null || head -c 300 "$BB" > "$S"; run
same_as_before && ok "300 random bytes: exit 0, config.json is the old one" || bad "random bytes: rc $rc: $(shown)"
if [ "$(id -u)" != 0 ]; then
	printf 'autoConn=false\n' > "$S"; chmod 000 "$S"; run; chmod 600 "$S"
	same_as_before && ok "an unreadable file: ignored" || bad "unreadable file: $(shown)"
else
	ok "(root reads any file: the unreadable-file case is skipped)"
fi
printf 'autoConn=false\n' > "$S"; run "UI_SETTINGS_LOG=$T/no/such/dir/log"
expect '  "autoConn": false,' && ok "a notes file that cannot be written does not matter" || bad "unwritable notes file: $(shown)"

echo "== the rest of the script is as it was"
printf 'autoConn=false\n' > "$S"
run CP_INPUT=mouse; [ "$rc" = 2 ] && [ ! -e "$T/config.json" ] && ok "CP_INPUT=mouse is still refused (exit 2, nothing written)" || bad "CP_INPUT=mouse: rc $rc"
run "HOSTAPD_CONFS=$T/none"; [ "$rc" = 1 ] && [ ! -e "$T/config.json" ] && ok "no access point file is still an error (exit 1, nothing written)" || bad "no hostapd.conf: rc $rc"
run; quiet && ok "the passphrase is in config.json only, never in a message or a note" || bad "the passphrase was printed"
[ "$(ls -l "$T/config.json" | cut -c1-10)" = "-rw-------" ] && [ -z "$(ls "$T" | grep 'config.json\.')" ] && ok "config.json is 0600 and no temporary file is left" || bad "mode or leftovers: $(ls -l "$T")"

echo "== the access points the flash carry writes (research/wifi-country-20261212.md)"
# apcase LINES -- WANT...: LIVI's four access point keys for a hostapd.conf with LINES
apcase() {
	: > "$T/ap.conf"; while [ "$1" != -- ]; do printf '%s\n' "$1" >> "$T/ap.conf"; shift; done; shift
	printf 'wpa_passphrase=%s\n' "$SECRET" >> "$T/ap.conf"
	rm -f "$S"; run "HOSTAPD_CONFS=$T/ap.conf"
	grep '"wifiType"\|"wifiChannel\|"country"' "$T/config.json" > "$T/apkeys" 2> /dev/null
	for l in "$@"; do printf '%s\n' "$l"; done > "$T/apwant"
	[ "$rc" = 0 ] && cmp -s "$T/apwant" "$T/apkeys"
}
apcase ssid=x hw_mode=g channel=6 ieee80211n=1 'ht_capab=[SHORT-GI-20][SHORT-GI-40]' -- \
	'  "wifiType": "2.4ghz",' '  "wifiChannel": 6,' '  "wifiChannelWidth": 20,' &&
	grep -q "access point: 2.4ghz channel 6 20 MHz country ?)\$" "$T/out" &&
	ok "the default (no country): 2.4ghz, channel 6, 20 MHz, no country key" || bad "default access point: $(tr '\n' ' ' < "$T/apkeys") $(cat "$T/out")"
apcase ssid=x hw_mode=a channel=36 ieee80211n=1 'ht_capab=[SHORT-GI-20][SHORT-GI-40]' country_code=AU ieee80211d=1 -- \
	'  "wifiType": "5ghz",' '  "wifiChannel": 36,' '  "wifiChannelWidth": 20,' '  "country": "AU",' &&
	ok "country AU: 5ghz, channel 36, 20 MHz, country AU" || bad "AU access point: $(tr '\n' ' ' < "$T/apkeys")"
apcase ssid=x hw_mode=g channel=6 ieee80211n=1 'ht_capab=[SHORT-GI-20][SHORT-GI-40]' country_code=DE ieee80211d=1 -- \
	'  "wifiType": "2.4ghz",' '  "wifiChannel": 6,' '  "wifiChannelWidth": 20,' '  "country": "DE",' &&
	ok "country DE: 2.4ghz, channel 6, 20 MHz, country DE" || bad "DE access point: $(tr '\n' ' ' < "$T/apkeys")"

echo "== the driving side: the settings file's hand= wins, CP_HAND is the default"
printf 'hand=0\n' > "$S"; run
with_hand 0 && ok "CP_HAND=rhd, the file says hand=0: \"hand\": 0 in its usual place, nothing else changes" || bad "hand=0 over rhd: $(shown)"
[ "$(grep -c '"hand"' "$T/config.json")" = 1 ] && ok "the key is there once" || bad "hand is there $(grep -c '"hand"' "$T/config.json") times"
printf 'hand=1' > "$S"; run CP_HAND=lhd
with_hand 1 && ok "CP_HAND=lhd, the file says hand=1 (no newline after it): \"hand\": 1" || bad "hand=1 over lhd: $(shown)"
printf 'autoConn=false\n' > "$S"; run CP_HAND=lhd
with_hand 0 '  "autoConn": false,' && ok "no hand= line: CP_HAND counts (lhd: 0)" || bad "no hand line: $(shown)"
printf 'hand=1\nhand=x\nhand=0\nhand=3\n' > "$S"; run
with_hand 0 && ok "the last valid hand= line wins" || bad "last valid hand: $(shown)"
printf '# Settings kept across power-offs, written by the OpenP2000 settings pages.\n# carplay-config.sh puts the valid lines into LIVI'"'"'s config.json at start.\nautoConn=true\nhand=0\ncallVolume=0.40\n' > "$S"; run
with_hand 0 '  "autoConn": true,' '  "callVolume": 0.40,' && ok "in the middle of the UI's own file, any order: in its place, the others as always" || bad "hand among others: $(shown)"
printf 'hand=0\n' > "$S"; run CP_HAND=left
[ "$rc" = 2 ] && [ ! -e "$T/config.json" ] && ok "a bad CP_HAND is still refused (exit 2), whatever the file says" || bad "CP_HAND=left: rc $rc"
rm -f "$S"

echo "== the button back to the car (the web interface's files)"
mkdir -p "$B"
for n in 120 180 256; do cp "$BR/carplay-icon-$n.png" "$B/"; done
printf 'label=My car\n' > "$B/carplay-label.conf"; run
b64() { base64 < "$1" | tr -d '\n'; }
expect '  "oemName": "My car",' "  \"carplayIcon120\": \"$(b64 "$B/carplay-icon-120.png")\"," \
	"  \"carplayIcon180\": \"$(b64 "$B/carplay-icon-180.png")\"," "  \"carplayIcon256\": \"$(b64 "$B/carplay-icon-256.png")\"," &&
	ok "a name and three pictures: oemName and carplayIcon120/180/256 (base64) before the last two lines" || bad "name and pictures: $(shown)"
grep -q '^carplay-config: carplay button: name My car$' "$T/out" && grep -q '^carplay-config: carplay button: own picture (120, 180, 256)$' "$T/out" &&
	ok "it says so on stderr" || bad "messages: $(tr '\n' '|' < "$T/out")"
if command -v python3 > /dev/null 2>&1; then
	python3 -I -c '
import base64, json, sys
c = json.load(open(sys.argv[1]))
pics = all(base64.b64decode(c["carplayIcon%d" % n]) == open("%s/carplay-icon-%d.png" % (sys.argv[2], n), "rb").read() for n in (120, 180, 256))
sys.exit(0 if pics and c["oemName"] == "My car" and len(c) == 31 else 1)' "$T/config.json" "$B" &&
		ok "it is JSON: 31 keys, the pictures decode to the files byte for byte" || bad "config.json with the button does not parse as expected"
else
	ok "(no python3 here: the JSON reading is skipped)"
fi
printf 'autoConn=false\n' > "$S"; rm "$B/carplay-label.conf"; run
expect '  "autoConn": false,' "  \"carplayIcon120\": \"$(b64 "$B/carplay-icon-120.png")\"," \
	"  \"carplayIcon180\": \"$(b64 "$B/carplay-icon-180.png")\"," "  \"carplayIcon256\": \"$(b64 "$B/carplay-icon-256.png")\"," &&
	ok "pictures without a name, after the kept settings" || bad "pictures only: $(shown)"
rm -f "$S"
for n in 120 180 256; do mv "$B/carplay-icon-$n.png" "$B/keep-$n.png"; done
for l in 'label=A' 'label=12345678901234567890' "label=It's (my) car: 1&2?" 'label=a-b_c.d,e+f!'; do
	printf '%s\n' "$l" > "$B/carplay-label.conf"; run
	expect "  \"oemName\": \"${l#label=}\"," || bad "label refused: $l: $(shown)"
done
ok "names of 1 and 20 characters, with the allowed punctuation, are taken"
n=0
for l in 'label=' 'label=123456789012345678901' 'label=a"b' 'label=a\b' 'label= lead' 'label=trail ' 'label=<b>' 'label=$(touch PWNED)' \
	'label=`touch PWNED`' 'label=a;b' 'name=x' 'Label=x' 'label=caf\303\251' 'label=tab\there' 'label=x\r'; do
	printf "$l\\n" > "$B/carplay-label.conf"; back=$(pwd); cd "$T" || exit 1; run; cd "$back" || exit 1
	same_as_before && grep -q 'carplay-label.conf' "$T/out" || bad "label taken: $l: $(shown)"
	n=$((n + 1))
done
[ ! -e "$T/PWNED" ] && ok "$n names refused (empty, 21 characters, quote, backslash, spaces at an end, <>, shell text, UTF-8, tab, CR, another key): config.json is the old one, a note each" || bad "text of the label was run"
printf 'label=x\nlabel=y\n' > "$B/carplay-label.conf"; run
expect '  "oemName": "x",' && ok "only the first line counts" || bad "two lines: $(shown)"
head -c 100 /dev/zero | tr '\0' 'a' | sed 's/^/label=/' > "$B/carplay-label.conf"; run
same_as_before && ok "a file of more than 64 bytes: ignored" || bad "long label file: $(shown)"
rm -f "$B/carplay-label.conf"
for n in 120 180 256; do mv "$B/keep-$n.png" "$B/carplay-icon-$n.png"; done
# pic CASE...: config.json is the old one and the message names the problem
pic() { run; same_as_before && grep -q 'LIVI.s own picture stays' "$T/out"; }
rm "$B/carplay-icon-180.png"; pic && ok "two of three pictures: none is used" || bad "two pictures: $(shown)"
cp "$BR/carplay-icon-120.png" "$B/carplay-icon-180.png"; pic && grep -q 'carplay-icon-180.png is not a 180 x 180 PNG' "$T/out" && ok "a 120 picture as the 180 one: none is used" || bad "wrong size: $(shown)"
cp "$BR/carplay-icon-180.png" "$B/carplay-icon-180.png"
{ cat "$BR/carplay-icon-256.png"; head -c 24000 /dev/zero; } > "$B/carplay-icon-256.png"; pic && ok "a picture of more than 24576 bytes: none is used" || bad "big picture: $(shown)"
printf 'GIF89a not a png at all, just text that is long enough' > "$B/carplay-icon-256.png"; pic && ok "not a PNG: none is used" || bad "not a png: $(shown)"
head -c 20 "$BR/carplay-icon-256.png" > "$B/carplay-icon-256.png"; pic && ok "a PNG cut short: none is used" || bad "short png: $(shown)"
rm "$B/carplay-icon-256.png"; mkdir "$B/carplay-icon-256.png"; pic && ok "a directory in a picture's place: none is used" || bad "directory: $(shown)"
rmdir "$B/carplay-icon-256.png"; cp "$BR/carplay-icon-256.png" "$B/"
run; quiet && [ "$rc" = 0 ] && ok "with the button's files the passphrase is still not printed" || bad "the passphrase was printed"
rm -rf "$B"

echo "== ui_settings keeps its variables to itself"
# (the script is run, not sourced; a function of it sourced into another shell must still not
# touch that shell's variables: init's own "n" was lost that way once)
sed -n '/^ui_settings() ($/,/^)$/p' "$CC" > "$T/fn.sh"
[ "$(head -n 1 "$T/fn.sh")" = 'ui_settings() (' ] && [ "$(tail -n 1 "$T/fn.sh")" = ')' ] && ok "its body is a subshell" || bad "ui_settings is not a subshell function"
printf 'autoConn=false\naudioVolume=0.5\nbad\n' > "$S"
cat > "$T/caller.sh" << EOT
set -eu
n=keep line=keep k=keep v=keep size=keep autoConn=keep audioVolume=keep note=keep
UI_SETTINGS=$S UI_SETTINGS_LOG=$T/log
. $T/fn.sh
o=\$(ui_settings 2> /dev/null)
echo "\$n \$line \$k \$v \$size \$autoConn \$audioVolume \$note \$(type note 2>&1 | grep -c function)"
echo "\$o"
(: "\$never_set_here") 2> /dev/null && echo "nounset is off"
false
echo "errexit is off"
EOT
env -i "PATH=$T/bin" "$T/bin/sh" "$T/caller.sh" > "$T/caller.out" 2>&1
[ $? != 0 ] && ! grep -q 'is off' "$T/caller.out" &&
	[ "$(head -n 1 "$T/caller.out")" = "keep keep keep keep keep keep keep keep 0" ] && [ "$(sed -n 2p "$T/caller.out")" = '  "autoConn": false,' ] &&
	ok "sourced and called: the caller's n, line, k, v, size and its set -eu are untouched, no helper function is left behind" || bad "leak: $(tr '\n' '|' < "$T/caller.out")"

echo "== the UI writes the same list"
# (the fork's settings/kept.rs, as proposed in research/patches-proposed: the file is made by
# one patch and changed by later ones, so it is rebuilt from their kept.rs parts, in order)
KR=native/crates/livi-ui-model/src/settings/kept.rs
mkdir -p "$T/fork"; n=0
for P in "$K"/research/patches-proposed/openp2000-*.patch; do
	grep -q "^+++ b/$KR\$" "$P" 2> /dev/null || continue
	# Only kept.rs's part of the patch (it may carry other files).
	awk -v f="b/$KR" '/^diff --git /{on=($4==f)} on' "$P" > "$T/kept.part"
	patch -s -p1 -d "$T/fork" < "$T/kept.part" > /dev/null 2>&1 || { n=-1; break; }
	n=$((n + 1)); last=${P##*/}
done
if [ "$n" -gt 0 ] && [ -f "$T/fork/$KR" ]; then
	sed -n 's/^    ("\([A-Za-z]*\)", Form::\([A-Za-z]*\)),$/\1 \2/p' "$T/fork/$KR" | tr '\n' ' ' > "$T/ui-keys"
	[ "$(cat "$T/ui-keys")" = "autoConn Switch appearanceMode Appearance audioVolume Level navVolume Level voiceAssistantVolume Level callVolume Level hand Hand autoSwitchOnReverse Switch " ] &&
		ok "the keys and forms of settings/kept.rs ($n patches, the last $last) are the script's eight, in the same order" || bad "kept.rs has: $(cat "$T/ui-keys")"
elif [ "$n" = -1 ]; then
	bad "the kept.rs parts of the patches do not apply in order"
else
	ok "(no patch with settings/kept.rs here: the comparison with the UI's list is skipped)"
fi

echo
[ "$fail" = 0 ] && echo "test-carplay-config: all checks passed" || echo "test-carplay-config: $fail check(s) FAILED"
exit "$fail"
