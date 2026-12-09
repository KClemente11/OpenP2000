# Web page in the root image, with an on-screen switch (2026-12-08)

Offline work: nothing here has run on the unit, nothing was sent to it. Labels as in
`research/webui/README.md`: **[V]** verified here, **[I]** inference, **[U]** unknown until the unit.

**2026-12-09: the first start on the unit failed (`nice: not found`). Finding, fix and what to check on
the car are in a section near the end; the text below is corrected where it was wrong. Later the same
day the owner found the page working and its EQ test answering "backend not available": see the last
section.**

## What it is

- **Settings > System > Web interface** (switch, default off), the address and the pairing code.
  The choice is `/var/lib/openp2000/webui.conf` (`enabled=1|0`), kept in the NAND state
  (`NAND_STATE_COPY` in `install/nand-root.sh`: the one initramfs-side edit, unavoidable for persistence).
- `openp2000-services start web [--if-enabled] | stop web | status web` starts and stops the server,
  `/usr/lib/openp2000/openp2000-webui` (112 KB static, from `webui/build-armv7.sh`, put in the image by
  `rootfs/build.sh` when the file exists; without it the on-screen row is hidden).
- Boot: `openp2000-carplay start` ends with `web_late`: if `enabled=1`, a detached niced waiter waits for the
  autostart's `done` (CarPlay's start is over), then 20 s (`OPENP2000_WEB_DELAY`), then
  `openp2000-services start web --if-enabled`. Nothing else waits for it.
- Patches for the fork: `patches-proposed/ui-0024` (model: page, file, start/stop, tests) and `ui-0025`
  (UI wiring, simulator check). Screens were in `research/screens-webui/` (these screenshots showed the car maker's logo and were removed from the repository; they can be regenerated with the simulator's `--check`).

## Why these choices

1. **Where it runs: outside the root, like the UI.** The page's data (`/var/log/mcu.log`, the autostart status,
   the Wi-Fi clients, kernel messages) is in the initramfs namespace; the root is a plain chroot at `/newroot`,
   so it cannot see them. `openp2000-services web` therefore runs outside: called from outside (the UI does,
   `sh /newroot/usr/local/sbin/openp2000-services start web`) it runs as is; called from inside the root
   (`openp2000-carplay`, a shell over SSH) it re-enters with `chroot /proc/1/root` [I: needs PID 1's root to be the
   initramfs root; the unit's init is the initramfs `/init`, not switch_root'd; **[U]** on the unit]. No
   initramfs script was edited for the start.
2. **Boot hook in `openp2000-carplay`, not the autostart.** It is root-side (changeable without a kernel image),
   already runs once per CarPlay start, and the Wi-Fi watcher's late start goes through it too. The waiter is
   idempotent (a second one finds the server running) and `--if-enabled` re-reads the file, so a toggle off
   while it waits wins. If CarPlay never starts (no access point config) the page does not start either: the
   page is only reachable on that access point anyway.
3. **Toggle = file first, then service** on a helper thread (as the Car Setting page does), so the UI thread
   never waits and a failed start is shown in the page title while the choice stays saved.
4. **Names in one place**: `WEB_*` variables at the top of the web part (service name, root path, conf, run dir,
   listen address); `HOST`/`ADDRESS` consts in `web_setting.rs`; the server's own host names are in
   `webui/src/webui.c`. The OpenMMI -> OpenP2000 pass touches these.

## Security

- Bound to `192.168.43.1:80` only (default in the script; retried every 5 s until wlan0 has it).
- Pairing code (6 digits, new at every start) in `/run/openp2000-webui/pair-code`, dir 0700, file 0600, removed
  on stop. Shown on the unit's screen only while the switch is on. Sessions, CSRF, Host guard, lockout, CSP
  as in `research/webui/README.md` section 4 [V host tests].
- **DSP writes need a separate switch**: the server is started with `--write-file /etc/openp2000/dsp-eq.enable`
  (inside the root), checked **at every request**: without the file, `POST /api/dsp/*` returns 403 and the
  page greys the controls out; creating or removing the file needs no restart. Never `--write`. The DSP
  tool is passed only if present in `/run/p2000-modules/bin/`, the test-signal tool only if present in the
  root (`/usr/lib/openp2000/openp2000-testsignal`). The server never opens a
  socket to the MCU itself; only `openp2000-dsp` does, and only on a write request [V test:
  `test_write_switch_file_is_checked_at_every_request`].
- No secrets served or logged: the server has no code path opening `config.json`, `hostapd.conf`,
  `udhcpd.conf`, `/carry` or ssh files (the shell test greps for it); logs come from an allowlist and lines
  naming a secret are withheld. No `system()`/`popen()`; the only children are the DSP tool and the test-signal tool, with server-built argv.
- Off by default: the image ships no `webui.conf` and no `dsp-eq.enable` (checked in `check-inside.sh`).

## Footprint [I]

Off: zero (no process; one `grep` of a 3-line file at the end of `openp2000-carplay start`, a sleeping
`sh` waiter only when enabled, ~0.5 MiB for ~1 min). On: one process, RSS about 150-250 KiB idle (static
musl), zero wake-ups while nobody looks, nice 19 + `SCHED_IDLE` set by the server itself (the script does
not call `nice`: the initramfs BusyBox has none), `RLIMIT_DATA` 8 MiB; a status request is about 40 small file reads and one livi-core hello (budget
<= 10 ms CPU). Image: +112 KB (squashfs about 50 KB). Started after CarPlay's start, so it is off the
first-picture path by construction; its effect on a running session is to be measured on the unit.

## Tests

| What | How | Result |
| --- | --- | --- |
| **The start outside the root, under the initramfs BusyBox** (added 2026-12-09) | `rootfs/test-webui-outside.sh` in `p2000-k419:0.3` (chroot with the real ARM BusyBox; host mode elsewhere) | 34 checks pass; fails on the old script with the unit's own error |
| Start/stop/idempotence, nice, pair-code modes, write switch over HTTP, Host guard, re-entry from the root, loop guard, missing binary, the boot hook (waits for done + delay, honours the file), source greps | `sh kernel-boot/k612/rootfs/test-webui-service.sh` (host, uses `webui/build/host/openp2000-webui` from `make`) | all pass (also with the stand-in server) |
| Server | `cd kernel-boot/k612/webui && make test` | 22 Python (one new: write-file switch) + 12 node tests pass |
| In the image | `rootfs/check-inside.sh` "web page" section (binary static ARM when present, nothing enabled shipped, `start web` fails cleanly without an outside) | written, **not run** (shared image check) |
| UI | `cargo test -p livi-ui-model`: 117 pass (5 new in `web_setting`); simulator `--check` passes with a fake `openp2000-services` (off, on with code and address, off, failing start) | pass (aarch64 Linux container, offline) |

## Open

1. `chroot /proc/1/root` from the root: worked on the unit on 2026-12-09 (the boot hook's start reached the
   outside and wrote its timing lines there). Running under the initramfs BusyBox: **failed there** (`nice`),
   fixed and now tested, see the last section.
2. The test-signal helper was added on 2026-12-09 (last section). `POST /api/measure` is still open.
3. The page shows the code to anyone looking at the screen; it is a pairing aid, not a password, but the
   lockout and per-start code are what protect the writes (which are off without `dsp-eq.enable` anyway).
4. The on-screen DSP page's own gate (`dsp-eq.enable`) is another agent's: the web part only reads the file.
5. `Condition::Always` is a one-line addition to LIVI's node model (rebase-friendly; could instead be a new
   read-only row kind).

## 2026-12-09: the server did not start on the unit (`nice: not found`), fix and test

**Seen on the unit** (owner switched Web interface on in Settings; phone could not connect):

```
48.38 services web start
48.42 services web exited (see /run/openp2000-webui.log)
/run/openp2000-webui.log:  /newroot/usr/local/sbin/openp2000-services: exec: line 202: nice: not found
```

`start_web` ran `exec nice -n 15 <server>`. The web part runs outside the root, where the only userland is the
initramfs BusyBox (Debian bookworm `busybox-static` 1.35.0 armel, `k419/Dockerfile`), and that build has no
`nice` applet. Nothing listened on port 80. Two more faults hid it:

- `openp2000-services start web` **returned 0** (`start()` ended the web case with `return 0`), so the UI's
  `Status::Failed` was never reached and the page showed nothing wrong.
- A start at boot (the hook in `openp2000-carplay`) is not run by the UI at all: the page had no way to know.

Second finding: the owner typed `https://openp2000.local/`. The server speaks plain http on
`192.168.43.1:80`; nothing listens on 443.

### What was checked outside the root [V unless marked]

The applet list from the unit (`busybox --list`, 269 names) is now `initramfs/busybox-applets.txt`; the build
image's `/opt/busybox-armel/bin/busybox` prints the same 269 names (the test compares them).
Not there: `nice`, `nohup`, `flock`, `pkill`, `pgrep` (and no `dbus-send`, `curl`). There: `renice`, `ionice`,
`setsid`, `taskset`, `timeout`, `pidof`, `killall`, `mkpasswd`, `wget`, `netstat`.

| What runs outside | Commands and paths | Result |
| --- | --- | --- |
| `openp2000-services` web part (`start/stop/status web`, `alive`, `ready`, `stamp`, `stopone`, `lock`, `web_*`) | `id cut cat grep mkdir rm sleep tail sed`, builtins `kill echo [ eval trap exec`; `mkdir -p -m 0700`, `sleep 0.1`, `grep -qx`, `9>&-` on a closed fd | **`nice` missing: removed** (the server sets nice 19 and `SCHED_IDLE` itself, `webui.c lower_priority`). `flock` missing: `lock()` skipped it, so two starts at once (the switch while the boot hook fires) could start two servers; **now a directory lock** where there is no `flock`. The rest runs under the real BusyBox ash (fractional `sleep`, `mkdir -m` included) |
| `web_late` in `openp2000-carplay` | `setsid nice sh grep sleep`, then `openp2000-services start web --if-enabled` | runs **inside** the root (coreutils), re-enters with `chroot /proc/1/root /bin/sh /newroot/...`: fine, unchanged |
| the server | `--dsp`/`--tone` only when the files exist in `/run/p2000-modules/bin` (outside); livi-core socket default `/newroot/run/user/0/livi/core.sock` (the root's, seen from outside: the same path the autostart gives the UI); logs and `/proc`, `/sys`, `/run/p2000-*.status` outside; one `execv` of the DSP tool, no shell | fine, unchanged. Needs `/dev/urandom` (there) |
| UI, Web interface page | `sh /newroot/usr/local/sbin/openp2000-services start|stop web`; reads `/newroot/var/lib/openp2000/webui.conf`, `/run/openp2000-webui/pair-code` (and now `error`) | `sh` is BusyBox ash; fine |
| UI, SSH access page | `/bin/p2000-ssh status|on|off|newpass` | its commands (`id grep mkdir chmod sleep dd od tr wc sha256sum cut xxd base64 cat mv cp sync pidof awk sed mkpasswd rm`) are all applets; `install/ssh-access-test.sh` already runs it under the same BusyBox |
| UI, Equalizer | `/run/p2000-modules/bin/openp2000-dsp --send ...` (a static C tool, no shell); files through `OPENP2000_DSP_FILE`/`_ENABLE` = `/newroot/...` set by `p2000-autostart` | fine (confirmed working on the car earlier) |
| UI, Call quality | no command; writes `OPENP2000_CALL_AUDIO_FILE` = `/newroot/var/lib/openp2000/call-audio.conf` (set by `p2000-autostart`) | fine |

### Fix

- `openp2000-services`: no `nice`; a directory lock without `flock`; a start whose server is gone
  **returns 1**, prints `openp2000-services: web: could not start: <reason> (log ...)` on stderr, writes the
  reason (the last line of the server's log, shell prefixes removed) to `/run/openp2000-webui/error` and a
  `web failed: <reason>` timing line; `status web` repeats it; `stop web` and the next start clear it.
  A test hook `OPENP2000_SERVICES_PATH` for the host mode of the test.
- UI, `patches-proposed/ui-0034`: a **Status** row (`Off`, `Starting...`, `On`, `Failed: <reason>`), the title
  `Web interface - could not start`; the reason is the script's stderr line or, for a start at boot, the
  `error` file. Addresses with the scheme on two rows: `http://openp2000.local  (not https)` and
  `http://192.168.43.1`. With the unit's failure the page would have read `Failed: nice: not found`.
- Test `rootfs/test-webui-outside.sh` (see Tests), a static guard in `check-inside.sh`, and a paragraph in
  `CONTRIBUTING.md`: a script that runs outside the root is tested under the initramfs BusyBox.

### HTTPS: plain http only, said on the page

- Decided: **http only, documented and shown** (`not https` beside the address). A listener on 443 that only
  closes gives the same browser error as no listener; a redirect to http needs a TLS handshake first, so
  it needs a certificate; no public authority issues one for `.local` or `192.168.43.1`, and a self-signed
  one puts a warning page in front of every visit. Not worth it for a page on the car's own Wi-Fi behind a
  pairing code.
- What the phone does **[I, not tested]**: a typed `https://openp2000.local` gets a refused connection on 443
  and Safari reports that it cannot connect; it does not fall back to http for an address typed with
  `https://`. A typed bare `openp2000.local` is opened as http by default; with Safari's optional
  "not secure connection" warning (iOS 18.2 and later, off by default) or another browser's https-first
  mode the browser tries https first and then offers http after a warning. So the reliable instruction is
  the full `http://openp2000.local`, or `http://192.168.43.1`.

### mDNS (`openp2000.local`)

`rootfs/files/etc/avahi/avahi-daemon.conf`: `host-name=openp2000`, `use-ipv4=yes`, `allow-interfaces=wlan0`,
`publish-addresses=yes`, `disable-publishing=no` [V, read]. avahi-daemon is started by the `bt` part before
CarPlay, in the root, which shares the network namespace. On an earlier image the name resolved and answered
ping from a Mac on the unit's network (docs/KERNEL_612.md). **[U]**: from the iPhone on this image; whether
Safari prefers the AAAA record avahi also publishes (`use-ipv6=yes`; the server listens on IPv4 only, so
that costs at most a fallback delay). The number always works without mDNS.

### To check on the car after the next flash (read-only, over SSH, outside the root)

```sh
grep ' services web' /run/p2000-boot-times            # web start, web ready (not: exited, failed)
cat /run/openp2000-webui.log                          # "listening on 192.168.43.1:80 (write actions off)"
sh /newroot/usr/local/sbin/openp2000-services status web   # web: running ..., web: enabled
ls -l /run/openp2000-webui/                           # pair-code, 0600, in a 0700 directory; no "error"
netstat -ltn | grep -E ':(80|443) '                   # 192.168.43.1:80 only; nothing on 443
p=$(pidof openp2000-webui); awk '{print "nice", $19}' /proc/$p/stat    # nice 19
wget -q -S -O /dev/null http://192.168.43.1/ 2>&1 | head -n 1          # HTTP/1.1 200 OK
```

From a Mac on the unit's Wi-Fi: `dns-sd -G v4 openp2000.local` (192.168.43.1), `curl -sI http://openp2000.local/`
(200). On the phone: `http://openp2000.local`, then the pairing code from the Settings page. On the
screen: Settings > System > Web interface shows Status `On`, both addresses and the code.

## 2026-12-09: the test signal (`openp2000-testsignal`)

**Seen on the car** (owner): the page works; the EQ test answers "backend not available". The server passed
`--tone` only if `openp2000-testsignal` existed, and the only one ever written was the host mock.

Everything below is built and tested offline. **Nothing was installed on the unit; no sound has come out of
the car.**

### Design

- `webui/src/testsignal.c`, a static 46 KB ARM binary from `webui/build-armv7.sh`, installed by
  `rootfs/build.sh` and `rootfs/rebin.sh` as `/usr/lib/openp2000/openp2000-testsignal`. In the root, not in
  the kernel's modules image (about 100 KB spare there). The server, outside, runs it by path:
  `--tone /newroot/usr/lib/openp2000/openp2000-testsignal`.
- It generates the samples itself (48 kHz S16 stereo, both channels equal; pink noise or a 20 Hz-20 kHz
  logarithmic sweep) and pipes them to the root's `/usr/bin/pacat`, after `chroot /newroot` with
  `XDG_RUNTIME_DIR=/run/user/0` and the pulse socket: the same sound server and default sink (`ark_dac`) as
  CarPlay's audio. No new Debian package (`pacat` and `pactl` are in the NAND root).
- The request returns after about 0.3 s; a detached process plays. It resets the scheduling it inherits
  from the server (`SCHED_IDLE`, nice 19, the 8 MiB data limit, now a soft limit only), which would starve
  a player.

### Limits

| What | Value |
| --- | --- |
| Level | RMS at most -20 dBFS (0 dBFS = full-scale square wave), whatever is asked; no sample above -6 dBFS; the sweep peaks at -17 dBFS. 0.1 s fade in and out |
| Duration | at most 30 s (the page asks 20 s, the live measurement 14 s) |
| Ends without the server | the generator's sample count and wall-clock deadline (seconds + 3), the player's `alarm(seconds + 5)`, the generator's `alarm(seconds + 8)`, `PR_SET_PDEATHSIG` on the player |
| Stop | the page's Stop button; a new signal replaces the old one; `stop web` ends it |
| Calls | refused while anything records from the sound server (`pactl list short source-outputs`: call, Siri) or the call canceller runs; stopped when the canceller starts |
| Never | no volume read or set, nothing sent to the MCU, no file written but its pid file in `/run` |

Not covered: Siri starting during a signal is not detected (only the call canceller is polled), and the
signal mixes with whatever is playing.

### The page

- Without the tool: "Test signal not available on this build", buttons disabled (`/api/info` has `tone`);
  the endpoint answers 503 with the same words. A refusal is shown with its message.
- **Offered**: "Play pink noise (20 s)" and Stop, "Add a recording" (analysed in the browser). The sweep is in
  the API only. No per-channel signal.
- **Needs a secure context** (not on plain http): "Measure this position" with the phone's microphone.
- The Equaliser card, "Propose EQ", Apply, Undo and Reset: they failed because `openp2000-dsp` had no
  `--json` mode (only the host mock did). Added afterwards: see "The web equaliser" below.

### Tests

| What | Result |
| --- | --- |
| `make -C kernel-boot/k612/webui test`: `tests/test_testsignal.py` (format, level, duration, pink slope, stop, deadlines, call and microphone refusal; fake pacat) and `tests/test_webui.py` (the real tool behind the server, tool absent) | 12 node, 24 server, 12 tool tests pass |
| `rootfs/test-webui-outside.sh` under the initramfs BusyBox, with `--cap-add SYS_NICE`, with native and with the ARM binaries (emulated) | all pass. Without the capability docker cannot lower the server's nice value again and the scheduling-policy check fails |
| `rootfs/test-webui-service.sh` | pass |
| `rootfs/check-inside.sh` on a root made by `rebin.sh`: fails without the tool; plays through a real PipeWire with null ARK nodes (linked to `ark_dac`, stop, self-end, refusals) | 0 failed checks (stick root only; `rootfs-nand/build.sh` not run) |

### To check on the car after the next flash (owner's approval first)

1. Volume low. Settings > System > Web interface on, pair, Sound tab: "Play pink noise" is audible for
   20 s; Stop ends it at once.
2. With CarPlay connected and idle it is **not** refused with "the microphone is in use" (something that
   records permanently would block every test).
3. During a phone call and during Siri it is refused; a call arriving during the noise stops it.
4. No dropouts in it or in CarPlay audio; `pidof pacat` is empty afterwards.
5. Which source the car's amplifier must be on for the SoC's DAC to be heard.

## The web equaliser (2026-12-09): `openp2000-dsp --json`

Built and tested offline. **Not run on the unit.**

**Contract** (server: `webui/src/dsp.c`, one JSON object per call):

| Command | Does | Exit / HTTP |
| --- | --- | --- |
| `get` (`status`) | `{enabled, saved, applied, default, limits}`; sends and writes nothing, with or without the switch | 0 / 200 |
| `set`, request on stdin | `{"eq":{"bands":[16],"preset"}, "apply":true}` or `{"bands":[{"index",…}], "apply":true}`; unknown or repeated keys, out-of-range values and more than 8 KiB are refused; without `apply` it only checks | 0 / 200, 2 / 400 |
| `reset --apply` | the factory flat equaliser | as `set` |
| `save` | writes nothing (applying already saved) | 0 / 200 |
| any change without `dsp-eq.enable` | `not_enabled`, nothing sent or written | 8 / 403 |

Also: 1 not sent (500), 3 no transmit gate (501), 4 gate report wrong (500), 6 another sender (429),
7 cannot write the file (500).

**One state, shared with the screen.**

- `/var/lib/openp2000/dsp-eq.conf` is the equaliser, in the screen's format. Applying from the page writes
  it (temporary file, rename), then sends it; if the send fails the old file is put back. The screen reads
  the file every time it draws the page; the web page reads it when the Sound tab is opened.
- `dsp-eq.conf.sent` (new, in `NAND_STATE_COPY`) records what the MCU was last sent (`applied`), by either
  side. It is kept across restarts because the MCU keeps the values.
- The screen keeps the file's frequencies and Q when a band is turned, but a preset or Reset there puts the
  factory ones in the file and it asks for gains only. When the record says the MCU holds other frequencies
  or Q, the tool then sends all three frames.
- Both take `/run/p2000-mcu-tx.lock`; the tool reads the file again under the lock. The screen writes the
  file without the lock, so two changes in the same instant end as "the last one wins", and the MCU ends
  with what the file holds once the screen's send has run.
- Limit: the screen has fixed band names. A frequency moved by the page shows under the usual name.
- `openp2000-services` now gives the server `OPENP2000_DSP_FILE` and `OPENP2000_DSP_ENABLE` (`/newroot/…`).

**To the MCU:** only 11/51, 11/70, 11/71 through the gate, same ranges, lengths and 50 ms spacing as
before. The JSON mode waits 250 ms before each send, sends 11/51 always and 11/70 and 11/71 only when they
differ from the record (or there is none). It leaves the server's SCHED_IDLE and nice 19 first, so that it
cannot stall inside an open gate.

**Apply / Undo / Reset.** There is no temporary apply: the MCU stores what it is sent, and nothing resends
a start-up equaliser, so "not kept until Keep" could not be made true. The page's wording changed instead
and the Keep button is gone. Apply and Reset are kept at once; Undo sends back what the page showed before,
while that page stays open.

**Needs a new root image and a new kernel** (the tool is in the kernel's modules image; the page, server,
`openp2000-services` in the root). Tool size, static ARM stripped: 489,964 to 510,444 bytes; in an lz4
squashfs of its own +17 KB. The zImage was not rebuilt (about 100 KB was spare under the cap).

**Tests:** `tools/openp2000-dsp-test.py` (127 checks, host and `p2000-k419:0.3`), `webui/tests/test_webui.py`
class `RealDsp` (the real tool behind the server, pty and simulated gate), `rootfs/test-webui-outside.sh`
(the tool run outside the root on the root's files), `install/nand-test.sh`.

**To check on the car** (owner's approval first; volume low):

1. Change a band on the screen, open the Sound tab: the same value is shown.
2. Apply a proposal: audible; `/var/log` or the page reports no error; the screen shows the gains.
   This is the first time 11/70 and 11/71 with non-factory values reach the MCU from Linux.
3. Undo and Reset to flat are audible; the screen follows.
4. After Apply, choose a preset on the screen: it sounds like that preset.
5. Power off for a minute: the equaliser sounds and reads the same.
6. No dropouts in CarPlay audio while applying.
