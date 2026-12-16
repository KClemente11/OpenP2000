#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# carplay-config.sh - runs ON THE UNIT (BusyBox ash in the initramfs), uploaded by
# unit.sh carplay-612; the initramfs carries a copy (/lib/p2000) for p2000-autostart.
# Writes LIVI's config.json into the stick root, taking the Wi-Fi passphrase from
# the access point's own configuration. The passphrase is never held in a shell
# variable, never on a command line, never echoed: it goes file to file through
# sed/tr (stdin/stdout) and a umask-077 temp file that is removed on exit.
# The access point's band, channel, width and country (hw_mode=, channel=, ieee80211n/ht_capab
# [HT40+/-], ieee80211ac/vht_oper_chwidth=, country_code=) are copied from the same file into
# wifiType, wifiChannel, wifiChannelWidth and country, so that LIVI describes the access point
# that actually runs and never "corrects" its config at start (wifi_options.rs). Only those
# named lines are read for that; a value that does not parse leaves LIVI's default.
# The few settings the settings pages keep across a power-off (config.json itself is written
# anew here at every start and is not in the NAND state) come from a small file the UI writes,
# $UI_SETTINGS (research/settings-simplify-and-persist.md): its valid lines are added to the
# generated values, see ui_settings below. Without that file the output is what it always was.
# The driving side is one of them: a valid hand= line of that file wins over CP_HAND, which is
# then only the default (research/carplay-hand-and-button-20261216.md).
# The picture and name of the phone's button back to the car (oemName, carplayIcon120/180/256)
# come from files the web interface writes, see carplay_button below; without them LIVI's
# defaults stay (the name OpenP2000, the OpenP2000 ring).
# Test hooks (offline test on the host): HOSTAPD_CONFS, OUT, UI_SETTINGS, UI_SETTINGS_LOG,
# CARPLAY_BUTTON_DIR.
set -eu
OUT=${OUT:-/newroot/root/.config/LIVI/config.json}
CONFS=${HOSTAPD_CONFS:-"/carry/hostapd.conf /tmp/hostapd-essential.conf"}
# Optional picture geometry told to the phone (all whole numbers, pixels except CP_DPI):
#   CP_DPI=134                 panel density; the phone sizes icons and text from it (0 = not sent)
#   CP_SAFE=top,bottom,left,right   margins the phone keeps controls out of
#   CP_VIEW=top,bottom,left,right   margins the phone draws nothing in
#   CP_DOCK=side|bottom|auto   where the phone puts its bar of recent apps (LIVI's own default is
#                              bottom, which crowds the icon rows on a 480-line screen)
#   CP_HAND=lhd|rhd            driving side; the phone puts a side dock on the driver's side
#                              (the default only: ui-settings.conf's hand= line wins)
#   CP_INPUT=knob|touch        the car's main input, told to the phone (carPlayPrimaryInput)
CP_DOCK=${CP_DOCK:-side}
CP_HAND=${CP_HAND:-lhd}
case "$CP_HAND" in lhd) hand=0 ;; rhd) hand=1 ;; *) echo "carplay-config: CP_HAND must be lhd or rhd" >&2; exit 2 ;; esac
case "$CP_DOCK" in side|bottom|auto) ;; *) echo "carplay-config: CP_DOCK must be side, bottom or auto" >&2; exit 2 ;; esac
CP_INPUT=${CP_INPUT:-knob}
case "$CP_INPUT" in knob|touch) ;; *) echo "carplay-config: CP_INPUT must be knob or touch" >&2; exit 2 ;; esac
CP_DPI=${CP_DPI:-0}
CP_SAFE=${CP_SAFE:-0,0,0,0}
CP_VIEW=${CP_VIEW:-0,0,0,0}
num() { case "$1" in ''|*[!0-9]*) echo "carplay-config: $2 must be whole numbers" >&2; exit 2 ;; esac; }
four() {
	# four CP_SAFE "1,2,3,4" -> sets a b c d
	oldifs=$IFS; IFS=,; set -- "$1" $2; IFS=$oldifs
	[ $# -eq 5 ] || { echo "carplay-config: $1 needs top,bottom,left,right" >&2; exit 2; }
	num "$2" "$1"; num "$3" "$1"; num "$4" "$1"; num "$5" "$1"
	a=$2 b=$3 c=$4 d=$5
}
# ui_settings: the JSON lines ('  "key": value,') for the valid lines of $UI_SETTINGS, in the
# fixed order below; nothing without the file. Only these eight keys and only these values
# (the same list as the UI's settings/kept.rs):
#   autoConn, autoSwitchOnReverse                        true | false
#   appearanceMode                                        auto | day | night
#   audioVolume navVolume voiceAssistantVolume callVolume 0 to 1, at most two decimals
#   hand                                                  0 (left-hand drive) | 1 (right-hand)
# hand is the one key this script also writes itself (from CP_HAND): it is not a JSON line but
# a first line "hand=0" or "hand=1", which the caller takes off and puts in its own place, so
# that config.json never has the key twice.
# Any other key, a value outside that, a line without '=', a file that is not a regular file
# or is longer than 1024 bytes is ignored with a note (stderr and $UI_SETTINGS_LOG) and is
# never an error: a damaged file costs the kept settings, not CarPlay. The last valid line of
# a key counts. The body is a subshell: none of its variables reach the caller, and no exit
# status of it stops the script.
UI_SETTINGS=${UI_SETTINGS:-/newroot/var/lib/openp2000/ui-settings.conf}
UI_SETTINGS_LOG=${UI_SETTINGS_LOG:-/run/p2000-ui-settings.log}
ui_settings() (
	set +eu
	note() {
		echo "carplay-config: ui-settings: $*" >&2
		{ echo "$*" >> "$UI_SETTINGS_LOG"; } 2> /dev/null
	}
	[ -e "$UI_SETTINGS" ] || exit 0
	{ true > "$UI_SETTINGS_LOG"; } 2> /dev/null	# (true, not ":": a failed redirection of a special builtin ends the shell)
	{ [ -f "$UI_SETTINGS" ] && [ -r "$UI_SETTINGS" ]; } || { note "$UI_SETTINGS is not a readable file: ignored"; exit 0; }
	size=$(wc -c < "$UI_SETTINGS" 2> /dev/null | tr -d ' ')
	case "$size" in '' | *[!0-9]*) note "the size of $UI_SETTINGS is unknown: ignored"; exit 0 ;; esac
	[ "$size" -le 1024 ] || { note "$UI_SETTINGS has $size bytes (more than 1024): ignored"; exit 0; }
	autoConn= appearanceMode= audioVolume= navVolume= voiceAssistantVolume= callVolume= hand= autoSwitchOnReverse=
	while IFS= read -r line || [ -n "$line" ]; do
		case "$line" in '' | '#'*) continue ;; esac
		case "$line" in *=*) ;; *) note "a line without = ignored"; continue ;; esac
		k=${line%%=*} v=${line#*=}
		case "$k" in
		autoConn | autoSwitchOnReverse)
			case "$v" in true | false) ;; *) note "$k: not true or false, ignored"; continue ;; esac ;;
		appearanceMode)
			case "$v" in auto | day | night) ;; *) note "$k: not auto, day or night, ignored"; continue ;; esac ;;
		audioVolume | navVolume | voiceAssistantVolume | callVolume)
			case "$v" in 0 | 1 | 0.[0-9] | 0.[0-9][0-9] | 1.0 | 1.00) ;; *) note "$k: not 0 to 1 with at most two decimals, ignored"; continue ;; esac ;;
		hand)
			case "$v" in 0 | 1) ;; *) note "$k: not 0 or 1, ignored"; continue ;; esac ;;
		*)
			case "$k" in '' | *[!A-Za-z0-9_.-]*) note "a line with an unreadable key ignored" ;; *) note "unknown key $k ignored" ;; esac
			continue ;;
		esac
		case "$k" in
		autoConn) autoConn=$v ;;
		appearanceMode) appearanceMode=$v ;;
		audioVolume) audioVolume=$v ;;
		navVolume) navVolume=$v ;;
		voiceAssistantVolume) voiceAssistantVolume=$v ;;
		callVolume) callVolume=$v ;;
		hand) hand=$v ;;
		autoSwitchOnReverse) autoSwitchOnReverse=$v ;;
		esac
	done < "$UI_SETTINGS"
	[ -z "$hand" ] || printf 'hand=%s\n' "$hand"
	[ -z "$autoConn" ] || printf '  "autoConn": %s,\n' "$autoConn"
	[ -z "$appearanceMode" ] || printf '  "appearanceMode": "%s",\n' "$appearanceMode"
	[ -z "$audioVolume" ] || printf '  "audioVolume": %s,\n' "$audioVolume"
	[ -z "$navVolume" ] || printf '  "navVolume": %s,\n' "$navVolume"
	[ -z "$voiceAssistantVolume" ] || printf '  "voiceAssistantVolume": %s,\n' "$voiceAssistantVolume"
	[ -z "$callVolume" ] || printf '  "callVolume": %s,\n' "$callVolume"
	[ -z "$autoSwitchOnReverse" ] || printf '  "autoSwitchOnReverse": %s,\n' "$autoSwitchOnReverse"
	note "applied:${autoConn:+ autoConn=$autoConn}${appearanceMode:+ appearanceMode=$appearanceMode}${audioVolume:+ audioVolume=$audioVolume}${navVolume:+ navVolume=$navVolume}${voiceAssistantVolume:+ voiceAssistantVolume=$voiceAssistantVolume}${callVolume:+ callVolume=$callVolume}${hand:+ hand=$hand}${autoSwitchOnReverse:+ autoSwitchOnReverse=$autoSwitchOnReverse}"
	exit 0
)
# carplay_button: the JSON lines for the phone's button back to the car, from the files the web
# interface writes (webui/src/carplay.c) into $CARPLAY_BUTTON_DIR; nothing without them.
#   carplay-label.conf    one line "label=NAME": 1 to 20 of A-Z a-z 0-9 space . , : ' & + ( ) / ! ? _ -
#                         (no leading or trailing space) -> "oemName"
#   carplay-icon-N.png    N = 120, 180, 256: a PNG (signature, IHDR first) of N x N pixels, at
#                         most 24576 bytes -> "carplayIconN", base64; all three or none
# What does not pass is left out with a note on stderr, never an error (LIVI's defaults stay).
# The picture is not decoded here: the phone gets the bytes as they are, as LIVI gives its own.
# A subshell, like ui_settings.
CARPLAY_BUTTON_DIR=${CARPLAY_BUTTON_DIR:-/newroot/var/lib/openp2000}
carplay_button() (
	set +eu
	note() { echo "carplay-config: carplay button: $*" >&2; }
	d=$CARPLAY_BUTTON_DIR
	f=$d/carplay-label.conf
	if [ -e "$f" ]; then
		line=
		{ [ -f "$f" ] && [ -r "$f" ] && [ "$(wc -c < "$f" | tr -d ' ')" -le 64 ]; } 2> /dev/null && IFS= read -r line < "$f"
		v=${line#label=} ok=1
		case "$line" in label=*) ;; *) ok=0 ;; esac
		case "$v" in '' | ' '* | *' ' | *[!A-Za-z0-9\ .,:\'\&+\(\)/!?_-]*) ok=0 ;; esac
		[ "${#v}" -le 20 ] || ok=0
		if [ "$ok" = 1 ]; then
			printf '  "oemName": "%s",\n' "$v"
			note "name $v"
		else
			note "carplay-label.conf is not one label= line of 1 to 20 allowed characters: ignored"
		fi
	fi
	have=0 good=0
	for n in 120 180 256; do
		f=$d/carplay-icon-$n.png
		[ -e "$f" ] || continue
		have=$((have + 1))
		size=$( { wc -c < "$f" | tr -d ' '; } 2> /dev/null)
		case "$size" in '' | *[!0-9]*) size=0 ;; esac
		head=$( { head -c 24 "$f" | od -An -v -tx1 | tr -d ' \n'; } 2> /dev/null)
		if [ -f "$f" ] && [ "$size" -ge 33 ] && [ "$size" -le 24576 ] &&
			[ "$head" = "89504e470d0a1a0a0000000d49484452$(printf '%08x%08x' "$n" "$n")" ]; then
			good=$((good + 1))
		else
			note "carplay-icon-$n.png is not a $n x $n PNG of at most 24576 bytes"
		fi
	done
	[ "$have" = 0 ] && exit 0
	[ "$good" = 3 ] || { note "the pictures need all three sizes: LIVI's own picture stays"; exit 0; }
	for n in 120 180 256; do
		printf '  "carplayIcon%s": "' "$n"
		base64 < "$d/carplay-icon-$n.png" | tr -d '\n'
		printf '",\n'
	done
	note "own picture (120, 180, 256)"
	exit 0
)
num "$CP_DPI" CP_DPI
four CP_SAFE "$CP_SAFE"; st=$a sb=$b sl=$c sr=$d
four CP_VIEW "$CP_VIEW"; vt=$a vb=$b vl=$c vr=$d
umask 077
src=
for f in $CONFS; do
	[ -s "$f" ] && grep -q '^wpa_passphrase=' "$f" && { src=$f; break; }
done
[ -n "$src" ] || { echo "carplay-config: no wpa_passphrase= line in $CONFS (a raw wpa_psk cannot be given to LIVI)" >&2; exit 1; }
mkdir -p "$(dirname "$OUT")"
chmod 700 "$(dirname "$OUT")"
tmp="$OUT.new.$$"
pw="$OUT.pw.$$"
trap 'rm -f "$tmp" "$pw"' EXIT
# first match, CR removed, JSON-escaped (backslash first, then the double quote), no newline
sed -n 's/^wpa_passphrase=//p' "$src" | head -n 1 | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g' > "$pw"
[ -s "$pw" ] || { echo "carplay-config: empty wpa_passphrase in $src" >&2; exit 1; }
# ap_val KEY: the first KEY= value of the access point's file (never a wpa_* or *password* key)
ap_val() { sed -n "s/^$1=//p" "$src" | head -n 1 | tr -d '\r'; }
mode=$(ap_val hw_mode) ch=$(ap_val channel) n=$(ap_val ieee80211n) ht=$(ap_val ht_capab)
ac=$(ap_val ieee80211ac) vht=$(ap_val vht_oper_chwidth) cc=$(ap_val country_code)
case "$mode" in a) band=5ghz ;; g | b) band=2.4ghz ;; *) band= ;; esac
case "$ch" in '' | 0 | *[!0-9]*) ch= ;; *) [ "$ch" -le 196 ] || ch= ;; esac
width=20
case "$n:$ht" in 1:*'[HT40+]'* | 1:*'[HT40-]'*) width=40 ;; esac
[ "$ac" = 1 ] && [ "$width" = 40 ] && case "$vht" in 1) width=80 ;; 2) width=160 ;; esac
case "$cc" in [A-Z][A-Z]) ;; *) cc= ;; esac
ap_json=
[ -n "$band" ] && ap_json="$ap_json  \"wifiType\": \"$band\",
"
[ -n "$band" ] && [ -n "$ch" ] && ap_json="$ap_json  \"wifiChannel\": $ch,
  \"wifiChannelWidth\": $width,
"
[ -n "$cc" ] && ap_json="$ap_json  \"country\": \"$cc\",
"
# the kept settings (command substitution drops the last newline; an empty result adds nothing);
# a first line hand=0|1 is the driving side, which takes CP_HAND's place
NL='
'
ui_json=$(ui_settings) || ui_json=
first=${ui_json%%"$NL"*}
case "$first" in hand=0 | hand=1) hand=${first#hand=} ui_json=${ui_json#"$first"} ui_json=${ui_json#"$NL"} ;; esac
[ -z "$ui_json" ] || ui_json="$ui_json
"
# the button back to the car (same form)
button_json=$(carplay_button) || button_json=
[ -z "$button_json" ] || button_json="$button_json
"
{
	cat <<'EOT'
{
  "wirelessCpEnabled": true,
  "wirelessAaEnabled": false,
  "wifiInterface": "wlan0",
EOT
	printf '  "wifiPassword": "'
	cat "$pw"
	cat <<'EOT'
",
  "carPlayMfiI2cBus": 0,
  "carPlayMfiPowerGpio": -1,
  "btAdapter": "hci0",
  "carName": "OpenP2000",
  "projectionFps": 60,
EOT
	printf '%s' "$ap_json"
	cat <<EOT
  "carPlayDockPosition": "$CP_DOCK",
  "hand": $hand,
  "carPlayPrimaryInput": "$CP_INPUT",
  "projectionDpi": $CP_DPI,
  "projectionSafeAreaTop": $st,
  "projectionSafeAreaBottom": $sb,
  "projectionSafeAreaLeft": $sl,
  "projectionSafeAreaRight": $sr,
  "projectionViewAreaTop": $vt,
  "projectionViewAreaBottom": $vb,
  "projectionViewAreaLeft": $vl,
  "projectionViewAreaRight": $vr,
EOT
	printf '%s' "$ui_json"
	printf '%s' "$button_json"
	cat <<'EOT'
  "audioInputDevice": "ark_adc",
  "huVolumeLinkSystem": false
}
EOT
} > "$tmp"
mv -f "$tmp" "$OUT"
chmod 600 "$OUT"
echo "carplay-config: wrote $OUT (wifiPassword taken from $src; not shown; access point: ${band:-band ?} channel ${ch:-?} ${width} MHz ${cc:-country ?})"
