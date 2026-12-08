#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Host test for p2000-mcu-ready on a pseudo-terminal (no hardware).

    python3 -I p2000-mcu-ready-test.py [path/to/p2000-mcu-ready-host]

Without an argument the tool is compiled from p2000-mcu-ready.c next to this
file with the host's cc into a temporary directory. Checks:

  1 dry run (default and --dry-run, even after --send): prints the frame and
    writes nothing to the pty given with --tty
  2 --send writes exactly fa 00 13 59 02 02 00 b0 af and nothing else on a
    port left in cooked mode with IXON on after the "MCU" sent a 13/13 frame
    (its 0x13 bytes are XOFF to such a port)
  3 on a port already raw (the listener's settings) with MCU bytes waiting,
    --send writes exactly the frame and leaves those bytes unread
  4 bad arguments: exit 2 and nothing written
  5 the transmit gate (install kernel, patches/install-mcu-tx-gate.patch),
    simulated: --gate-file is a FIFO served by GateSim, which answers each
    command with a state line as the kernel attribute does and counts the
    bytes the pty receives while it is "open". The tool must open the gate
    before the first byte and close it after the last, send exactly the 9
    bytes inside that window and nothing outside it, and exit 4 when the gate
    reports anything but 9 sent, 0 dropped, idle; 1 (nothing written) when the
    gate does not open or cannot be reached.
  6 boot car settings (--settings-file): the six stock frames byte for byte,
    one gate session per frame in stock order after the ready frame; absent
    file = ready frame only; partial file = those IDs only; every invalid file
    (unknown or duplicate ID, bad number, value above the stock choice count,
    spaces, trailing text, CRLF) sends the ready frame only and exits 5; the
    dry run prints the frames; the default lookup order is in the source.
"""
import os
import pty
import select
import subprocess
import sys
import tempfile
import termios
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
FRAME = bytes.fromhex("fa 00 13 59 02 02 00 b0 af")
failed = 0


def check(cond, what):
    global failed
    print(("ok   " if cond else "FAIL ") + what)
    if not cond:
        failed += 1


def drain(master, settle=0.5):
    """Everything the slave side has written, waiting until it stays quiet."""
    out = b""
    end = time.time() + settle
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.05)
        if r:
            try:
                chunk = os.read(master, 4096)
            except OSError:
                break
            if not chunk:
                break
            out += chunk
            end = time.time() + settle
    return out


def run_reading(tool, args, master):
    """Run the tool while reading the pty master (tcdrain on a pty can wait
    for the reader); returns (returncode, stdout, stderr, bytes written)."""
    p = subprocess.Popen([tool, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    got = b""
    while p.poll() is None:
        got += drain(master, 0.05)
    got += drain(master)
    out, err = p.communicate(timeout=10)
    return p.returncode, out, err, got


class GateSim:
    """The kernel's p2000_tx_gate on a FIFO: one command in, one state line out."""

    def __init__(self, path, master, mode="ok"):
        self.path, self.master, self.mode = path, master, mode
        self.lock = threading.Lock()
        self.open = False
        self.inside = b""      # bytes the pty received while the gate was open
        self.cur = b""         # ... in the current/last session
        self.outside = b""     # ... while it was closed (a leak)
        self.cmds = []
        self.sent = self.dropped = 0
        self.stop = False
        os.mkfifo(path)
        threading.Thread(target=self.serve, daemon=True).start()
        threading.Thread(target=self.reader, daemon=True).start()

    def pump(self):
        while True:
            try:
                r, _, _ = select.select([self.master], [], [], 0)
            except (OSError, ValueError):
                return
            if not r:
                return
            try:
                b = os.read(self.master, 4096)
            except OSError:
                return
            if not b:
                return
            if self.open:
                self.inside += b
                self.cur += b
            else:
                self.outside += b

    def reader(self):
        while not self.stop:
            try:
                select.select([self.master], [], [], 0.02)
                with self.lock:
                    self.pump()
            except (OSError, ValueError):
                return

    def state(self):
        if self.open:
            return "open budget=%d sent=0 dropped=0 stale=0\n" % self.budget
        sent, dropped, idle = len(self.cur), 0, 1
        if self.mode == "sent8":
            sent -= 1
        if self.mode == "dropped":
            dropped = 1
        if self.mode == "busy":
            idle = 0
        return "closed sessions=1 sent=%d dropped=%d stale=0 idle=%d\n" % (sent, dropped, idle)

    def serve(self):
        while True:
            with open(self.path, "rb") as f:
                cmd = f.read().decode().strip()
            self.cmds.append(cmd)
            with self.lock:
                self.pump()
                if cmd.startswith("open ") and self.mode != "no-open":
                    self.budget = int(cmd.split()[1])
                    self.cur = b""
                    self.open = True
                elif cmd == "close" and self.mode != "stuck-open":
                    self.open = False
                line = self.state()
            with open(self.path, "w") as f:
                f.write(line)


def new_pty():
    master, slave = pty.openpty()
    name = os.ttyname(slave)
    # Cooked settings with IXON, as a port nobody has configured, but without
    # ECHO: an echoing port would send the "MCU" bytes straight back before
    # the tool even starts (seen in this test; nothing the tool can undo).
    t = termios.tcgetattr(slave)
    t[0] |= termios.IXON
    t[1] |= termios.OPOST
    t[3] &= ~termios.ECHO
    termios.tcsetattr(slave, termios.TCSANOW, t)
    return master, slave, name


def main():
    tool = sys.argv[1] if len(sys.argv) > 1 else None
    tmp = tempfile.mkdtemp(prefix="mcu-ready-test-")
    if not tool:
        tool = os.path.join(tmp, "p2000-mcu-ready-host")
        subprocess.check_call(["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-o", tool,
                               os.path.join(HERE, "p2000-mcu-ready.c")])

    # 1 dry runs
    for args in ([], ["--dry-run"], ["--send", "--dry-run"], ["-n", "--send"]):
        master, slave, name = new_pty()
        p = subprocess.run([tool, *args, "--tty", name], capture_output=True, text=True, timeout=10)
        got = drain(master, 0.3)
        check(p.returncode == 0 and "fa 00 13 59 02 02 00 b0 af" in p.stdout and "dry run" in p.stdout,
              "dry run %s prints the frame" % (args or "(default)"))
        check(got == b"", "dry run %s writes nothing to the tty (got %r)" % (args or "(default)", got))
        os.close(master)
        os.close(slave)

    # 2 send on a port nobody has configured (cooked, IXON on) after the MCU
    # has sent a 13/13 frame: its two 0x13 bytes are XOFF to that port
    mcu = bytes.fromhex("fa ba 13 13 01 0c 4d af")  # an MCU 13/13 status frame
    master, slave, name = new_pty()
    os.write(master, mcu)
    time.sleep(0.1)
    rc, out, err, got = run_reading(tool, ["--send", "--tty", name], master)
    check(rc == 0, "--send after XOFF exits 0 (rc %d, stderr %r)" % (rc, err))
    check(got == FRAME, "--send after XOFF wrote exactly %s (got %s)" % (FRAME.hex(" "), got.hex(" ")))
    t = termios.tcgetattr(slave)
    check(not (t[0] & termios.IXON) and not (t[1] & termios.OPOST),
          "port left raw like the listener sets it (no IXON, no OPOST)")
    os.close(master)
    os.close(slave)

    # 3 send next to the listener: port already raw (the listener's settings),
    # MCU bytes waiting unread; they must still be there afterwards
    master, slave, name = new_pty()
    t = termios.tcgetattr(slave)
    t[0] &= ~(termios.IXON | termios.IXOFF | termios.IXANY | termios.ICRNL | termios.BRKINT | termios.ISTRIP)
    t[1] &= ~termios.OPOST
    t[3] &= ~(termios.ICANON | termios.ECHO | termios.ISIG | termios.IEXTEN)
    termios.tcsetattr(slave, termios.TCSANOW, t)
    os.write(master, mcu)
    time.sleep(0.1)
    rc, out, err, got = run_reading(tool, ["--send", "--tty", name], master)
    check(rc == 0, "--send next to a raw listener exits 0 (rc %d, stderr %r)" % (rc, err))
    check(got == FRAME, "--send wrote exactly %s and nothing else (got %s)" % (FRAME.hex(" "), got.hex(" ")))
    os.set_blocking(slave, False)
    try:
        left = os.read(slave, 64)
    except BlockingIOError:
        left = b""
    check(left == mcu, "received bytes are left unread for the listener (%s)" % left.hex(" "))
    os.close(master)
    os.close(slave)

    # 4 usage errors
    master, slave, name = new_pty()
    for args in (["--bogus"], ["--send", "--tty"]):
        p = subprocess.run([tool, *args], capture_output=True, text=True, timeout=10)
        check(p.returncode == 2, "%s: usage error (rc %d)" % (args, p.returncode))
    p = subprocess.run([tool, "--send", "--tty", name, "extra"], capture_output=True, text=True, timeout=10)
    check(p.returncode == 2 and drain(master, 0.3) == b"", "extra argument: usage error, nothing written")
    os.close(master)
    os.close(slave)

    # 5 the transmit gate, simulated
    def gate_case(mode, cooked=False):
        master, slave, name = new_pty()
        if not cooked:
            t = termios.tcgetattr(slave)
            t[0] &= ~(termios.IXON | termios.IXOFF | termios.IXANY | termios.ICRNL)
            t[1] &= ~termios.OPOST
            t[3] &= ~(termios.ICANON | termios.ECHO | termios.ISIG | termios.IEXTEN)
            termios.tcsetattr(slave, termios.TCSANOW, t)
        else:
            os.write(master, mcu)
            time.sleep(0.1)
        sim = GateSim(os.path.join(tmp, "gate-%s-%d" % (mode, cooked)), master, mode)
        p = subprocess.Popen([tool, "--send", "--tty", name, "--gate-file", sim.path],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            out, err = p.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            p.kill()
            out, err = p.communicate()
        time.sleep(0.3)
        with sim.lock:
            sim.pump()
        sim.stop = True
        os.close(master)
        os.close(slave)
        return p.returncode, out, err, sim

    for cooked in (False, True):
        rc, out, err, sim = gate_case("ok", cooked)
        what = "cooked IXON port after an MCU frame" if cooked else "raw port"
        check(rc == 0, "gate, %s: exits 0 (rc %s, stderr %r)" % (what, rc, err))
        check(sim.inside == FRAME, "gate, %s: exactly the frame while open (%s)" % (what, sim.inside.hex(" ")))
        check(sim.outside == b"", "gate, %s: nothing while closed (%s)" % (what, sim.outside.hex(" ")))
        check(sim.cmds == ["open 9", "close"], "gate, %s: commands open 9 then close (%s)" % (what, sim.cmds))
        check(not sim.open, "gate, %s: left closed" % what)
    rc, out, err, sim = gate_case("no-open")
    check(rc == 1 and sim.inside + sim.outside == b"",
          "gate that does not open: exit 1, nothing written (rc %s, %r)" % (rc, (sim.inside + sim.outside).hex(" ")))
    check(sim.cmds == ["open 9", "close"], "gate that does not open: closed anyway (%s)" % sim.cmds)
    for mode, why in (("sent8", "8 sent"), ("dropped", "1 dropped"), ("busy", "transmitter busy")):
        rc, out, err, sim = gate_case(mode)
        check(rc == 4 and "wanted exactly 9, 0, 1" in err, "gate reports %s: exit 4 (rc %s, %r)" % (why, rc, err.strip()))
    rc, out, err, sim = gate_case("stuck-open")
    check(rc == 4 and "GATE NOT CLOSED" in err, "gate that stays open: exit 4, reported (rc %s)" % rc)
    master, slave, name = new_pty()
    p = subprocess.run([tool, "--send", "--tty", name, "--gate-file", os.path.join(tmp, "no-such-gate")],
                       capture_output=True, text=True, timeout=10)
    check(p.returncode == 1 and drain(master, 0.3) == b"" and "cannot open the gate" in p.stderr,
          "unreachable gate: exit 1, nothing written (rc %d)" % p.returncode)
    os.close(master)
    os.close(slave)

    # 6 boot car settings
    SIX = {
        0x83: "fa 00 16 83 01 01 6f af", 0x8a: "fa 00 16 8a 01 02 65 af",
        0x84: "fa 00 16 84 01 00 69 af", 0x87: "fa 00 16 87 01 00 6a af",
        0x93: "fa 00 16 93 01 01 7f af", 0x94: "fa 00 16 94 01 01 78 af",
    }
    DEFAULT = "# this unit\n0x83=1\n0x8A=2\n0x84=0\n0x87=0\n0x93=1\n0x94=1\n"
    # (hex digits of IDs are case-insensitive in the file; order in the file is irrelevant)

    def settings_case(text, tag, extra=()):
        master, slave, name = new_pty()
        t = termios.tcgetattr(slave)
        t[0] &= ~(termios.IXON | termios.IXOFF | termios.IXANY | termios.ICRNL)
        t[1] &= ~termios.OPOST
        t[3] &= ~(termios.ICANON | termios.ECHO | termios.ISIG | termios.IEXTEN)
        termios.tcsetattr(slave, termios.TCSANOW, t)
        conf = os.path.join(tmp, "conf-" + tag)
        if text is not None:
            with open(conf, "wb") as fh:
                fh.write(text if isinstance(text, bytes) else text.encode())
        sim = GateSim(os.path.join(tmp, "gate-set-" + tag), master, "ok")
        p = subprocess.Popen([tool, "--send", "--tty", name, "--gate-file", sim.path,
                              "--settings-file", conf, *extra], stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, text=True)
        try:
            out, err = p.communicate(timeout=20)
        except subprocess.TimeoutExpired:
            p.kill()
            out, err = p.communicate()
        time.sleep(0.3)
        with sim.lock:
            sim.pump()
        sim.stop = True
        os.close(master)
        os.close(slave)
        return p.returncode, out, err, sim

    ALL = FRAME + b"".join(bytes.fromhex(v) for v in SIX.values())
    rc, out, err, sim = settings_case(DEFAULT, "default")
    check(rc == 0, "settings: default file exits 0 (rc %s, %r)" % (rc, err))
    check(sim.inside == ALL, "settings: ready frame then the six stock frames in stock order (%s)" % sim.inside.hex(" "))
    check(sim.outside == b"", "settings: nothing while the gate is closed")
    check(sim.cmds == ["open 9", "close"] + ["open 8", "close"] * 6, "settings: one gate session per frame (%s)" % sim.cmds)
    for v in SIX.values():
        check(v in out, "settings: frame logged in hex: %s" % v)
    rc, out, err, sim = settings_case(None, "absent")
    check(rc == 0 and sim.inside == FRAME and sim.cmds == ["open 9", "close"],
          "settings: no file sends the ready frame only (rc %s, %s)" % (rc, sim.cmds))
    rc, out, err, sim = settings_case("0x94=0\n0x83=2\n", "partial")
    f94 = bytes.fromhex("fa 00 16 94 01 00 79 af")
    x = 0xfa ^ 0x16 ^ 0x83 ^ 1 ^ 2
    f83 = bytes([0xfa, 0, 0x16, 0x83, 1, 2, x, 0xaf])
    check(rc == 0 and sim.inside == FRAME + f83 + f94, "settings: partial file sends those IDs only, stock order (%s)" % sim.inside.hex(" "))
    rc, out, err, sim = settings_case("0x84=6\n", "x5")
    f84 = bytes.fromhex("fa 00 16 84 01 1e 77 af")
    check(rc == 0 and sim.inside == FRAME + f84, "settings: 0x84 index 6 is sent as 30 seconds (%s)" % sim.inside.hex(" "))
    bad = {
        "unknown-id": "0x85=1\n", "decimal-id": "131=1\n", "dup": "0x83=1\n0x83=1\n",
        "range83": "0x83=4\n", "range8a": "0x8a=3\n", "range84": "0x84=7\n", "range87": "0x87=3\n",
        "range93": "0x93=2\n", "range94": "0x94=2\n", "negative": "0x83=-1\n", "empty-value": "0x83=\n",
        "hexvalue": "0x83=0x1\n", "space": "0x83 = 1\n", "trailing": "0x83=1 \n", "text": "0x83=1x\n",
        "crlf": "0x83=1\r\n", "noeq": "0x83\n", "prefix": "0x\n", "garbage": "volume=3\n",
        "late-bad": "0x83=1\n0x8a=9\n", "huge": "0x83=99999999999999999999\n",
        "long": "# " + "x" * 200 + "\n",
    }
    for tag, text in bad.items():
        rc, out, err, sim = settings_case(text, "bad-" + tag)
        check(rc == 5 and sim.inside == FRAME and sim.cmds == ["open 9", "close"],
              "settings: invalid file (%s) sends the ready frame only, exit 5 (rc %s, %s)" % (tag, rc, sim.cmds))
    # dry run prints the frames, opens nothing
    conf = os.path.join(tmp, "conf-dry")
    with open(conf, "w") as fh:
        fh.write(DEFAULT)
    p = subprocess.run([tool, "--settings-file", conf], capture_output=True, text=True, timeout=10)
    check(p.returncode == 0 and all(v in p.stdout for v in SIX.values()), "settings: dry run prints all six frames")
    p = subprocess.run([tool, "--settings-file"], capture_output=True, text=True, timeout=10)
    check(p.returncode == 2, "settings: --settings-file without a path is a usage error")

    # 7 --settings-only
    SO = ("--settings-only",)
    rc, out, err, sim = settings_case(DEFAULT, "so-default", SO)
    check(rc == 0, "settings-only: default file exits 0 (rc %s, %r)" % (rc, err))
    check(sim.inside == ALL[len(FRAME):], "settings-only: the six stock frames, no 13/59 (%s)" % sim.inside.hex(" "))
    check(sim.outside == b"", "settings-only: nothing while the gate is closed")
    check(sim.cmds == ["open 8", "close"] * 6, "settings-only: one gate session per frame (%s)" % sim.cmds)
    check("13/59" not in out and all(v in out for v in SIX.values()), "settings-only: frames logged, no 13/59 line")
    rc, out, err, sim = settings_case("0x94=0\n0x83=2\n", "so-partial", SO)
    check(rc == 0 and sim.inside == f83 + f94 and sim.cmds == ["open 8", "close"] * 2,
          "settings-only: partial file sends those IDs only (%s)" % sim.inside.hex(" "))
    rc, out, err, sim = settings_case(None, "so-absent", SO)
    check(rc == 0 and sim.cmds == [] and sim.inside == b"", "settings-only: no file, nothing opened (rc %s, %s)" % (rc, sim.cmds))
    rc, out, err, sim = settings_case("# nothing\n", "so-empty", SO)
    check(rc == 0 and sim.cmds == [], "settings-only: no settings, nothing opened (rc %s)" % rc)
    for tag in ("dup", "range84", "crlf", "late-bad"):
        rc, out, err, sim = settings_case(bad[tag], "so-bad-" + tag, SO)
        check(rc == 5 and sim.cmds == [] and sim.inside == b"",
              "settings-only: invalid file (%s) sends nothing, exit 5 (rc %s, %s)" % (tag, rc, sim.cmds))
    p = subprocess.run([tool, "--settings-only", "--settings-file", conf], capture_output=True, text=True, timeout=10)
    check(p.returncode == 0 and "13/59" not in p.stdout and all(v in p.stdout for v in SIX.values()),
          "settings-only: dry run prints the six frames and no 13/59")

    print("%d failed" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
