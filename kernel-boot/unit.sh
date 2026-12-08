#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Stage kboot tests on the unit over an already authenticated SSH control
# session (~/.ssh/p2000-ctl, root@192.168.43.1). Nothing is written to NAND:
# files go to /tmp (RAM) and are verified by reading them back.
#
# Every subcommand except "check" changes the running unit; the user
# approves each one separately before it runs.
#
#   sh kernel-boot/unit.sh fbinfo                     upload and run the read-only framebuffer layout tool
#   FB=0x..,0x.. sh kernel-boot/unit.sh dry-run       load, validate, print the plan, unload
#   FB=0x..,0x.. sh kernel-boot/unit.sh mark-test     dry run that also paints stripe 1 (magenta)
#   FB=0x..,0x.. sh kernel-boot/unit.sh jump-stock --confirm
#                                                     stop all processes, then boot the stock zImage via kboot
#   FB=0x..,0x.. sh kernel-boot/unit.sh jump-stock-hard --confirm
#                                                     no shutdown: Wi-Fi down, cyan stripe, then kboot shutdown=0
#                                                     (RMMOD_WIFI=1: also stop hostapd and unload the Wi-Fi driver first)
#   WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh jump-419 --confirm
#                                                     like jump-stock-hard with RMMOD_WIFI=1, but boots the
#                                                     diagnostic 4.19 image (build/k419/zImage-diag), which logs
#                                                     to the screen and to a FAT USB stick
#   WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh dry-run-419 stage the diagnostic 4.19 image, print the plan, cancel
#   sh kernel-boot/unit.sh h264-test                  on the 4.19 boot: hardware-decode the test clip onto fb4
#   WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh dry-run-612
#                                                     stage the Linux 6.12 spike and the carry archive, print the plan, cancel
#   WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh jump-612 --confirm
#                                                     like jump-419 but boots the 6.12 spike (build/k612/zImage-spike):
#                                                     USB-stick logging, the unit's access point and SSH on mainline
#                                                     rtw88; power-cycle the unit to return to the stock system
#   sh kernel-boot/unit.sh decoder-612                on the 6.12 spike: upload and load memalloc.ko and hx170dec.ko
#                                                     (HX_CLOCK=1: let hx170dec set the decoder clock gates)
#   sh kernel-boot/unit.sh lcd-612                    on the 6.12 spike: start the ARK LCD driver (not needed after
#                                                     a jump with LCD_BOOT=1, which probes it at boot)
#   sh kernel-boot/unit.sh livi-612                   on the 6.12 spike after lcd-612: run the OpenP2000 Slint UI on the screen
#   sh kernel-boot/unit.sh livi-key Right             send one key to that UI
#   sh kernel-boot/unit.sh root-612                   on the 6.12 spike: check the stick root filesystem (p2000-root.sqsh)
#   sh kernel-boot/unit.sh i2c-612                    on the 6.12 spike: load the I2C modules (MFi chip bus)
#   sh kernel-boot/unit.sh bt-612                     on the 6.12 spike: load the high-speed UART and Bluetooth modules
#   sh kernel-boot/unit.sh hantro-612                 on the 6.12 spike: upload and load the mainline Hantro driver modules
#   sh kernel-boot/unit.sh hantro-test-612            on the 6.12 spike: decode the clip via GStreamer on that driver, compare CRCs
#   sh kernel-boot/unit.sh hantro-show-612            on the 6.12 spike after hantro-612 and lcd-612: decode the clip with
#                                                     h264sl-test on that driver and show it on fb4 without a copy
#                                                     (dmabuf import, k612 patch 0010)
#   sh kernel-boot/unit.sh mcu-log-612                on the 6.12 spike: frames received from the MCU (receive-only)
#   sh kernel-boot/unit.sh h264-test-612              on the 6.12 spike: hardware-decode the test clip, compare
#                                                     every picture's CRC with a software decode
#                                                     (H264_SHOW=1: play it on fb4 instead)
#   sh kernel-boot/unit.sh check                      after a jump: was this boot started by kboot?
#
# CarPlay under 6.12 (k612/research/carplay-bringup.md):
#   WIFI_COUNTRY=AU FB=0x0b400000 sh kernel-boot/unit.sh up-612 --confirm
#                                                     jump-612 --confirm, wait for SSH under 6.12, then carplay-612
#                                                     (waits for the unit's autostart; CP_MANUAL=1: the old Mac-driven steps)
#   sh kernel-boot/unit.sh carplay-612                on a unit running 6.12: modules, console, services, LIVI binaries,
#                                                     config (on the unit), key bridge, livi-core; skips what is done
#   sh kernel-boot/unit.sh carplay-status-612         read-only: processes, session lines (masked), decoded pictures/s,
#                                                     UDP drops, UART overruns, memory
#   sh kernel-boot/unit.sh carplay-stop-612           stop livi-core and the key bridge
#   sh kernel-boot/unit.sh carplay-ui-612            with CarPlay up: run the OpenP2000 UI as a client of the core (leave
#                                                     CarPlay for the home screen and back); carplay-ui-stop-612 undoes it
#   A kernel with the autostart (k612/research/autostart.md) brings the unit up by itself after
#   the jump: UI first, then modules, services and LIVI, with the settings from the stick's
#   p2000-openmmi.conf. carplay-612 (and so up-612) then waits for it, prints what it did and
#   changes only what is asked: LIVI_UPLOAD=1 / UI_UPLOAD=1 (local build uploaded, process
#   restarted), CP_* (config rewritten, LIVI restarted). CP_MANUAL=1 on the jump puts
#   p2000.autostart=0 on the kernel command line and every step is done from here as before.
#   LIVI_UPLOAD=1 carplay-612 uploads the local LIVI build over the image's binaries.
#   CP_DOCK=side|bottom CP_HAND=lhd|rhd CP_DPI=134 CP_SAFE=t,b,l,r CP_VIEW=t,b,l,r carplay-612 set the picture geometry told to the phone
#   (written only when the configuration is written: stop LIVI first with carplay-stop-612).
#   Every ssh call is bounded by a timeout (R_TIMEOUT, UP_TIMEOUT).
#
# FB lists the physical framebuffer addresses (from fbinfo) for the coloured
# progress stripes: 1 magenta (before device shutdown), 2 green (shutdown done
# or skipped), 3 blue (entering soft_restart), 4 yellow (stub running),
# 5 white (jumping). jump-stock-hard also writes a cyan stripe at rows
# 288-319 from userspace once Wi-Fi is down.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SOCK="$HOME/.ssh/p2000-ctl"
HOST=root@192.168.43.1
KO="$HERE/build/kboot.ko"
ZIMAGE="$HERE/build/vendor/zImage"
DIAG="$HERE/build/k419/zImage-diag"
# K612_OUT/K612_IMAGE select another verified 6.12 build with its own modules, e.g. the
# profiling variant: K612_OUT=kernel-boot/build/k612/perf K612_IMAGE=zImage-spike-perf
case "${K612_OUT:-}" in "") K612_OUT="$HERE/build/k612";; /*) ;; *) K612_OUT="$PWD/$K612_OUT";; esac
K612="$K612_OUT/${K612_IMAGE:-zImage-spike}"
# The 6.12 ARK LCD driver does not probe at boot unless LCD_BOOT=1: the boot
# console stays on the firmware framebuffer and "lcd-612" starts the driver
# over SSH, where a fault can be seen (as under 4.19, patch 0003).
LCD612=" ark1668_lcdfb.boot=0"
[ "${LCD_BOOT:-0}" = 1 ] && LCD612=
# oops=panic with no panic timeout: the first kernel exception stops the
# machine with its report left on screen (to photograph) instead of scrolling
# away; the 8x8 font gives 60 text rows, enough for a whole report.
# CP_MANUAL=1: the unit's own start-up (initramfs p2000-autostart: UI, modules, services,
# LIVI; k612/research/autostart.md) is switched off with p2000.autostart=0, and carplay-612
# does every step from the Mac as before.
AUTO612=
[ "${CP_MANUAL:-0}" = 1 ] && AUTO612=" p2000.autostart=0"
CL612="console=tty0 loglevel=8 rdinit=/init oops=panic fbcon=font:VGA8x8 cfg80211.ieee80211_regdom=${WIFI_COUNTRY:-}$LCD612$AUTO612"
CARRY="$HERE/k419/carry.sh"
FBINFO="$HERE/build/fbinfo"
STRIPE="$HERE/build/stripe-cyan.raw"
DIR=/tmp/kboot

die() { echo "unit.sh: $*" >&2; exit 1; }
H264="$HERE/build/k419/h264"
M612="$K612_OUT/modules"
# Every ssh call is bounded: a read once hung and blocked a whole session. macOS has no
# timeout(1), so perl's alarm kills the ssh client (the control master keeps the link);
# ServerAlive* only matter if a call ever makes its own connection. R/RT run a remote
# command (stdin closed, 90 s by default or R_TIMEOUT, RT takes the seconds first),
# UP sends the caller's stdin (an upload, 300 s or UP_TIMEOUT).
if command -v perl >/dev/null 2>&1; then
  tmo() {
    _s=$1; shift; _rc=0
    perl -e 'alarm shift; exec @ARGV or exit 127' "$_s" "$@" || _rc=$?
    [ "$_rc" = 142 ] && echo "unit.sh: ssh call timed out after ${_s}s" >&2
    return $_rc
  }
else
  tmo() { shift; "$@"; }
fi
SSH() { _to=$1; shift; tmo "$_to" ssh -F /dev/null -o BatchMode=yes -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -S "$SOCK" "$HOST" "$@"; }
RT() { _t=$1; shift; SSH "$_t" "$@" < /dev/null; }
R() { RT "${R_TIMEOUT:-90}" "$@"; }
UP() { SSH "${UP_TIMEOUT:-300}" "$@"; }
tmo 10 ssh -F /dev/null -S "$SOCK" -O check "$HOST" 2>/dev/null || die "no authenticated SSH session at $SOCK (log in again to create the control session)"

put() {
  name=$(basename "$1")
  R "mkdir -p $DIR"
  UP "cat > $DIR/$name" < "$1"
  want=$(shasum -a 256 "$1" | cut -d' ' -f1)
  got=$(R "cat $DIR/$name" | shasum -a 256 | cut -d' ' -f1)
  [ "$want" = "$got" ] || die "$name read-back hash mismatch"
  echo "uploaded $name $want"
}

# The H.264 test pack (k419/h264/build.sh) to /tmp/h264, each file read back.
put_h264() {
  [ -f "$H264/MANIFEST.sha256" ] || die "run kernel-boot/k419/h264/build.sh first"
  (cd "$H264" && find . -type f ! -name MANIFEST.sha256 | sort) | while read -r f; do
    d=/tmp/h264/${f#./}
    R "mkdir -p ${d%/*}"
    UP "cat > $d" < "$H264/$f"
    want=$(shasum -a 256 "$H264/$f" | cut -d' ' -f1)
    got=$(R "cat $d" | shasum -a 256 | cut -d' ' -f1)
    [ "$want" = "$got" ] || die "$f read-back hash mismatch"
    echo "uploaded $f $want"
  done
}

# Module steps of the 6.12 spike, shared by the single commands and carplay-612.
# mods_612 GROUP: the directory on the unit to insmod GROUP from. A kernel with the
# autostart carries its own groups in its initramfs (/lib/modules/p2000/GROUP, freed
# once the autostart has loaded them); they are used when their SHA256SUMS equal this
# build's files, so no upload is needed and no other build's module can be loaded.
# Otherwise the group is uploaded to $DIR as before.
mods_612() {
  _g=$1
  _want=$(cd "$M612/$_g" && for m in $(cat load-order.txt); do shasum -a 256 "$m"; done)
  _have=$(R "cd /lib/modules/p2000/$_g 2>/dev/null && sha256sum -c SHA256SUMS >/dev/null 2>&1 && cat SHA256SUMS" 2>/dev/null) || _have=
  if [ -n "$_have" ] && [ "$_have" = "$_want" ]; then
    echo "      $_g: modules from the kernel's own initramfs (same files as $M612/$_g)" >&2
    echo "/lib/modules/p2000/$_g"
    return 0
  fi
  for m in $(cat "$M612/$_g/load-order.txt"); do put "$M612/$_g/$m" >&2; done
  echo "$DIR"
}
lcd_612() {
  case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
  R 'for f in /sys/class/graphics/fb*; do echo "before: ${f##*/} $(cat $f/name)"; done; echo 1 > /sys/module/ark1668_lcdfb/parameters/start; echo start_status=$?; sleep 2; for f in /sys/class/graphics/fb*; do echo "after: ${f##*/} $(cat $f/name) $(cat $f/virtual_size)"; done; grep -i lcd /proc/interrupts; dmesg | grep -iE "lcdfb|ark1668|fbcon|simple-framebuffer|aperture|Oops|BUG|WARNING" | tail -n 20' || true
}
hantro_612() {
  case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
  grep -q '^VERIFIED$' "$K612_OUT/verify.txt" || die "build/k612/verify.txt is not VERIFIED"
  R 'grep -q "^hx170dec " /proc/modules' && die "hx170dec is loaded; rmmod hx170dec first (one decoder driver at a time)"
  _md=$(mods_612 media) || die "media: module upload failed"
  R "for m in $(tr '\n' ' ' < "$M612/media/load-order.txt"); do grep -q \"^\$(echo \${m%.ko} | tr - _) \" /proc/modules || insmod $_md/\$m || { echo \"insmod \$m FAILED\"; break; }; done; dmesg | grep -iE 'hantro|vdec|media|Oops|BUG' | tail -n 12; ls -l /dev/video* /dev/media* 2>&1; grep -E 'vdec|hantro' /proc/interrupts" || true
}
group_612() {
  G=$1
  case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
  grep -q '^VERIFIED$' "$K612_OUT/verify.txt" || die "build/k612/verify.txt is not VERIFIED"
  case $G in bt|i2c|audio) _md=$(mods_612 "$G") || die "$G: module upload failed";; *) for m in $(cat "$M612/$G/load-order.txt"); do put "$M612/$G/$m"; done; _md=$DIR;; esac
  R "for m in $(tr '\n' ' ' < "$M612/$G/load-order.txt"); do grep -q \"^\$(echo \${m%.ko} | tr - _) \" /proc/modules || insmod $_md/\$m || { echo \"insmod \$m FAILED\"; break; }; done; dmesg | grep -iE 'i2c|designware|imx|ttymxc|serial|bluetooth|hci|rtl|RTL|dma|snd|asoc|ark1668-i2s|sddac|sdadc|Oops|BUG|WARN' | tail -n 25; ls -l /dev/i2c-* /dev/ttymxc* /dev/snd 2>&1; ls /sys/class/bluetooth 2>/dev/null; cat /proc/asound/cards 2>/dev/null" || true
}

# ---- CarPlay bring-up under 6.12 (carplay-612, carplay-status-612, carplay-stop-612, up-612) ----
# k612/research/carplay-bringup.md. On-unit helper scripts live in k612/rootfs/outer.
OUTER="$HERE/k612/rootfs/outer"
FINDBINS="$HERE/k612/rootfs/find-bins.sh"
CPBINS="livi-core livi-helperd livi-gst-host openp2000-keys"

cp_step() { echo "[$1/8] $2"; }

# cp_have GROUP: is that module group already working on the unit? (its device exists)
cp_have() {
  case $1 in
    lcd) case "$(R 'cat /sys/class/graphics/fb0/name 2>/dev/null' 2>/dev/null)" in *lcd*) return 0;; esac; return 1;;
    hantro) R 'grep -q "^hantro_vpu " /proc/modules' 2>/dev/null;;
    audio) R 'grep -q SDDAC /proc/asound/cards 2>/dev/null' 2>/dev/null;;
    bt) R '[ -e /sys/class/bluetooth/hci0 ]' 2>/dev/null;;
    i2c) R '[ -e /dev/i2c-0 ]' 2>/dev/null;;
  esac
}

# cp_load GROUP COMMAND...: run the module step unless the group is already loaded
cp_load() {
  _g=$1; shift
  if cp_have "$_g"; then echo "      $_g: already loaded, skipped"; return 0; fi
  _out=$("$@" 2>&1) || { printf '%s\n' "$_out" | tail -n 25 >&2; die "$_g: the module step failed"; }
  case $_out in *FAILED*) printf '%s\n' "$_out" | tail -n 25 >&2; die "$_g: a module failed to load";; esac
  _i=0
  until cp_have "$_g"; do
    _i=$((_i + 1))
    [ "$_i" -le 10 ] || { printf '%s\n' "$_out" | tail -n 25 >&2; die "$_g: modules loaded but the device did not appear"; }
    sleep 1
  done
  echo "      $_g: loaded"
}

# cp_bins: the four LIVI binaries are in the stick root image (/opt/openp2000); upload them
# when missing, or all of them from the local build with LIVI_UPLOAD=1 (overlay copy in RAM)
cp_bins() {
  _have=$(R 'for b in livi-core livi-helperd livi-gst-host openp2000-keys; do [ -x /newroot/opt/openp2000/$b ] && echo $b; done' | tr '\n' ' ')
  _local=$(sh "$FINDBINS")
  _miss=
  for b in $CPBINS; do case " $_have " in *" $b "*) ;; *) _miss="$_miss $b";; esac; done
  if [ -z "$_miss" ] && [ "${LIVI_UPLOAD:-0}" != 1 ]; then
    echo "      binaries: in the stick root image"
    R 'cat /newroot/opt/openp2000/MANIFEST.sha256 2>/dev/null' | cut -c1-12,65- | sed 's/^/        manifest /' || true
    if [ -n "$_local" ]; then
      for b in $CPBINS; do
        [ -f "$_local/$b" ] || continue
        _w=$(shasum -a 256 "$_local/$b" | cut -d' ' -f1)
        R 'cat /newroot/opt/openp2000/MANIFEST.sha256 2>/dev/null' | grep -q "^$_w  $b\$" ||
          echo "      note: $b differs from the local build in $_local; rebuild the image (k612/rootfs/build.sh) or run with LIVI_UPLOAD=1"
      done
    fi
    return 0
  fi
  [ -n "$_local" ] || die "binaries missing on the unit ($_miss) and none found locally (set OPENP2000_BINS)"
  _list=$_miss
  [ "${LIVI_UPLOAD:-0}" = 1 ] && _list=$CPBINS
  R 'mkdir -p /newroot/opt/openp2000'
  for b in $_list; do
    [ -f "$_local/$b" ] || die "$_local/$b not found"
    UP "cat > /newroot/opt/openp2000/.$b.new" < "$_local/$b"
    _w=$(shasum -a 256 "$_local/$b" | cut -d' ' -f1)
    _g=$(R "cat /newroot/opt/openp2000/.$b.new" | shasum -a 256 | cut -d' ' -f1)
    [ "$_w" = "$_g" ] || die "$b read-back hash mismatch"
    R "chmod 755 /newroot/opt/openp2000/.$b.new && mv -f /newroot/opt/openp2000/.$b.new /newroot/opt/openp2000/$b"
    echo "      uploaded $b $_w"
  done
}

carplay_ui_612() {
  # On a unit with CarPlay brought up by carplay-612: run the OpenP2000 Slint UI on fb0 as
  # a client of the running core (--core), so CarPlay can be left for the home screen and
  # entered again (k612/research/livi-ui-carplay-switch.md, stage 1). The UI reads the key
  # FIFO itself, so the key bridge is stopped; headlight night mode pauses with it.
  # Undo with carplay-ui-stop-612. Uploads to RAM only.
  case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
  R 'pidof livi-core >/dev/null' || die "livi-core is not running; run carplay-612 first"
  UI=${OPENP2000_UI:-$(dirname "$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir)")/.local/mrlivi-build/artifacts/openp2000-ui-armv7}
  [ -f "$UI" ] || die "OpenP2000 UI binary not found at $UI (set OPENP2000_UI)"
  R 'killall openp2000-ui 2>/dev/null; mkdir -p /tmp/openp2000-ui; rm -f /tmp/openp2000-ui/openp2000-ui'
  want=$(shasum -a 256 "$UI" | cut -d' ' -f1)
  # The image's copy costs no RAM; an uploaded one holds its size in tmpfs. Upload only when
  # the image has none or another build (UI_UPLOAD=1 forces it).
  if [ "${UI_UPLOAD:-0}" != 1 ] && R 'cat /newroot/opt/openp2000/MANIFEST.sha256 2>/dev/null' | grep -q "^$want  openp2000-ui\$"; then
    UIEXE=/newroot/opt/openp2000/openp2000-ui
    echo "openp2000-ui: the stick image's copy ($want)"
  else
    UP 'cat > /tmp/openp2000-ui/openp2000-ui && chmod 700 /tmp/openp2000-ui/openp2000-ui' < "$UI"
    got=$(R 'cat /tmp/openp2000-ui/openp2000-ui' | shasum -a 256 | cut -d' ' -f1)
    [ "$want" = "$got" ] || die "openp2000-ui read-back hash mismatch"
    UIEXE=/tmp/openp2000-ui/openp2000-ui
    echo "uploaded openp2000-ui $want"
  fi
  R 'for p in $(pidof openp2000-keys); do kill $p; done; sleep 1; cd /tmp/openp2000-ui; (LIVI_CORE_SOCKET=/newroot/run/user/0/livi/core.sock '"$UIEXE"' --width 1280 --height 480 --output /tmp/openp2000-ui/out --framebuffer /dev/fb0 --core <> /run/p2000-keys > /tmp/openp2000-ui/log 2>&1 &); sleep 4; pidof openp2000-ui >/dev/null || { tail -n 5 /tmp/openp2000-ui/log; exit 1; }; tail -n 5 /tmp/openp2000-ui/log | cut -c1-200' || die "the UI did not stay up"
}

# auto_612: does this boot run its own start-up? Yes when the kernel has p2000-autostart
# and neither CP_MANUAL=1, p2000.autostart=0 nor the stick's p2000-autostart.off turns it
# off. Waits (at most 15 s) for init to have started it once the stick root is up.
auto_612() {
  [ "${CP_MANUAL:-0}" = 1 ] && return 1
  R '[ -x /bin/p2000-autostart ] && ! grep -q "p2000.autostart=0" /proc/cmdline && [ ! -e /mnt/p2000-autostart.off ]' 2>/dev/null || return 1
  _i=0
  until R '[ -f /run/p2000-autostart.status ]' 2>/dev/null; do
    _i=$((_i + 1)); [ "$_i" -le 5 ] || return 1
    sleep 3
  done
}

# carplay_auto_612: the unit brings itself up; wait for it (AS_WAIT, 240 s), print what it did,
# then only what was asked for from here: LIVI_UPLOAD=1 (local LIVI build, then LIVI restarted),
# CP_* settings (config rewritten with them, LIVI restarted), UI_UPLOAD=1 (local UI build,
# UI restarted). The settings on the unit come from the stick's p2000-openmmi.conf; CP_*
# given here override them for this boot only.
carplay_auto_612() {
  echo "[auto] the unit runs its own start-up (p2000-autostart); waiting for it"
  _t0=$(date +%s)
  until R 'grep -q " done " /run/p2000-autostart.status' 2>/dev/null; do
    [ $(($(date +%s) - _t0)) -le "${AS_WAIT:-240}" ] || { R 'cat /run/p2000-autostart.status; tail -n 20 /var/log/p2000-autostart.log' || true; die "the autostart did not finish in ${AS_WAIT:-240} s"; }
    sleep 3
  done
  R 'sed "s/^/      /" /run/p2000-autostart.status; echo "      settings: $(cat /run/p2000-openmmi.conf 2>/dev/null)"' || true
  _restart=0
  if [ "${LIVI_UPLOAD:-0}" = 1 ]; then
    cp_step 5 "LIVI binaries (LIVI_UPLOAD=1)"
    cp_bins
    _restart=1
  fi
  if [ -n "${CP_DOCK:-}${CP_HAND:-}${CP_DPI:-}${CP_SAFE:-}${CP_VIEW:-}${CP_INPUT:-}" ]; then
    cp_step 6 "LIVI configuration with the CP_* settings given here (this boot only)"
    # what the unit runs with, as defaults for what is not given here (known keys only)
    for _w in $(R 'cat /run/p2000-openmmi.conf 2>/dev/null' 2>/dev/null); do
      case $_w in
        CP_HAND=*) : "${CP_HAND:=${_w#*=}}";; CP_DOCK=*) : "${CP_DOCK:=${_w#*=}}";; CP_DPI=*) : "${CP_DPI:=${_w#*=}}";;
        CP_SAFE=*) : "${CP_SAFE:=${_w#*=}}";; CP_VIEW=*) : "${CP_VIEW:=${_w#*=}}";; CP_INPUT=*) : "${CP_INPUT:=${_w#*=}}";;
      esac
    done
    put "$OUTER/carplay-config.sh" > /dev/null
    R "CP_DOCK=${CP_DOCK:-side} CP_HAND=${CP_HAND:-lhd} CP_DPI=${CP_DPI:-0} CP_SAFE=${CP_SAFE:-0,0,0,0} CP_VIEW=${CP_VIEW:-0,0,0,0} CP_INPUT=${CP_INPUT:-knob} sh $DIR/carplay-config.sh" || die "writing the LIVI configuration failed"
    _restart=1
  fi
  if [ "$_restart" = 1 ]; then
    cp_step 8 "restart LIVI"
    RT 120 'p2000-root openp2000-carplay restart' || die "openp2000-carplay restart failed (p2000-root openp2000-carplay logs)"
    sleep 3
  fi
  R 'p2000-root openp2000-carplay status' || true
}

carplay_612() {
  cp_step 1 "unit and stick root"
  case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike (run up-612 --confirm or jump-612 first)";; esac
  _i=0
  until R '[ -f /newroot/etc/p2000-root ]'; do
    _i=$((_i + 1))
    [ "$_i" -le 15 ] || die "the stick root is not mounted (p2000-root.sqsh on the stick?)"
    sleep 2
  done
  echo "      $(R 'uname -r; cat /newroot/etc/p2000-root')" | tr '\n' ' '; echo
  if auto_612; then AUTO=1; carplay_auto_612; return 0; fi
  AUTO=0
  [ "${CP_MANUAL:-0}" = 1 ] || echo "      no autostart on this boot (older kernel, p2000.autostart=0 or p2000-autostart.off): every step from here"
  [ -f "$OUTER/carplay-outer.sh" ] && [ -f "$OUTER/carplay-config.sh" ] || die "missing $OUTER/carplay-outer.sh or carplay-config.sh"

  cp_step 2 "kernel modules (skipped when already loaded)"
  cp_load lcd lcd_612
  cp_load hantro hantro_612
  cp_load audio group_612 audio
  cp_load bt group_612 bt
  cp_load i2c group_612 i2c

  cp_step 3 "console quiet, fbcon unbound and screen cleared, network buffers, host name"
  put "$OUTER/carplay-outer.sh" > /dev/null
  R "RMEM_WORKAROUND=${RMEM_WORKAROUND:-0} sh $DIR/carplay-outer.sh prep" || die "console/network preparation failed"

  cp_step 4 "services in the stick root (D-Bus, bluetoothd, Avahi, PipeWire)"
  _down=$(R 'p2000-root openp2000-services status 2>&1 | grep -c "not running"' || true)
  if [ "$_down" = 0 ]; then
    echo "      all running, skipped"
  else
    RT 120 'p2000-root openp2000-services start 2>&1 | tail -n 12' || die "openp2000-services start failed"
  fi

  cp_step 5 "LIVI binaries"
  cp_bins

  cp_step 6 "LIVI configuration (written on the unit; the passphrase never leaves it)"
  if R 'pidof livi-core >/dev/null && [ -s /newroot/root/.config/LIVI/config.json ]'; then
    echo "      livi-core is running with a configuration: kept"
  else
    put "$OUTER/carplay-config.sh" > /dev/null
    R "CP_DOCK=${CP_DOCK:-side} CP_HAND=${CP_HAND:-lhd} CP_DPI=${CP_DPI:-0} CP_SAFE=${CP_SAFE:-0,0,0,0} CP_VIEW=${CP_VIEW:-0,0,0,0} sh $DIR/carplay-config.sh" || die "writing the LIVI configuration failed"
  fi

  cp_step 7 "key bridge: FIFO into the stick root, listener map"
  R "sh $DIR/carplay-outer.sh keys" || die "key bridge preparation failed"

  cp_step 8 "start livi-core and the key bridge"
  RT 120 'p2000-root openp2000-carplay start' || die "openp2000-carplay start failed (p2000-root openp2000-carplay logs)"
  sleep 3
  R 'p2000-root openp2000-carplay status' || true
  echo "carplay-612 done. Pair/connect the phone; check with: sh kernel-boot/unit.sh carplay-status-612"
}

carplay_status_612() {
  case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
  echo "== processes, session, memory (in the stick root)"
  RT 60 'p2000-root openp2000-carplay status' || true
  put "$OUTER/carplay-outer.sh" > /dev/null
  echo "== decoder, UDP, UART (takes 5 s)"
  RT 30 "sh $DIR/carplay-outer.sh stats" || true
}

upload() {
  [ -f "$KO" ] && [ -f "$ZIMAGE" ] || die "run kernel-boot/build.sh first"
  grep -q '^VERIFIED$' "$HERE/build/verify.txt" || die "build/verify.txt is not VERIFIED"
  put "$KO"
  put "$ZIMAGE"
}

# The vendor kernel lacks KALLSYMS_ALL, so the machine type (4200, ARK1680)
# and the current command line (minus any earlier kboot=1) are passed explicitly.
# BusyBox insmod quotes values containing spaces itself; do not add quotes.
FBARG=
[ -n "${FB:-}" ] && FBARG="fb=$FB"
# Regulatory country for the 4.19 Wi-Fi driver (two capital letters, e.g. AU).
# The chip's EFUSE only says "worldwide", under which this driver version
# allows no access point on 5 GHz; the stock system runs on channel 36.
WIFI_COUNTRY=${WIFI_COUNTRY:-}
# LCD_BOOT=0: do not probe the 4.19 LCD driver at boot; start it later over SSH
# with: echo 1 > /sys/module/ark1668_lcdfb/parameters/start
LCDARG=
[ "${LCD_BOOT:-1}" = 0 ] && LCDARG=" ark1668_lcdfb.boot=0"
case "${1:-}" in dry-run-419|jump-419|dry-run-612|jump-612|up-612)
  case "$WIFI_COUNTRY" in [A-Z][A-Z]) ;; *) die "set WIFI_COUNTRY to the unit's two-letter country code (e.g. WIFI_COUNTRY=AU)";; esac;;
esac
ARGS="image=$DIR/zImage mach=4200 \"cmdline=\$CL\" extra=kboot=1 $FBARG"
GETCL='CL=$(sed "s/ kboot=1//g" /proc/cmdline)'

case "${1:-}" in
  fbinfo)
    [ -f "$FBINFO" ] || die "run kernel-boot/build.sh first"
    put "$FBINFO"
    R "chmod 700 $DIR/fbinfo && $DIR/fbinfo"
    ;;
  dry-run|mark-test)
    upload
    extra_arg=
    [ "$1" = mark-test ] && { [ -n "$FBARG" ] || die "mark-test needs FB=..."; extra_arg=mark_test=1; }
    R "$GETCL; insmod $DIR/kboot.ko $ARGS $extra_arg; echo insmod_status=\$?; dmesg | grep kboot:" || true
    R "grep -c '^kboot ' /proc/modules || true"
    ;;
  dry-run-419)
    # Stage the diagnostic 4.19 image and the carry archive exactly as
    # jump-419 would, then cancel and delete the archive.
    [ -f "$KO" ] && [ -f "$DIAG" ] || die "run kernel-boot/build.sh and kernel-boot/k419/build.sh first"
    grep -q '^VERIFIED$' "$HERE/build/verify.txt" || die "build/verify.txt is not VERIFIED"
    grep -q '^VERIFIED$' "$HERE/build/k419/verify.txt" || die "build/k419/verify.txt is not VERIFIED"
    put "$KO"
    put "$DIAG"
    put "$CARRY"
    CL419="console=tty0 loglevel=8 clk_ignore_unused rdinit=/init rtl8811cu.rtw_country_code=$WIFI_COUNTRY$LCDARG"
    R "chmod 700 $DIR; sh $DIR/carry.sh $DIR/carry.cpio && insmod $DIR/kboot.ko image=$DIR/zImage-diag initrd=$DIR/carry.cpio mach=4200 \"cmdline=$CL419\" extra=kboot=1 $FBARG; echo insmod_status=\$?; rm -f $DIR/carry.cpio; dmesg | grep kboot: | tail -n 12" || true
    R "grep -c '^kboot ' /proc/modules || true; ls $DIR"
    ;;
  dry-run-612)
    # Stage the 6.12 spike exactly as jump-612 would (kboot validates and
    # prints its plan), then cancel.
    [ -f "$KO" ] && [ -f "$K612" ] || die "run kernel-boot/build.sh and kernel-boot/k612/build.sh first"
    grep -q '^VERIFIED$' "$HERE/build/verify.txt" || die "build/verify.txt is not VERIFIED"
    grep -q '^VERIFIED$' "$K612_OUT/verify.txt" || die "build/k612/verify.txt is not VERIFIED"
    put "$KO"
    put "$K612"
    put "$CARRY"
    R "chmod 700 $DIR; sh $DIR/carry.sh $DIR/carry.cpio && insmod $DIR/kboot.ko image=$DIR/$(basename "$K612") initrd=$DIR/carry.cpio mach=4200 \"cmdline=$CL612\" extra=kboot=1 $FBARG; echo insmod_status=\$?; rm -f $DIR/carry.cpio; dmesg | grep kboot: | tail -n 12" || true
    R "grep -c '^kboot ' /proc/modules || true; ls $DIR"
    ;;
  jump-612)
    [ "${2:-}" = "--confirm" ] || die "jump-612 needs --confirm (the unit jumps to the Linux 6.12 spike)"
    [ -n "$FBARG" ] || die "jump-612 needs FB=..."
    [ -f "$KO" ] && [ -f "$K612" ] || die "run kernel-boot/build.sh and kernel-boot/k612/build.sh first"
    grep -q '^VERIFIED$' "$HERE/build/verify.txt" || die "build/verify.txt is not VERIFIED"
    grep -q '^VERIFIED$' "$K612_OUT/verify.txt" || die "build/k612/verify.txt is not VERIFIED"
    python3 -c "import sys;sys.stdout.buffer.write(bytes((0xff,0xff,0x00,0xff))*1280*32)" > "$STRIPE"
    put "$KO"
    put "$K612"
    put "$CARRY"
    put "$STRIPE"
    # Gate: kboot must accept exactly these files in a dry run first (it can
    # fail, e.g. no contiguous memory for the image); nothing is torn down then.
    R "chmod 700 $DIR; sh $DIR/carry.sh $DIR/carry.cpio && insmod $DIR/kboot.ko image=$DIR/$(basename "$K612") initrd=$DIR/carry.cpio mach=4200 \"cmdline=$CL612\" extra=kboot=1 $FBARG; rm -f $DIR/carry.cpio; dmesg | grep kboot: | tail -n 3" 2>&1 | tee /dev/stderr | grep -q 'dry run complete' || die "dry run failed; not jumping (Wi-Fi untouched)"
    # Same steps as jump-419: build the carry archive (SSH identity, access
    # point setup, a fresh seed) while wlan0 still has its address, release the
    # Wi-Fi chip, mark the screen, jump without device shutdown with the
    # archive as initrd. The 6.12 command line is fixed.
    WIFI='killall hostapd hostapd.vendor udhcpd; sleep 1; ifconfig wlan0 down; rmmod wlan_rtl8821cu'
    R "chmod 700 $DIR; sh $DIR/carry.sh $DIR/carry.cpio" || die "carry archive failed; nothing was started"
    R "sync; (sleep 1; $WIFI; dd if=$DIR/stripe-cyan.raw of=/dev/fb0 bs=5120 seek=288 2>/dev/null; dd if=$DIR/stripe-cyan.raw of=/dev/fb0 bs=5120 seek=768 2>/dev/null; sync; insmod $DIR/kboot.ko image=$DIR/$(basename "$K612") initrd=$DIR/carry.cpio mach=4200 \"cmdline=$CL612\" extra=kboot=1 $FBARG shutdown=0 go=1; rm -f $DIR/carry.cpio) </dev/null >/dev/null 2>&1 &" || true
    echo "jump started; Wi-Fi drops at once. Expect the stripes, the 6.12 console with a heartbeat line every 6 s, then the same network and SSH host back under 6.12 (mainline rtw88)."
    ;;
  jump-install)
    # Rehearsal of the INSTALL image before flashing it (k612/install/REHEARSAL.md):
    # as jump-612, but build/k612/install/zImage-install with NO carry archive and
    # NO initrd, as a cold start from U-Boot has none (the kernel ignores kboot's
    # ATAGs and cmdline=: CONFIG_ARM_ATAG_DTB_COMPAT off, CMDLINE_FORCE). No Wi-Fi
    # or SSH afterwards: read the stick's p2000-diag/runN/ and power-cycle.
    [ "${2:-}" = "--confirm" ] || die "jump-install needs --confirm (the unit jumps to the 6.12 install image; no Wi-Fi or SSH afterwards)"
    [ -n "$FBARG" ] || die "jump-install needs FB=..."
    KI="$HERE/build/k612/install/zImage-install"
    [ -f "$KO" ] && [ -f "$KI" ] || die "run kernel-boot/build.sh and kernel-boot/k612/install/build.sh first"
    grep -q '^VERIFIED$' "$HERE/build/verify.txt" || die "build/verify.txt is not VERIFIED"
    grep -q '^VERIFIED$' "$HERE/build/k612/install/verify.txt" || die "build/k612/install/verify.txt is not VERIFIED"
    python3 -c "import sys;sys.stdout.buffer.write(bytes((0xff,0xff,0x00,0xff))*1280*32)" > "$STRIPE"
    put "$KO"
    put "$KI"
    put "$STRIPE"
    R "chmod 700 $DIR; insmod $DIR/kboot.ko image=$DIR/zImage-install mach=4200 \"cmdline=$CL612\" extra=kboot=1 $FBARG; dmesg | grep kboot: | tail -n 3" 2>&1 | tee /dev/stderr | grep -q 'dry run complete' || die "dry run failed; not jumping (Wi-Fi untouched)"
    WIFI='killall hostapd hostapd.vendor udhcpd; sleep 1; ifconfig wlan0 down; rmmod wlan_rtl8821cu'
    R "sync; (sleep 1; $WIFI; dd if=$DIR/stripe-cyan.raw of=/dev/fb0 bs=5120 seek=288 2>/dev/null; dd if=$DIR/stripe-cyan.raw of=/dev/fb0 bs=5120 seek=768 2>/dev/null; sync; insmod $DIR/kboot.ko image=$DIR/zImage-install mach=4200 \"cmdline=$CL612\" extra=kboot=1 $FBARG shutdown=0 go=1) </dev/null >/dev/null 2>&1 &" || true
    echo "jump started; Wi-Fi drops for good. Expect the cyan stripes, a green stripe, the 6.12 console, then power-cycle and read p2000-diag/runN/coldboot.txt on the stick."
    ;;
  jump-stock)
    [ "${2:-}" = "--confirm" ] || die "jump-stock needs --confirm (the unit shuts down and reboots through kboot)"
    upload
    # Mirror BusyBox reboot: stop every process (TERM, then KILL) before the
    # kernel shutdown path, so no driver is shut down under an active user.
    # killall5 spares its own session, so this detached shell survives it.
    R "sync; $GETCL; (sleep 2; killall5 -15; sleep 3; killall5 -9; sleep 1; sync; insmod $DIR/kboot.ko $ARGS go=1) </dev/null >/dev/null 2>&1 &" || true
    echo "jump started; the SSH session will drop. Note which coloured stripes are visible, then reconnect and run: sh kernel-boot/unit.sh check"
    ;;
  jump-stock-hard)
    [ "${2:-}" = "--confirm" ] || die "jump-stock-hard needs --confirm (the unit jumps through kboot without device shutdown)"
    [ -n "$FBARG" ] || die "jump-stock-hard needs FB=..."
    # 32 opaque cyan rows of 1280 ARGB pixels (stride 5120), for /dev/fb0.
    python3 -c "import sys;sys.stdout.buffer.write(bytes((0xff,0xff,0x00,0xff))*1280*32)" > "$STRIPE"
    upload
    put "$STRIPE"
    # No killall: MsnCoreApp keeps the MCU link alive until the jump. Stop
    # Wi-Fi receive DMA, mark it on screen (both halves of fb0), then jump
    # without kernel_restart_prepare(), whose device shutdown hung before.
    # RMMOD_WIFI=1 also stops hostapd and unloads the Realtek driver, which
    # powers the chip down, so the new boot starts it from scratch. The cyan
    # stripe is written only after that returns.
    WIFI='ifconfig wlan0 down'
    [ "${RMMOD_WIFI:-0}" = 1 ] && WIFI='killall hostapd hostapd.vendor udhcpd; sleep 1; ifconfig wlan0 down; rmmod wlan_rtl8821cu'
    R "sync; $GETCL; (sleep 1; $WIFI; dd if=$DIR/stripe-cyan.raw of=/dev/fb0 bs=5120 seek=288 2>/dev/null; dd if=$DIR/stripe-cyan.raw of=/dev/fb0 bs=5120 seek=768 2>/dev/null; sync; insmod $DIR/kboot.ko $ARGS shutdown=0 go=1) </dev/null >/dev/null 2>&1 &" || true
    echo "jump started; Wi-Fi drops at once. Note the stripes (cyan low, then magenta/green/blue/yellow/white at the top), then reconnect and run: sh kernel-boot/unit.sh check"
    ;;
  jump-419)
    [ "${2:-}" = "--confirm" ] || die "jump-419 needs --confirm (the unit jumps to the diagnostic 4.19 kernel)"
    [ -n "$FBARG" ] || die "jump-419 needs FB=..."
    [ -f "$KO" ] && [ -f "$DIAG" ] || die "run kernel-boot/build.sh and kernel-boot/k419/build.sh first"
    grep -q '^VERIFIED$' "$HERE/build/verify.txt" || die "build/verify.txt is not VERIFIED"
    grep -q '^VERIFIED$' "$HERE/build/k419/verify.txt" || die "build/k419/verify.txt is not VERIFIED"
    python3 -c "import sys;sys.stdout.buffer.write(bytes((0xff,0xff,0x00,0xff))*1280*32)" > "$STRIPE"
    put "$KO"
    put "$DIAG"
    put "$CARRY"
    put "$STRIPE"
    # Build the carry archive (the unit's SSH identity, access point setup and
    # a fresh seed) in RAM while wlan0 still has its address, then the same
    # pre-jump steps as RMMOD_WIFI=1 jump-stock-hard: release the Wi-Fi chip,
    # mark it on screen, jump without device shutdown with the archive as
    # initrd. The 4.19 command line is fixed, not inherited.
    CL419="console=tty0 loglevel=8 clk_ignore_unused rdinit=/init rtl8811cu.rtw_country_code=$WIFI_COUNTRY$LCDARG"
    WIFI='killall hostapd hostapd.vendor udhcpd; sleep 1; ifconfig wlan0 down; rmmod wlan_rtl8821cu'
    R "chmod 700 $DIR; sh $DIR/carry.sh $DIR/carry.cpio" || die "carry archive failed; nothing was started"
    R "sync; (sleep 1; $WIFI; dd if=$DIR/stripe-cyan.raw of=/dev/fb0 bs=5120 seek=288 2>/dev/null; dd if=$DIR/stripe-cyan.raw of=/dev/fb0 bs=5120 seek=768 2>/dev/null; sync; insmod $DIR/kboot.ko image=$DIR/zImage-diag initrd=$DIR/carry.cpio mach=4200 \"cmdline=$CL419\" extra=kboot=1 $FBARG shutdown=0 go=1; rm -f $DIR/carry.cpio) </dev/null >/dev/null 2>&1 &" || true
    echo "jump started; Wi-Fi drops at once. Expect the stripes, then the 4.19 console; the same network and SSH host should return under 4.19."
    ;;
  h264-test)
    # On the running 4.19 diagnostic boot: decode build/k419/h264/clip.h264 with the
    # unit's own libmfc.so on the hx170 decoder and show it on fb4 (video layer 2).
    # Everything goes to /tmp/h264 (RAM). The console layer is kept transparent while
    # it runs, because video shows only through alpha-0 OSD1 pixels.
    case "$(R 'uname -r')" in 4.19.*) ;; *) die "the unit is not running the 4.19 diagnostic boot";; esac
    put_h264
    R 'chmod 755 /tmp/h264/lib/ld-linux-armhf.so.3 /tmp/h264/p2000-h264test; ls -l /tmp/dev/hx170 /tmp/dev/memalloc /dev/hx170dec'
    R 'dmesg -n 1; /tmp/h264/lib/ld-linux-armhf.so.3 --library-path /tmp/h264/lib:/tmp/h264/usr/lib /tmp/h264/p2000-h264test /tmp/h264/clip.h264 30 /dev/fb4 /tmp/h264/usr/lib/libmfc.so > /tmp/h264/run.log 2>&1 & t=$!; while kill -0 $t 2>/dev/null; do dd if=/dev/zero of=/dev/fb0 bs=5120 count=480 2>/dev/null; sleep 1; done; dmesg -n 8; cat /tmp/h264/run.log; dmesg | grep -iE "hx170|vdec|memalloc|Oops|BUG" | tail -15'
    ;;
  decoder-612)
    # On the running 6.12 spike: upload memalloc.ko and hx170dec.ko (built
    # against that exact kernel, k612/modules) and load them. hx170dec only
    # reads the decoder's clock gates; if one is clear it stops without
    # touching the decoder, unless HX_CLOCK=1 (enable_clock=1: set the gates as
    # 4.19's clock driver did). rmmod hx170dec memalloc undoes it.
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    grep -q '^VERIFIED$' "$K612_OUT/verify.txt" || die "build/k612/verify.txt is not VERIFIED"
    put "$M612/memalloc.ko"
    put "$M612/hx170dec.ko"
    HXARG=
    [ "${HX_CLOCK:-0}" = 1 ] && HXARG=enable_clock=1
    R "insmod $DIR/memalloc.ko; echo memalloc_status=\$?; insmod $DIR/hx170dec.ko $HXARG; echo hx170dec_status=\$?; dmesg | grep -iE 'memalloc|hx170|vdec|cma|Oops|BUG' | tail -n 15; ls -l /dev/memalloc /dev/hx170dec /tmp/dev; grep -E 'hx170|CMA' /proc/interrupts /proc/meminfo" || true
    ;;
  lcd-612)
    # On the running 6.12 spike (booted without LCD_BOOT=1): start the ARK LCD
    # driver. It takes the framebuffer over from the boot console; fb0..fb4
    # become its layers and the console moves to its fb0.
    lcd_612
    ;;
  livi-612)
    # On the running 6.12 spike with the LCD driver started (lcd-612 or
    # LCD_BOOT=1): upload the OpenP2000 Slint UI (a static ARM binary built in the
    # separate LIVI fork, .local/mrlivi; OPENP2000_UI overrides the path) to RAM,
    # detach the text console from the screen and run the UI on fb0, reading
    # keys from /run/p2000-keys (MCU controller keys, and "livi-key"). The FIFO
    # is opened read-write so the UI never sees end-of-file between writers.
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    UI=${OPENP2000_UI:-$(dirname "$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir)")/.local/mrlivi-build/artifacts/openp2000-ui-armv7}
    [ -f "$UI" ] || die "OpenP2000 UI binary not found at $UI (set OPENP2000_UI)"
    case "$(R 'cat /sys/class/graphics/fb0/name')" in *lcd*) ;; *) die "fb0 is not the ARK LCD driver; run lcd-612 first";; esac
    R 'killall openp2000-ui 2>/dev/null; mkdir -p /tmp/openp2000-ui; rm -f /tmp/openp2000-ui/openp2000-ui'
    UP 'cat > /tmp/openp2000-ui/openp2000-ui && chmod 700 /tmp/openp2000-ui/openp2000-ui' < "$UI"
    want=$(shasum -a 256 "$UI" | cut -d' ' -f1)
    got=$(R 'cat /tmp/openp2000-ui/openp2000-ui' | shasum -a 256 | cut -d' ' -f1)
    [ "$want" = "$got" ] || die "openp2000-ui read-back hash mismatch"
    echo "uploaded openp2000-ui $want"
    R '[ -p /run/p2000-keys ] || mkfifo -m 600 /run/p2000-keys; for v in /sys/class/vtconsole/vtcon*; do case "$(cat $v/name)" in *"frame buffer"*) echo 0 > $v/bind;; esac; done; cd /tmp/openp2000-ui; (./openp2000-ui --width 1280 --height 480 --output /tmp/openp2000-ui/out --framebuffer /dev/fb0 --interactive <> /run/p2000-keys > /tmp/openp2000-ui/log 2>&1 &) ; sleep 5; ps | grep "openp2000-ui --width" | grep -v grep; tail -n 5 /var/log/mcu.log'
    ;;
  livi-key)
    # Send one key press and release to the running UI (Left, Right, Up, Down,
    # Enter, Back, Home), through the same FIFO the MCU keys use.
    [ -n "${2:-}" ] || die "usage: unit.sh livi-key Left|Right|Up|Down|Enter|Back|Home"
    case "$2" in Left|Right|Up|Down|Enter|Back|Home) ;; *) die "unknown key $2";; esac
    R "printf '%s\\n' '{\"key\":\"$2\",\"pressed\":true}' '{\"key\":\"$2\",\"pressed\":false}' > /run/p2000-keys; sleep 2; tail -n 1 /tmp/openp2000-ui/log | cut -c1-200"
    ;;
  hantro-612)
    # On the 6.12 spike: upload and load the MAINLINE Hantro driver (hantro-vpu
    # and its nine helper modules, built with the image). It shares the decoder
    # with the vendor-interface hx170dec module, so that one must not be
    # loaded. The driver checks the decoder's clock gates and product ID and
    # stops if either is wrong. rmmod hantro-vpu undoes it.
    hantro_612
    ;;
  hantro-test-612)
    # On the 6.12 spike with hantro-612 loaded and the stick root mounted:
    # decode the test clip through GStreamer (v4l2slh264dec) on the mainline
    # driver and compare every picture's CRC with the software decode.
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    [ -f "$H264/clip.crc" ] && [ -f "$HERE/build/k612/tools/nv12crc" ] || die "need build/k419/h264/clip.crc and build/k612/tools/nv12crc"
    R '[ -f /newroot/etc/p2000-root ]' || die "the stick root is not mounted (p2000-root.sqsh on the stick?)"
    for f in "$H264/clip.h264" "$HERE/build/k612/tools/nv12crc" "$HERE/k612/tools/hantro-decode-test.sh"; do
      n=$(basename "$f")
      UP "cat > /newroot/tmp/$n" < "$f"
      [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" = "$(R "cat /newroot/tmp/$n" | shasum -a 256 | cut -d' ' -f1)" ] || die "$n read-back hash mismatch"
      echo "uploaded $n"
    done
    R 'chmod 755 /newroot/tmp/nv12crc /newroot/tmp/hantro-decode-test.sh; rm -rf /newroot/root/.cache/gstreamer-1.0; p2000-root sh /tmp/hantro-decode-test.sh /tmp/clip.h264 /tmp/hantro.crc /tmp/nv12crc 2>&1 | tail -n 40; dmesg | grep -iE "hantro|Oops|BUG" | tail -n 6' || true
    got=$(R 'cat /newroot/tmp/hantro.crc 2>/dev/null' | shasum -a 256 | cut -d' ' -f1)
    want=$(shasum -a 256 < "$H264/clip.crc" | cut -d' ' -f1)
    n=$(R 'grep -c "^crc " /newroot/tmp/hantro.crc 2>/dev/null' || true)
    if [ "$got" = "$want" ]; then
      echo "HANTRO_CRC_MATCH: all $n pictures identical to the software decode"
    else
      echo "HANTRO_CRC_MISMATCH: $n pictures; first differences:"
      R 'cat /newroot/tmp/hantro.crc 2>/dev/null' | diff "$H264/clip.crc" - | head -n 10 || true
    fi
    ;;
  hantro-show-612)
    # On the 6.12 spike with hantro-612 loaded and the LCD driver started
    # (lcd-612 or LCD_BOOT=1), booted from an image with k612 patch 0010:
    # decode the test clip with h264sl-test (V4L2 requests, no GStreamer) and
    # show every capture buffer on fb4, video layer 2, through
    # ARKFB_SET_FB_DMABUF at 30 fps. Everything goes to /tmp/kboot (RAM). As
    # with H264_SHOW=1, fb0 is cleared every second while it runs, because
    # video shows only through alpha-0 (or colour-key black) OSD1 pixels and
    # the text console redraws. k612/research/video-display-dmabuf.md.
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    grep -q '^VERIFIED$' "$K612_OUT/verify.txt" || die "build/k612/verify.txt is not VERIFIED"
    [ -f "$H264/clip.h264" ] && [ -f "$HERE/build/k612/tools/h264sl-test" ] || die "need build/k419/h264/clip.h264 and build/k612/tools/h264sl-test"
    R 'grep -q "^hantro_vpu " /proc/modules' || die "the mainline Hantro driver is not loaded; run hantro-612 first"
    R 'grep -q "^hx170dec " /proc/modules' && die "hx170dec is loaded; rmmod hx170dec first (one decoder driver at a time)"
    case "$(R 'cat /sys/class/graphics/fb0/name')" in *lcd*) ;; *) die "fb0 is not the ARK LCD driver; run lcd-612 first";; esac
    R 'pidof openp2000-ui >/dev/null' && die "the OpenP2000 UI is running on fb0; stop it first (killall openp2000-ui)"
    put "$H264/clip.h264"
    put "$HERE/build/k612/tools/h264sl-test"
    R "chmod 700 $DIR/h264sl-test; dmesg -n 1; $DIR/h264sl-test -q 2 --show /dev/fb4 --fps 30 $DIR/clip.h264 > $DIR/show.log 2>&1 & t=\$!; while kill -0 \$t 2>/dev/null; do dd if=/dev/zero of=/dev/fb0 bs=5120 count=480 2>/dev/null; sleep 1; done; wait \$t; echo h264sl_test_status=\$?; dmesg -n 8; cat $DIR/show.log; dmesg | grep -iE 'hantro|lcdfb|dmabuf|Oops|BUG|WARNING' | tail -n 15; grep -E 'CmaFree' /proc/meminfo" || true
    ;;
  i2c-612|bt-612|audio-612)
    # On the 6.12 spike: upload one module group built with the image and
    # load it in its listed order (modules already loaded are skipped).
    #   i2c-612  DesignWare I2C + i2c-dev: /dev/i2c-0, the MFi chip's bus.
    #   bt-612   the high-speed UART (imx driver, ARK variant) and Bluetooth
    #            (hci_uart H5 + btrtl): powers the RTL8761B through its enable
    #            line and loads its firmware. First run of that UART driver
    #            on this hardware.
    #   audio-612  the DesignWare DMA variant, ALSA core and the ARK I2S/DAC/
    #            capture drivers: registers sound card "ARK-SDDAC". Loading it
    #            plays nothing; see k612/research/audio-port.md for the tests.
    group_612 "${1%-612}"
    ;;
  root-612)
    # On the 6.12 spike with p2000-root.sqsh on the stick: show that the
    # stick root is mounted and that its GStreamer runs (read-only checks).
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    R 'mount | grep -E "newroot|/r/"; cat /newroot/etc/p2000-root; p2000-root gst-inspect-1.0 --version; p2000-root gst-inspect-1.0 v4l2codecs 2>&1 | grep -E "Name|v4l2sl" ; p2000-root bluetoothd --version; grep -E "MemFree|MemAvailable" /proc/meminfo; dmesg | grep -iE "squashfs|overlay|loop0|FAT-fs|I/O error" | tail -n 8'
    ;;
  mcu-log-612)
    # On the 6.12 spike: what the MCU sent (receive-only), and the UART's
    # counters; tx must stay 0.
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    R 'tail -n ${N:-40} /var/log/mcu.log; echo "== serial"; cat /proc/tty/driver/* 2>/dev/null; dmesg | grep -iE "e8000000|receive-only|ttyAMA"'
    ;;
  h264-test-612)
    # On the 6.12 spike with decoder-612 loaded: decode the test clip with the
    # unit's own libmfc.so on the hx170 and compare a CRC-32 of every picture
    # with a software decode of the same clip. H264_SHOW=1 (after lcd-612, or a
    # boot with LCD_BOOT=1) instead plays it on fb4, video layer 2, as
    # h264-test does under 4.19. Everything goes to /tmp/h264 (RAM).
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    [ -f "$H264/clip.crc" ] || die "rebuild the pack (kernel-boot/k419/h264/build.sh) for clip.crc"
    put_h264
    R 'chmod 755 /tmp/h264/lib/ld-linux-armhf.so.3 /tmp/h264/p2000-h264test; ls -l /tmp/dev/hx170 /tmp/dev/memalloc'
    if [ "${H264_SHOW:-0}" = 1 ]; then
      R 'dmesg -n 1; /tmp/h264/lib/ld-linux-armhf.so.3 --library-path /tmp/h264/lib:/tmp/h264/usr/lib /tmp/h264/p2000-h264test /tmp/h264/clip.h264 30 /dev/fb4 /tmp/h264/usr/lib/libmfc.so > /tmp/h264/run.log 2>&1 & t=$!; while kill -0 $t 2>/dev/null; do dd if=/dev/zero of=/dev/fb0 bs=5120 count=480 2>/dev/null; sleep 1; done; dmesg -n 8; cat /tmp/h264/run.log; dmesg | grep -iE "hx170|memalloc|lcdfb|Oops|BUG" | tail -n 15' || true
      exit 0
    fi
    R '/tmp/h264/lib/ld-linux-armhf.so.3 --library-path /tmp/h264/lib:/tmp/h264/usr/lib /tmp/h264/p2000-h264test /tmp/h264/clip.h264 30 crc /tmp/h264/usr/lib/libmfc.so > /tmp/h264/run.log 2>&1; echo h264test_status=$?; grep -v "^crc " /tmp/h264/run.log; dmesg | grep -iE "hx170|memalloc|Oops|BUG" | tail -n 10' || true
    got=$(R 'grep "^crc " /tmp/h264/run.log' | shasum -a 256 | cut -d' ' -f1)
    want=$(shasum -a 256 < "$H264/clip.crc" | cut -d' ' -f1)
    n=$(R 'grep -c "^crc " /tmp/h264/run.log' || true)
    if [ "$got" = "$want" ]; then
      echo "H264_CRC_MATCH: all $n pictures identical to the software decode"
    else
      echo "H264_CRC_MISMATCH: $n pictures; first differences:"
      R 'grep "^crc " /tmp/h264/run.log' | diff "$H264/clip.crc" - | head -n 10 || true
    fi
    ;;
  mcu-log)
    # On the 4.19 diagnostic boot: what the MCU sent (receive-only listener
    # started by init), the reverse input, and the serial counters (the MCU
    # port's tx must stay 0).
    case "$(R 'uname -r')" in 4.19.*) ;; *) die "the unit is not running the 4.19 diagnostic boot";; esac
    R 'cat /var/log/mcu.log; echo "== serial ports"; cat /proc/tty/driver/*; dmesg | grep -iE "e8000000|receive-only"'
    ;;
  carplay-612)
    # On a unit already running 6.12 (after jump-612): everything between the jump and a
    # CarPlay session, each step skipped if already done: module groups (lcd, hantro, audio,
    # bt, i2c), quiet console and cleared screen, network buffers and host name, services,
    # LIVI binaries (from the image, else uploaded; LIVI_UPLOAD=1 uploads the local build
    # over the image's), the LIVI config written on the unit from the access point's own
    # passphrase, the key bridge, then livi-core. k612/research/carplay-bringup.md.
    carplay_612
    # The interface beside CarPlay is the default (the phone's car icon needs it); CP_UI=0 stays headless.
    # After the autostart the UI already runs: it is restarted only for UI_UPLOAD=1 (or if it is not running).
    if [ "${CP_UI:-1}" = 1 ]; then
      if [ "$AUTO" = 0 ] || [ "${UI_UPLOAD:-0}" = 1 ] || ! R 'pidof openp2000-ui >/dev/null'; then carplay_ui_612; fi
    fi
    ;;
  carplay-status-612)
    # Read-only: processes, last session lines (addresses masked), decoded pictures per
    # second over 5 s, UDP drops, UART counters, MemAvailable.
    carplay_status_612
    ;;
  carplay-stop-612)
    # Stop livi-core (and with it the helper and the GStreamer host) and the key bridge;
    # Bluetooth goes back to not discoverable. The services keep running.
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    RT 60 'p2000-root openp2000-carplay stop'
    ;;
  carplay-ui-612)
    carplay_ui_612
    ;;
  carplay-ui-stop-612)
    # Back to headless CarPlay: stop the UI, clear fb0, start the key bridge again.
    case "$(R 'uname -r')" in 6.12.*) ;; *) die "the unit is not running the 6.12 spike";; esac
    R 'killall openp2000-ui 2>/dev/null; sleep 1; dd if=/dev/zero of=/dev/fb0 bs=5120 count=480 2>/dev/null; true'
    RT 60 'p2000-root openp2000-carplay start' | tail -n 3
    ;;
  up-612)
    # jump-612 --confirm, wait for SSH under 6.12, then carplay-612, which waits for the
    # unit's own start-up and prints its status (CP_MANUAL=1: autostart off, every step from
    # the Mac as before). Needs the same
    # WIFI_COUNTRY and FB as jump-612. UP_WAIT (default 300 s) bounds the wait. The jump
    # ends the old control session: if the unit answers on port 22 but the control socket is
    # gone, log in again as before (same command) and this keeps waiting for it.
    [ "${2:-}" = "--confirm" ] || die "up-612 needs --confirm (it runs jump-612 --confirm, then carplay-612)"
    sh "$0" jump-612 --confirm || die "jump-612 failed; not waiting"
    echo "up-612: waiting up to ${UP_WAIT:-300} s for the unit under 6.12"
    sleep 20
    t0=$(date +%s); said=0
    while :; do
      [ $(($(date +%s) - t0)) -le "${UP_WAIT:-300}" ] || die "up-612: no 6.12 unit after ${UP_WAIT:-300} s (see the console and the stick log); then: sh kernel-boot/unit.sh carplay-612"
      if tmo 8 ssh -F /dev/null -S "$SOCK" -O check "$HOST" 2>/dev/null; then
        v=$(RT 8 'uname -r' 2>/dev/null) || v=
        case $v in 6.12.*) echo "up-612: the unit is up under $v"; break;; esac
      elif [ "$said" = 0 ] && command -v nc >/dev/null 2>&1 && nc -z -w 3 "${HOST#*@}" 22 2>/dev/null; then
        said=1
        echo "up-612: the unit answers on port 22, but the control session $SOCK is gone: log in again to recreate it (same command as before); waiting for it"
      fi
      sleep 5
    done
    exec sh "$0" carplay-612
    ;;
  check)
    R 'cat /proc/uptime; cat /proc/cmdline; case " $(cat /proc/cmdline) " in *" kboot=1 "*) echo KBOOT_BOOT=yes;; *) echo KBOOT_BOOT=no;; esac'
    ;;
  *) die "usage: unit.sh fbinfo | dry-run | mark-test | jump-stock --confirm | jump-stock-hard --confirm | dry-run-419 | jump-419 --confirm | dry-run-612 | jump-612 --confirm | jump-install --confirm | h264-test | decoder-612 | lcd-612 | livi-612 | livi-key KEY | mcu-log-612 | root-612 | i2c-612 | bt-612 | audio-612 | hantro-612 | hantro-test-612 | hantro-show-612 | h264-test-612 | carplay-612 | carplay-status-612 | carplay-stop-612 | carplay-ui-612 | carplay-ui-stop-612 | up-612 --confirm | mcu-log | check" ;;
esac
