#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# test-webui-outside.sh - the web part of openp2000-services where it really runs: OUTSIDE the
# root, with nothing but the initramfs BusyBox (research/webui-integration.md, 2026-12-09: the
# first start on a unit failed with "nice: not found"; the tests with a full userland passed).
#
#   docker run --rm --network none -v "$PWD":/w:ro -w /w p2000-k419:0.3 \
#     sh kernel-boot/k612/rootfs/test-webui-outside.sh          (the real test)
#   sh kernel-boot/k612/rootfs/test-webui-outside.sh             (any host: the host mode)
#   ... test-webui-outside.sh [openp2000-webui [openp2000-testsignal]]   (built elsewhere)
#
# Real mode (root, Linux, the image's /opt/busybox-armel/bin/busybox runs): a chroot laid out
# like the initramfs (/bin = that BusyBox and its applet links, /newroot = a root with the
# script and the server, /run, /dev/null, /dev/urandom), the script started as the UI starts it
# (`/bin/sh /newroot/usr/local/sbin/openp2000-services start web`), every path its default.
# The applet list is also compared with initramfs/busybox-applets.txt (from the unit).
# Host mode (no such BusyBox, or no chroot): the same checks with the host's tools, but only
# those named in initramfs/busybox-applets.txt, as the script's whole search path.
# The server and its test-signal tool are built here from webui/ (cc, static in real mode) unless
# paths are given. The tool is run by the server, with a fake pacat and pactl in /newroot: no sound.
# Nothing is sent anywhere: the server listens on 127.0.0.1. Exit status = failed checks.
HERE=$(cd "$(dirname "$0")" && pwd)
K=$(cd "$HERE/.." && pwd)
SVC=${OPENP2000_TEST_SVC:-$HERE/files/usr/local/sbin/openp2000-services}
LIST=$K/initramfs/busybox-applets.txt
BB=${OPENP2000_TEST_BUSYBOX:-/opt/busybox-armel/bin/busybox}
fail=0
ok() { echo "ok    $*"; }
bad() { echo "FAIL  $*"; fail=$((fail + 1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/webout.XXXXXX") || exit 1
O=$T/outside
cleanup() {
	for f in "$O"/run/openp2000-services/*.pid; do [ -f "$f" ] && kill "$(cat "$f")" 2> /dev/null; done
	rm -rf "$T"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
PORT=$((20000 + $$ % 20000))
applets() { grep -v '^#' "$LIST"; }

echo "== the web part names no command the initramfs lacks"
[ -s "$LIST" ] && ok "applet list: $(applets | wc -l | tr -d ' ') names" || bad "no $LIST"
# the functions that run outside: everything from the web part's banner to `start()`, and the helpers
sed -n '/^# ---- web part/,/^start() {/p' "$SVC" | grep -v '^[[:space:]]*#' > "$T/webpart"
for c in nice nohup flock pkill pgrep setsid timeout chroot dbus-send; do
	case $c in chroot) continue ;; esac	# web_enter: from inside the root only
	grep -qw -- "$c" "$T/webpart" && bad "the web part calls $c" || :
done
grep -qw 'nice\|nohup\|pkill\|pgrep' "$T/webpart" || ok "no nice, nohup, pkill or pgrep in the web part"
sed -n '/^lock() {/,/^}/p' "$SVC" | grep -q 'command -v flock' && ok "flock only where it exists (a directory lock otherwise)" || bad "lock() needs flock"

echo "== the outside"
mkdir -p "$O/bin" "$O/dev" "$O/run" "$O/tmp" "$O/newroot/etc/openp2000" "$O/newroot/var/lib/openp2000" \
	"$O/newroot/usr/lib/openp2000" "$O/newroot/usr/local/sbin"
: > "$O/newroot/etc/p2000-root"
cp "$SVC" "$O/newroot/usr/local/sbin/openp2000-services"
MODE=host
if [ "$(uname -s)" = Linux ] && [ "$(id -u)" = 0 ] && "$BB" true 2> /dev/null; then
	cp "$BB" "$O/bin/busybox"
	for a in $("$BB" --list); do [ "$a" = busybox ] || ln -s busybox "$O/bin/$a"; done
	if mknod -m 666 "$O/dev/null" c 1 3 2> /dev/null && mknod -m 444 "$O/dev/urandom" c 1 9 2> /dev/null && chroot "$O" /bin/sh -c ': > /dev/null' 2> /dev/null; then MODE=real
	else rm -rf "$O/bin" "$O/dev/null" "$O/dev/urandom"; mkdir -p "$O/bin"; fi
fi
if [ $MODE = real ]; then
	ok "real mode: chroot with $("$BB" 2>&1 | head -n 1)"
	"$BB" --list | sort > "$T/have"; applets | sort > "$T/want"
	if cmp -s "$T/have" "$T/want"; then ok "its applets are the unit's ($(wc -l < "$T/have") names, initramfs/busybox-applets.txt)"
	else bad "the applet list differs from the unit's: $(diff "$T/want" "$T/have" | grep '^[<>]' | tr '\n' ' ')"; fi
	CFLAGS_X=-static
	svc() { chroot "$O" /bin/busybox env -i "OPENP2000_WEB_LISTEN=127.0.0.1:$PORT" /bin/sh /newroot/usr/local/sbin/openp2000-services "$@"; }
	RUNP=/run
else
	n=0
	for a in $(applets); do
		case $a in busybox | sh | ash) continue ;; esac
		p=$(command -v "$a" 2> /dev/null) || continue
		case $p in /*) ln -s "$p" "$O/bin/$a"; n=$((n + 1)) ;; esac	# (builtins have no path: the shell has them)
	done
	ln -s "$(command -v sh)" "$O/bin/sh"
	ok "host mode: $n of the host's tools, by the unit's applet names only (the real BusyBox: run this in p2000-k419:0.3)"
	CFLAGS_X=
	svc() {
		env -i "PATH=$O/bin" "OPENP2000_SERVICES_PATH=$O/bin" OPENP2000_ALLOW_NONROOT=1 "OPENP2000_WEB_LISTEN=127.0.0.1:$PORT" \
			"OPENP2000_WEB_ROOT=$O/newroot" "OPENP2000_SERVICES_RUN=$O/run/openp2000-services" "OPENP2000_WEB_RUN=$O/run/openp2000-webui" \
			"OPENP2000_WEB_LOG=$O/run/openp2000-webui.log" "OPENP2000_BOOT_TIMES=$O/run/p2000-boot-times" \
			"OPENP2000_KMOD_BIN=$O/run/p2000-modules/bin" "OPENP2000_TESTSIGNAL_RUN=$O/run" "$O/bin/sh" "$O/newroot/usr/local/sbin/openp2000-services" "$@"
	}
	RUNP=$O/run
fi
[ -e "$O/bin/nice" ] && bad "the outside has nice: this test would not have caught the failure" || ok "no nice outside, as on the unit"

WEB=$O/newroot/usr/lib/openp2000/openp2000-webui
TONE=$O/newroot/usr/lib/openp2000/openp2000-testsignal
if [ -z "${2:-}" ]; then
	mkdir -p "$T/w" && cp -R "$K/webui/src" "$K/webui/ui" "$K/webui/tools" "$K/webui/Makefile" "$T/w/" &&
		make -s -C "$T/w" B="$T/w/out" LDFLAGS="$CFLAGS_X" > "$T/make.log" 2>&1 ||
		{ cat "$T/make.log"; echo "FAIL  the server does not build here"; exit 1; }
fi
cp "${1:-$T/w/out/openp2000-webui}" "$WEB" && cp "${2:-$T/w/out/openp2000-testsignal}" "$TONE" || exit 1
chmod 755 "$WEB" "$TONE"; cp "$WEB" "$T/webui.good"
# the fake player: records what it was given, then stays (as a player of a long signal would)
N=$O/newroot
mkdir -p "$N/usr/bin" "$N/run/user/0/pulse" "$N/tmp" "$N/bin" "$N/dev"
: > "$N/run/user/0/pulse/native"
if [ $MODE = real ]; then
	cp "$BB" "$N/bin/busybox"
	for a in sh cat sleep; do ln -s busybox "$N/bin/$a"; done
	mknod -m 666 "$N/dev/null" c 1 3
fi
cat > "$N/usr/bin/pacat" << 'EOF'
#!/bin/sh
R=${0%/usr/bin/pacat}
echo "$$" > "$R/tmp/pacat.pid"
echo "$* $XDG_RUNTIME_DIR $PULSE_SERVER" > "$R/tmp/pacat.args"
exec sleep 60
EOF
printf '#!/bin/sh\nexit 0\n' > "$N/usr/bin/pactl"
chmod 755 "$N/usr/bin/pacat" "$N/usr/bin/pactl"
ok "server in /newroot/usr/lib/openp2000 ($(wc -c < "$WEB" | tr -d ' ') bytes)"

CONF=$O/newroot/var/lib/openp2000/webui.conf
PIDF=$O/run/openp2000-services/web.pid
alive_pid() { p=$(cat "$PIDF" 2> /dev/null) && [ -n "$p" ] && kill -0 "$p" 2> /dev/null; }
# get HOST PATH: the status code of a GET (000: no answer)
get() { python3 -I -c '
import sys, http.client
try:
    c = http.client.HTTPConnection("127.0.0.1", int(sys.argv[1]), timeout=3)
    c.request("GET", sys.argv[3], headers={"Host": sys.argv[2]})
    print(c.getresponse().status)
except Exception:
    print("000")' "$PORT" "$1" "$2"; }
# tone SIGNAL SECONDS: pair, ask for the test signal; prints "status body"
tone() { python3 -I -c '
import sys, json, http.client
port, code, sig, secs = int(sys.argv[1]), sys.argv[2], sys.argv[3], int(sys.argv[4])
def req(path, body, h):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=8)
    c.request("POST", path, json.dumps(body), dict(h, **{"Content-Type": "application/json"}))
    r = c.getresponse()
    return r.status, r.getheader("set-cookie"), r.read().decode()
st, ck, text = req("/api/pair", {"code": code}, {})
h = {"Cookie": ck.split(";")[0], "X-CSRF-Token": json.loads(text)["csrf"]}
st, _, text = req("/api/dsp/test", {"signal": sig, "seconds": secs, "level_dbfs": -10}, h)
print(st, text.strip())' "$PORT" "$(cat "$O/run/openp2000-webui/pair-code")" "$1" "$2"; }
# running PID: alive and not a zombie
running() { [ -r "/proc/$1/stat" ] && [ "$(sed 's/.*) //' "/proc/$1/stat" | cut -c1)" != Z ] || { [ ! -d /proc/self ] && kill -0 "$1" 2> /dev/null; }; }
# gone PID TENTHS: wait until PID has ended, TENTHS x 0.1 s at most (a loaded machine is slow)
gone() { g=0; while running "$1" && [ "$g" -lt "$2" ]; do sleep 0.1; g=$((g + 1)); done; }
notfound() { cat "$T"/out.* "$O/run/openp2000-webui.log" 2> /dev/null | grep -i 'not found\|applet\|unknown option\|invalid option\|illegal option'; }
mode() { ls -ld "$1" 2> /dev/null | cut -c1-10; }

echo "== --if-enabled, switch off"
svc start web --if-enabled > "$T/out.1" 2>&1; rc=$?
[ $rc = 0 ] && ! alive_pid && grep -q 'web: off' "$T/out.1" && ok "no webui.conf: not started, exit 0" || bad "no conf: rc $rc: $(cat "$T/out.1")"
printf 'enabled=0\n' > "$CONF"
svc start web --if-enabled > "$T/out.2" 2>&1; rc=$?
[ $rc = 0 ] && ! alive_pid && ok "enabled=0: not started, exit 0" || bad "enabled=0: rc $rc: $(cat "$T/out.2")"

echo "== --if-enabled, switch on (what the boot hook runs)"
printf 'enabled=1\n' > "$CONF"
svc start web --if-enabled > "$T/out.3" 2>&1; rc=$?
[ $rc = 0 ] && alive_pid && ok "started, exit 0 (pid $(cat "$PIDF"))" || bad "not started: rc $rc: $(cat "$T/out.3") | $(cat "$O/run/openp2000-webui.log" 2> /dev/null)"
code=$(cat "$O/run/openp2000-webui/pair-code" 2> /dev/null)
case $code in [0-9][0-9][0-9][0-9][0-9][0-9]) ok "the pairing code file appeared ($RUNP/openp2000-webui/pair-code, 6 digits)" ;; *) bad "pair code '$code'" ;; esac
[ "$(mode "$O/run/openp2000-webui")" = drwx------ ] && [ "$(mode "$O/run/openp2000-webui/pair-code")" = -rw------- ] &&
	ok "its directory is 0700, the file 0600" || bad "modes: $(mode "$O/run/openp2000-webui") $(mode "$O/run/openp2000-webui/pair-code")"
r=$(get "127.0.0.1:$PORT" /); [ "$r" = 200 ] && ok "GET / answers 200 (Host: the address)" || bad "GET / with the address as Host: $r"
r=$(get openp2000.local /); [ "$r" = 200 ] && ok "GET / answers 200 (Host: openp2000.local)" || bad "GET / as openp2000.local: $r"
r=$(get evil.example /); [ "$r" = 421 ] && ok "a foreign Host is refused (421)" || bad "foreign Host: $r"
if alive_pid && [ -r "/proc/$(cat "$PIDF")/stat" ]; then
	ni=$(sed 's/.*) //' "/proc/$(cat "$PIDF")/stat" | cut -d' ' -f17)
	[ "$ni" = 19 ] && ok "the server is at nice 19 by itself (no nice command needed)" || bad "nice is '$ni'"
fi
grep -q ' services web ready' "$O/run/p2000-boot-times" && ok "timing line 'web ready'" || bad "no 'web ready' line: $(cat "$O/run/p2000-boot-times" 2> /dev/null)"
svc status web > "$T/out.4" 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'web: running' "$T/out.4" && grep -q 'web: enabled' "$T/out.4" && ok "status web: running, enabled" || bad "status web: rc $rc: $(cat "$T/out.4")"
pid=$(cat "$PIDF" 2> /dev/null)
svc start web > "$T/out.5" 2>&1; rc=$?
[ $rc = 0 ] && [ "$(cat "$PIDF" 2> /dev/null)" = "$pid" ] && grep -q 'already running' "$T/out.5" && ok "a second start leaves it alone" || bad "second start: rc $rc: $(cat "$T/out.5")"
[ -e "$O/run/openp2000-services/start-web.lockd" ] && bad "the start lock was left behind" || ok "the start lock is released"

echo "== stop"
svc stop web > "$T/out.6" 2>&1; rc=$?
[ $rc = 0 ] && ! alive_pid && ! kill -0 "$pid" 2> /dev/null && ok "stop web: the server is gone, exit 0" || bad "stop web: rc $rc: $(cat "$T/out.6")"
[ -e "$O/run/openp2000-webui" ] && bad "the pairing code outlived the server" || ok "the pairing code went with it"
[ "$(get "127.0.0.1:$PORT" /)" = 000 ] && ok "nothing listens any more" || bad "something still answers"
svc status web > "$T/out.7" 2>&1; grep -q 'web: not running' "$T/out.7" && ok "status web: not running" || bad "status: $(cat "$T/out.7")"
svc stop web > "$T/out.8" 2>&1 && ok "a second stop is fine" || bad "second stop fails"

echo "== the switch on the screen: start web, twice at once"
svc start web > "$T/out.9" 2>&1 & a=$!
svc start web > "$T/out.10" 2>&1; rc=$?; wait $a; rca=$?
n=$(cat "$T/out.9" "$T/out.10" | grep -c 'web started'); m=$(cat "$T/out.9" "$T/out.10" | grep -c 'already running')
[ $rc = 0 ] && [ $rca = 0 ] && [ "$n" = 1 ] && [ "$m" = 1 ] && alive_pid && ok "two starts at once: one server, the other finds it running" ||
	bad "two starts: rc $rc $rca, started $n, already $m: $(cat "$T/out.9" "$T/out.10")"
svc stop web > "$T/out.11" 2>&1

echo "== a start that fails is an error with its reason"
printf '#!/bin/sh\necho "openp2000-webui: boom, said the server" >&2\nexit 1\n' > "$WEB"
svc start web > "$T/out.12" 2> "$T/err.12"; rc=$?
[ $rc != 0 ] && ok "exit $rc when the server is gone after the start" || bad "a failed start returned 0: $(cat "$T/out.12")"
grep -q '^openp2000-services: web: could not start: boom, said the server' "$T/err.12" && ok "the reason on stderr (the UI shows it)" || bad "stderr: $(cat "$T/err.12")"
[ "$(cat "$O/run/openp2000-webui/error" 2> /dev/null)" = "boom, said the server" ] && ok "the reason in $RUNP/openp2000-webui/error" || bad "error file: $(cat "$O/run/openp2000-webui/error" 2>&1)"
grep -q ' services web failed: boom' "$O/run/p2000-boot-times" && ok "timing line 'web failed: ...'" || bad "no 'web failed' line"
svc status web 2>&1 | grep -q 'web: could not start: boom' && ok "status web says it too" || bad "status web is silent about the failure"
rm -f "$WEB"
svc start web > "$T/out.13" 2> "$T/err.13"; rc=$?
[ $rc != 0 ] && grep -q 'could not start: no /usr/lib/openp2000/openp2000-webui in the image' "$T/err.13" && ok "no server in the image: exit $rc, said so" || bad "missing binary: rc $rc: $(cat "$T/err.13")"
cp "$T/webui.good" "$WEB"
svc start web > "$T/out.14" 2>&1; rc=$?
[ $rc = 0 ] && alive_pid && [ ! -e "$O/run/openp2000-webui/error" ] && ok "a good start afterwards clears the error" || bad "restart after a failure: rc $rc: $(cat "$T/out.14")"
svc stop web > "$T/out.15" 2>&1

echo "== the test signal, started by the server outside the root"
: > "$O/newroot/etc/openp2000/dsp-eq.enable"
svc start web > "$T/out.16" 2>&1
r=$(tone pink 30)
case $r in '200 {"ok":true,"playing":{"signal":"pink","level_dbfs":-20,"seconds":30,"record":false}}') ok "POST /api/dsp/test: playing, held to -20 dBFS" ;; *) bad "test signal: $r" ;; esac
pp=$(cat "$N/tmp/pacat.pid" 2> /dev/null)
[ -n "$pp" ] && running "$pp" && ok "the player runs (pid $pp) while the request is answered" || bad "no player"
grep -q -- '--playback --raw --format=s16le --rate=48000 --channels=2 .*/run/user/0 unix:/run/user/0/pulse/native' "$N/tmp/pacat.args" &&
	ok "pacat gets raw 48 kHz S16 stereo and the root's sound server" || bad "pacat arguments: $(cat "$N/tmp/pacat.args" 2> /dev/null)"
if [ $MODE = real ] && [ -r "/proc/$pp/stat" ]; then
	ni=$(sed 's/.*) //' "/proc/$pp/stat" | cut -d' ' -f17); pol=$(sed 's/.*) //' "/proc/$pp/stat" | cut -d' ' -f39)
	[ "$pol" = 0 ] && ok "the player does not inherit the server's SCHED_IDLE" || bad "player scheduling policy $pol"
	# (nice goes back to 0 only with CAP_SYS_NICE: the unit's root has it, docker's does not)
	cap=$(sed -n 's/^CapEff:[[:space:]]*//p' /proc/self/status)
	if [ $((0x$cap >> 23 & 1)) = 1 ]; then [ "$ni" = 0 ] && ok "nor its nice 19" || bad "player nice $ni"
	else echo "(player nice $ni: no CAP_SYS_NICE here; with --cap-add SYS_NICE this is checked)"; fi
fi
r=$(tone stop 1); gone "$pp" 50
case $r in '200 {"ok":true,"playing":null}') running "$pp" && bad "the player survived stop" || ok "stop ends the player" ;; *) bad "stop: $r" ;; esac
r=$(tone sweep 30); pp=$(cat "$N/tmp/pacat.pid")
svc stop web > "$T/out.17" 2>&1; gone "$pp" 50
running "$pp" && bad "the player survived 'stop web'" || ok "stop web ends a playing signal"
svc start web > "$T/out.18" 2>&1
r=$(tone pink 1); pp=$(cat "$N/tmp/pacat.pid")
kill -9 "$(cat "$PIDF")" 2> /dev/null; sleep 1; gone "$pp" 100
running "$pp" && bad "the player outlived its limit with the server dead" || ok "server killed: a 1 s signal still ends by itself"
g=0; while [ -e "$O/run/openp2000-testsignal.pid" ] && [ "$g" -lt 50 ]; do sleep 0.1; g=$((g + 1)); done
[ -e "$O/run/openp2000-testsignal.pid" ] && bad "pid file left behind" || ok "no pid file left"
svc stop web > "$T/out.19" 2>&1
mv "$TONE" "$T/tone.hold"
svc start web > "$T/out.20" 2>&1
r=$(tone pink 5)
case $r in '503 {"error":"Test signal not available on this build"}') ok "without the tool: 503, said in words" ;; *) bad "without the tool: $r" ;; esac
svc stop web > "$T/out.21" 2>&1
mv "$T/tone.hold" "$TONE"
rm -f "$O/newroot/etc/openp2000/dsp-eq.enable"

echo "== the equaliser: openp2000-dsp run by the server outside the root, on the root's files"
# the real tool; there is no MCU port here, so a change must end with nothing sent
mkdir -p "$O/run/p2000-modules/bin"
cc -O2 -Wall -Wextra -Werror $CFLAGS_X -o "$O/run/p2000-modules/bin/openp2000-dsp" "$K/tools/openp2000-dsp.c" ||
	bad "openp2000-dsp does not build"
eqf=$N/var/lib/openp2000/dsp-eq.conf
: > "$N/etc/openp2000/dsp-eq.enable"
{ printf 'preset=screen\nEQ'; for f in 31 63 80 160 375 600 800 1000 1250 1600 2200 3150 4400 6300 8000 18000; do printf ' %s,81,18' $f; done; printf '\n'; } > "$eqf"
cp "$eqf" "$T/eq.before"
# eq PATH [BODY]: pair, GET or POST; prints "status body"
eq() { python3 -I -c '
import sys, json, http.client
port, code, path = int(sys.argv[1]), sys.argv[2], sys.argv[3]
def req(method, path, body, h):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=8)
    c.request(method, path, body, dict(h, **{"Content-Type": "application/json"}))
    r = c.getresponse()
    return r.status, r.getheader("set-cookie"), r.read().decode()
st, ck, text = req("POST", "/api/pair", json.dumps({"code": code}), {})
h = {"Cookie": ck.split(";")[0], "X-CSRF-Token": json.loads(text)["csrf"]}
body = sys.argv[4] if len(sys.argv) > 4 else None
st, _, text = req("POST" if body else "GET", path, body, h)
print(st, text.strip())' "$PORT" "$(cat "$O/run/openp2000-webui/pair-code")" "$@"; }
svc start web > "$T/out.22" 2>&1
r=$(eq /api/dsp)
case $r in '200 {"ok":true,"cmd":"get","enabled":true,"saved":{"preset":"screen",'*) ok "GET /api/dsp: the screen's file in /newroot, the switch seen" ;; *) bad "dsp get: $(echo "$r" | cut -c1-120)" ;; esac
r=$(eq /api/dsp/reset '{}')
case $r in '500 {"ok":false,"cmd":"reset","enabled":true,"error":{"code":"not_sent"'*) ok "reset with no MCU port: not sent, said so" ;; *) bad "dsp reset: $r" ;; esac
cmp -s "$eqf" "$T/eq.before" && [ ! -e "$eqf.sent" ] && ok "nothing written" || bad "the equaliser file changed"
rm -f "$N/etc/openp2000/dsp-eq.enable"
r=$(eq /api/dsp)
case $r in '200 {"ok":true,"cmd":"get","enabled":false,'*) ok "without the switch: not enabled" ;; *) bad "dsp get, no switch: $(echo "$r" | cut -c1-120)" ;; esac
r=$(eq /api/dsp/reset '{}')
case $r in 403\ *) ok "without the switch a change is refused (403)" ;; *) bad "dsp reset, no switch: $r" ;; esac
svc stop web > "$T/out.23" 2>&1

echo "== no command was missing"
if notfound > "$T/missing"; then bad "a command or option is missing outside: $(tr '\n' '|' < "$T/missing")"; else ok "no 'not found' in any output or in the server's log"; fi

echo
[ $fail = 0 ] && echo "all checks pass ($MODE mode)" || echo "$fail check(s) FAILED ($MODE mode)"
exit $fail
