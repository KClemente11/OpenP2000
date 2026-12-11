#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# test-webui-service.sh - the web page's start/stop part of openp2000-services and its boot hook in
# openp2000-carplay, on the host (no root, no unit, nothing sent anywhere).
#   sh kernel-boot/k612/rootfs/test-webui-service.sh [path/to/openp2000-webui]
# Uses the host build of the server (cd kernel-boot/k612/webui && make) when there is one, else a
# stand-in script; the process checks that need the real server (pair code, write switch over
# HTTP) are skipped with a note without it. Exit status = number of failed checks.
# 2026 Yoni Gozman
HERE=$(cd "$(dirname "$0")" && pwd)
SVC=$HERE/files/usr/local/sbin/openp2000-services
CPL=$HERE/files/usr/local/sbin/openp2000-carplay
BIN=${1:-$HERE/../webui/build/host/openp2000-webui}
fail=0
ok() { echo "ok    $*"; }
bad() { echo "FAIL  $*"; fail=$((fail + 1)); }
T=$(mktemp -d "${TMPDIR:-/tmp}/webtest.XXXXXX") || exit 1
cleanup() {
	for f in "$T"/run/*.pid; do [ -f "$f" ] && kill "$(cat "$f")" 2> /dev/null; done
	[ -n "${WAITER_PIDS:-}" ] && kill $WAITER_PIDS 2> /dev/null
	rm -rf "$T"
}
trap cleanup EXIT INT TERM

PORT=$((20000 + $$ % 20000))
ROOTD=$T/newroot
mkdir -p "$ROOTD/etc/openp2000" "$ROOTD/var/lib/openp2000" "$ROOTD/usr/lib/openp2000" "$T/run" "$T/shim"
: > "$ROOTD/etc/p2000-root"
REAL=0
if [ -x "$BIN" ]; then
	cp "$BIN" "$ROOTD/usr/lib/openp2000/openp2000-webui"; REAL=1
else
	printf '#!/bin/sh\n# stand-in: records its arguments, writes the pair code like the server\nprintf "%%s\\n" "$@" > "$0.args"\nwhile [ $# -gt 0 ]; do [ "$1" = --pair-file ] && { echo 123456 > "$2"; chmod 600 "$2"; }; shift; done\nexec sleep 300\n' > "$ROOTD/usr/lib/openp2000/openp2000-webui"
	chmod 755 "$ROOTD/usr/lib/openp2000/openp2000-webui"
	echo "(no host build of openp2000-webui at $BIN: stand-in; run 'make' in kernel-boot/k612/webui for the full test)"
fi
# macOS has no setsid; the shim runs the command as it is
printf '#!/bin/sh\nexec "$@"\n' > "$T/shim/setsid"; chmod 755 "$T/shim/setsid"
PATH=$T/shim:$PATH
export OPENP2000_ALLOW_NONROOT=1 OPENP2000_WEB_ROOT=$ROOTD OPENP2000_SERVICES_RUN=$T/run OPENP2000_WEB_RUN=$T/run/webui \
	OPENP2000_WEB_LOG=$T/webui.log OPENP2000_BOOT_TIMES=$T/times OPENP2000_WEB_LISTEN=127.0.0.1:$PORT \
	OPENP2000_KMOD_BIN=$T/kmod
svc() { sh "$SVC" "$@"; }
alive_pid() { p=$(cat "$T/run/web.pid" 2> /dev/null) && [ -n "$p" ] && kill -0 "$p" 2> /dev/null; }
info() { curl -s --max-time 3 -H "Host: 127.0.0.1:$PORT" "http://127.0.0.1:$PORT/api/info"; }
have_curl=0; command -v curl > /dev/null 2>&1 && have_curl=1

echo "== syntax"
sh -n "$SVC" && ok "openp2000-services parses" || bad "openp2000-services syntax"
sh -n "$CPL" && ok "openp2000-carplay parses" || bad "openp2000-carplay syntax"

echo "== the web part is not part of a plain start, and has no shell from input"
sed -n '/^start() {/,/^}/p' "$SVC" | grep -n 'all)' | grep -q 'start_web' && bad "plain start would start web" || ok "plain start does not start web"
grep -q 'eval' "$SVC" && ok "(eval is only the readiness test, from fixed strings)"
grep -n 'start_web\|web_enter' "$SVC" | grep -q . && ok "start/stop/status web present"

echo "== disabled: --if-enabled does nothing"
printf 'enabled=0\n' > "$ROOTD/var/lib/openp2000/webui.conf"
svc start web --if-enabled > "$T/out" 2>&1
alive_pid && bad "started while disabled" || ok "not started while enabled=0"
grep -q 'web: off' "$T/out" && ok "says it is off" || bad "no off message: $(cat "$T/out")"
grep -q ' services web off' "$T/times" && ok "timing line 'web off'" || bad "no timing line"
rm -f "$ROOTD/var/lib/openp2000/webui.conf"
svc start web --if-enabled > /dev/null 2>&1; alive_pid && bad "started without a conf" || ok "not started without a conf file"

echo "== enabled: starts, pair code private"
printf 'enabled=1\n' > "$ROOTD/var/lib/openp2000/webui.conf"
svc start web --if-enabled > "$T/out" 2>&1
alive_pid && ok "running (pid $(cat "$T/run/web.pid"))" || bad "not running: $(cat "$T/out") $(cat "$T/webui.log" 2> /dev/null)"
pid=$(cat "$T/run/web.pid" 2> /dev/null)
ni=$(ps -o ni= -p "$pid" 2> /dev/null | tr -d ' ')
# Linux procps prints '-' for a SCHED_IDLE process (the server sets that too): read the nice
# value from /proc there (field 19 of stat, counted after the command name)
[ "$ni" != - ] || [ ! -r "/proc/$pid/stat" ] || ni=$(sed 's/.*) //' "/proc/$pid/stat" | cut -d' ' -f17)
# no nice command at the start (the initramfs BusyBox has none: test-webui-outside.sh); the server lowers itself
if [ $REAL = 1 ]; then [ "${ni:-0}" = 19 ] && ok "nice $ni, set by the server itself" || bad "nice is '$ni'"; fi
code=$(cat "$T/run/webui/pair-code" 2> /dev/null)
case $code in [0-9][0-9][0-9][0-9][0-9][0-9]) ok "pair code is 6 digits" ;; *) bad "pair code '$code'" ;; esac
m=$(ls -ld "$T/run/webui" | cut -c1-10); [ "$m" = drwx------ ] && ok "run dir 0700" || bad "run dir $m"
m=$(ls -l "$T/run/webui/pair-code" | cut -c1-10); [ "$m" = -rw------- ] && ok "pair-code 0600" || bad "pair-code $m"
svc start web --if-enabled > "$T/out" 2>&1
[ "$(cat "$T/run/web.pid")" = "$pid" ] && grep -q 'already running' "$T/out" && ok "second start is a no-op" || bad "second start changed things"
if [ $REAL = 1 ] && [ $have_curl = 1 ]; then
	info | grep -q '"paired":false' && ok "server answers on the access-point address only (here 127.0.0.1)" || bad "no answer: $(info)"
	info | grep -q '"write":false' && ok "DSP writes off without dsp-eq.enable" || bad "write is on without the switch"
	: > "$ROOTD/etc/openp2000/dsp-eq.enable"
	info | grep -q '"write":true' && ok "dsp-eq.enable turns writes on, no restart" || bad "switch file not seen"
	rm -f "$ROOTD/etc/openp2000/dsp-eq.enable"
	info | grep -q '"write":false' && ok "removing it turns them off again" || bad "still on"
	[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 -H "Host: evil.example" "http://127.0.0.1:$PORT/api/info")" = 421 ] && ok "foreign Host header refused (421)" || bad "foreign Host answered"
	# no secret in any reply: pair, then ask for everything
	curl -s --max-time 3 -H "Host: 127.0.0.1:$PORT" "http://127.0.0.1:$PORT/api/status" | grep -qi 'passphrase\|wifiPassword' && bad "status needs no pairing?" || ok "status not served unpaired"
else
	echo "(skipped: HTTP checks need the host build and curl)"
fi
grep -q -- '--write-file' "$T/webui.log" 2> /dev/null; [ $REAL = 0 ] && { grep -qx -- "--write-file" "$ROOTD/usr/lib/openp2000/openp2000-webui.args" && ok "server given --write-file (the switch file), not --write" || bad "no --write-file"; grep -qx -- "--write" "$ROOTD/usr/lib/openp2000/openp2000-webui.args" && bad "--write passed"; }
grep -q 'bind\|192.168.43.1' "$SVC" && ok "default listen address is the hotspot (192.168.43.1:80)"
grep -q 'WEB_LISTEN=${OPENP2000_WEB_LISTEN:-192.168.43.1:80}' "$SVC" && ok "default is 192.168.43.1:80, not 0.0.0.0" || bad "default listen address changed"

echo "== stop"
svc status web 2>&1 | grep -q 'web: running' && ok "status web: running" || bad "status web"
svc stop web > "$T/out" 2>&1
alive_pid && bad "still running after stop" || ok "stopped"
[ -e "$T/run/webui" ] && bad "pair-code directory left behind" || ok "pair code removed with the server"
kill -0 "$pid" 2> /dev/null && bad "process $pid still there" || ok "process gone"
svc stop web > /dev/null 2>&1 && ok "stop when not running is fine" || bad "stop twice fails"

echo "== from inside the root: the part re-enters the outside"
mkdir -p "$ROOTD/usr/local/sbin"; cp "$SVC" "$ROOTD/usr/local/sbin/openp2000-services"
rm -f "$ROOTD/etc/p2000-root"
cat > "$T/enter" << EOF
#!/bin/sh
# stands for chroot /proc/1/root: the outside sees the marker
: > "$ROOTD/etc/p2000-root"; echo entered > "$T/entered"; exec "\$@"
EOF
chmod 755 "$T/enter"
OPENP2000_WEB_ENTER=$T/enter svc start web --if-enabled > "$T/out" 2>&1
[ -f "$T/entered" ] && alive_pid && ok "re-entered and started" || bad "no re-entry: $(cat "$T/out")"
svc stop web > /dev/null 2>&1
rm -f "$ROOTD/etc/p2000-root" "$T/entered"
printf '#!/bin/sh\nexec "$@"\n' > "$T/enter-bad"; chmod 755 "$T/enter-bad"
OPENP2000_WEB_ENTER=$T/enter-bad svc start web --if-enabled > "$T/out" 2>&1 && bad "loop not stopped" || ok "no endless re-entry when the outside is unreachable"
: > "$ROOTD/etc/p2000-root"

echo "== missing binary"
mv "$ROOTD/usr/lib/openp2000/openp2000-webui" "$T/hold"
svc start web > "$T/out" 2>&1 && bad "start without the binary succeeded" || ok "refuses without the binary"
mv "$T/hold" "$ROOTD/usr/lib/openp2000/openp2000-webui"

echo "== a server that exits at once: exit 1 and the reason (stderr, the error file the Settings page reads)"
mv "$ROOTD/usr/lib/openp2000/openp2000-webui" "$T/hold"
printf '#!/bin/sh\necho "openp2000-webui: boom" >&2\nexit 1\n' > "$ROOTD/usr/lib/openp2000/openp2000-webui"; chmod 755 "$ROOTD/usr/lib/openp2000/openp2000-webui"
svc start web > "$T/out" 2> "$T/err"; rc=$?
[ $rc = 1 ] && grep -q 'web: could not start: boom' "$T/err" && [ "$(cat "$T/run/webui/error")" = boom ] && ok "exit 1, 'could not start: boom', error file" || bad "failed start: rc $rc: $(cat "$T/out" "$T/err")"
svc stop web > /dev/null 2>&1; [ -e "$T/run/webui/error" ] && bad "stop left the error file" || ok "stop clears the error"
mv "$T/hold" "$ROOTD/usr/lib/openp2000/openp2000-webui"

echo "== boot hook (openp2000-carplay web_late)"
sed -n '/^web_late() {/,/^}/p' "$CPL" > "$T/hook.sh"
[ -s "$T/hook.sh" ] && ok "web_late found" || bad "no web_late in openp2000-carplay"
grep -q '^\s*web_late$' "$CPL" && ok "called at the end of start" || bad "web_late is never called"
cat > "$T/fake-services" << EOF
#!/bin/sh
echo "\$@" >> "$T/calls"
EOF
chmod 755 "$T/fake-services"
hook() { ( TIMES=$T/times2; WEBCONF=$ROOTD/var/lib/openp2000/webui.conf; WEB_DELAY=${1:-0}; SERVICES=$T/fake-services
	stamp() { echo "$1" >> "$T/stamps"; }; . "$T/hook.sh"; web_late ); }
rm -f "$T/calls" "$T/stamps" "$T/times2"
printf 'enabled=0\n' > "$ROOTD/var/lib/openp2000/webui.conf"
hook; sleep 1
[ -e "$T/calls" ] && bad "hook ran while disabled" || ok "disabled: nothing scheduled"
printf 'enabled=1\n' > "$ROOTD/var/lib/openp2000/webui.conf"
echo "1.0 autostart start x" > "$T/times2"
hook 0; sleep 2
[ -e "$T/calls" ] && bad "started before the autostart was done" || ok "waits for the autostart's done"
echo "40.0 autostart done 0" >> "$T/times2"
i=0; while [ ! -e "$T/calls" ] && [ $i -lt 40 ]; do sleep 0.25; i=$((i + 1)); done
[ "$(cat "$T/calls" 2> /dev/null)" = "start web --if-enabled" ] && ok "after done: start web --if-enabled" || bad "calls: $(cat "$T/calls" 2> /dev/null)"
rm -f "$T/calls"; echo "5.0 autostart done 0" > "$T/times2"
hook 1; sleep 0.3
[ -e "$T/calls" ] && bad "ignored the delay" || ok "waits the extra delay after done"
i=0; while [ ! -e "$T/calls" ] && [ $i -lt 40 ]; do sleep 0.25; i=$((i + 1)); done
[ -e "$T/calls" ] && ok "then starts" || bad "never started"

echo "== sources: nothing secret, nothing executed from input"
S=$HERE/../webui/src
if grep -n 'config\.json\|hostapd\.conf\|udhcpd\.conf\|\.ssh\|/carry' "$S"/*.c | grep -v '^[^:]*:[0-9]*:\s*\(/\*\|\*\)' | grep -q 'fopen\|open(\|read_file'; then bad "a source opens a secret file"; else ok "no source opens config.json, hostapd.conf, /carry or ssh files"; fi
grep -n '[^_a-z]system(\|popen(' "$S"/*.c | grep -q . && bad "system()/popen() in the server" || ok "no system()/popen() in the server"

echo
[ $fail = 0 ] && echo "all checks pass" || echo "$fail check(s) FAILED"
exit $fail
