# Web page in the root image, with an on-screen switch (2026-12-08)

Offline work: nothing here has run on the unit, nothing was sent to it. Labels as in
`research/webui/README.md`: **[V]** verified here, **[I]** inference, **[U]** unknown until the unit.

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
  page greys the controls out; creating or removing the file needs no restart. Never `--write`. The DSP and
  test-signal tools are passed only if present in `/run/p2000-modules/bin/`. The server never opens a
  socket to the MCU itself; only `openp2000-dsp` does, and only on a write request [V test:
  `test_write_switch_file_is_checked_at_every_request`].
- No secrets served or logged: the server has no code path opening `config.json`, `hostapd.conf`,
  `udhcpd.conf`, `/carry` or ssh files (the shell test greps for it); logs come from an allowlist and lines
  naming a secret are withheld. No `system()`/`popen()`; the only child is the DSP tool with server-built argv.
- Off by default: the image ships no `webui.conf` and no `dsp-eq.enable` (checked in `check-inside.sh`).

## Footprint [I]

Off: zero (no process; one `grep` of a 3-line file at the end of `openp2000-carplay start`, a sleeping
`sh` waiter only when enabled, ~0.5 MiB for ~1 min). On: one process, RSS about 150-250 KiB idle (static
musl), zero wake-ups while nobody looks, nice 15 from the script plus nice 19 + `SCHED_IDLE` set by the server
itself, `RLIMIT_DATA` 8 MiB; a status request is about 40 small file reads and one livi-core hello (budget
<= 10 ms CPU). Image: +112 KB (squashfs about 50 KB). Started after CarPlay's start, so it is off the
first-picture path by construction; its effect on a running session is to be measured on the unit.

## Tests

| What | How | Result |
| --- | --- | --- |
| Start/stop/idempotence, nice, pair-code modes, write switch over HTTP, Host guard, re-entry from the root, loop guard, missing binary, the boot hook (waits for done + delay, honours the file), source greps | `sh kernel-boot/k612/rootfs/test-webui-service.sh` (host, uses `webui/build/host/openp2000-webui` from `make`) | all pass (also with the stand-in server) |
| Server | `cd kernel-boot/k612/webui && make test` | 22 Python (one new: write-file switch) + 12 node tests pass |
| In the image | `rootfs/check-inside.sh` "web page" section (binary static ARM when present, nothing enabled shipped, `start web` fails cleanly without an outside) | written, **not run** (shared image check) |
| UI | `cargo test -p livi-ui-model`: 117 pass (5 new in `web_setting`); simulator `--check` passes with a fake `openp2000-services` (off, on with code and address, off, failing start) | pass (aarch64 Linux container, offline) |

## Open

1. `chroot /proc/1/root` from the root (and running the script under the initramfs BusyBox: `nice`, `grep -qx`,
   `sleep`, `kill` are used; `flock` is optional) **[U]**.
2. The test-signal helper (`openp2000-testsignal`) and `POST /api/measure` are still open items of the prototype.
3. The page shows the code to anyone looking at the screen; it is a pairing aid, not a password, but the
   lockout and per-start code are what protect the writes (which are off without `dsp-eq.enable` anyway).
4. The on-screen DSP page's own gate (`dsp-eq.enable`) is another agent's: the web part only reads the file.
5. `Condition::Always` is a one-line addition to LIVI's node model (rebase-friendly; could instead be a new
   read-only row kind).
