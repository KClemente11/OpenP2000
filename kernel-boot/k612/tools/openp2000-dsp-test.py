#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
# SPDX-FileCopyrightText: 2026 Yoni Gozman
"""Host test for openp2000-dsp on a pseudo-terminal (no hardware, no MCU).

    python3 -I openp2000-dsp-test.py [path/to/openp2000-dsp-host]

Without an argument the tool is compiled from openp2000-dsp.c next to this file.
Checks (frames are computed here independently, byte for byte):

  1 flat EQ: 11/51 = fa 00 11 51 10 12*16 aa af (README), 11/70 and 11/71 lengths
  2 frame rule: length byte, XOR over FA..payload, AF end, for a custom EQ
  3 dry run (default, --dry-run, --send --dry-run) prints, writes nothing
  4 --send without the enable file: exit 8, gate never touched, nothing written
  5 --send with the enable file: one gated session per frame (open 23, open 39,
    open 39), frames exactly, nothing while the gate is closed
  6 --only gains: one session, 23 bytes
  7 invalid files (range, count, duplicates, spacing, CRLF, junk) send nothing, exit 5;
    absent file exits 0, sends nothing
  8 gate reports a wrong count: exit 4; gate does not open: exit 1, nothing written
  9 another sender holds the lock: exit 6, nothing written
"""
import fcntl
import importlib.util
import os
import subprocess
import sys
import tempfile
import termios
import time

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("mcuready", os.path.join(HERE, "p2000-mcu-ready-test.py"))
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)
GateSim, new_pty = base.GateSim, base.new_pty

FREQS = [31, 63, 80, 160, 375, 600, 800, 1000, 1250, 1600, 2200, 3150, 4400, 6300, 8000, 18000]
failed = 0


def check(cond, what):
    global failed
    print(("ok   " if cond else "FAIL ") + what)
    if not cond:
        failed += 1


def frame(cmd, payload):
    f = bytes([0xFA, 0, 0x11, cmd, len(payload)]) + bytes(payload)
    x = 0
    for b in f:
        x ^= b
    return f + bytes([x, 0xAF])


def frames(gains, freqs=FREQS, qs=None):
    qs = qs or [81] * 16
    return (frame(0x51, gains),
            frame(0x70, [v for f in freqs for v in (f >> 8, f & 255)]),
            frame(0x71, [v for q in qs for v in (q >> 8, q & 255)]))


def eq_text(gains, freqs=FREQS, qs=None, preset=None):
    qs = qs or [81] * 16
    t = "# test\n" + ("preset=%s\n" % preset if preset else "")
    return t + "EQ " + " ".join("%d,%d,%d" % (f, q, g) for f, q, g in zip(freqs, qs, gains)) + "\n"


FLAT = [18] * 16
BASS = [25, 25, 23, 21, 19] + [18] * 11


def raw_pty():
    master, slave, name = new_pty()
    t = termios.tcgetattr(slave)
    t[0] &= ~(termios.IXON | termios.IXOFF | termios.IXANY | termios.ICRNL)
    t[1] &= ~termios.OPOST
    t[3] &= ~(termios.ICANON | termios.ECHO | termios.ISIG | termios.IEXTEN)
    termios.tcsetattr(slave, termios.TCSANOW, t)
    return master, slave, name


def main():
    tool = sys.argv[1] if len(sys.argv) > 1 else None
    tmp = tempfile.mkdtemp(prefix="openp2000-dsp-test-")
    if not tool:
        tool = os.path.join(tmp, "openp2000-dsp-host")
        subprocess.check_call(["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-o", tool,
                               os.path.join(HERE, "openp2000-dsp.c")])
    enable = os.path.join(tmp, "dsp-eq.enable")
    lock = os.path.join(tmp, "tx.lock")

    def conf(text, tag):
        p = os.path.join(tmp, "conf-" + tag)
        with open(p, "wb") as fh:
            fh.write(text if isinstance(text, bytes) else text.encode())
        return p

    def send(text, tag, extra=(), enabled=True, mode="ok", holder=False):
        master, slave, name = raw_pty()
        if enabled:
            open(enable, "w").close()
        elif os.path.exists(enable):
            os.unlink(enable)
        sim = GateSim(os.path.join(tmp, "gate-" + tag), master, mode)
        held = None
        if holder:
            held = open(lock, "w")
            fcntl.flock(held, fcntl.LOCK_EX)
        args = [tool, "--send", "--tty", name, "--gate-file", sim.path, "--enable-file", enable,
                "--lock-file", lock, "--file", conf(text, tag), *extra]
        p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            out, err = p.communicate(timeout=30)
        except subprocess.TimeoutExpired:
            p.kill()
            out, err = p.communicate()
        time.sleep(0.3)
        with sim.lock:
            sim.pump()
        sim.stop = True
        if held:
            held.close()
        os.close(master)
        os.close(slave)
        return p.returncode, out, err, sim

    # 1 flat
    f51, f70, f71 = frames(FLAT)
    check(f51 == bytes.fromhex("fa 00 11 51 10" + " 12" * 16 + " aa af"), "flat 11/51 equals the README bytes")
    check(len(f51) == 23 and len(f70) == 39 and len(f71) == 39, "frame lengths 23, 39, 39")
    check(f70.hex(" ").startswith("fa 00 11 70 20 00 1f 00 3f 00 50 00 a0 01 77 02 58"), "11/70 starts with the factory 31, 63, 80, 160, 375, 600")
    p = subprocess.run([tool, "--file", conf(eq_text(FLAT), "flat")], capture_output=True, text=True, timeout=10)
    shown = [l.split(": ", 1)[1] for l in p.stdout.splitlines() if l.startswith("11/")]
    check(p.returncode == 0 and shown == [f.hex(" ") for f in (f51, f70, f71)], "tool prints exactly the three flat frames")

    # 2 a custom EQ: gains, odd frequencies containing AF/FA bytes, Qs
    freqs = list(FREQS)
    freqs[3] = 0x00AF
    freqs[4] = 0x00FA  # 250 Hz: an FA byte in the payload
    qs = [1, 295] + [81] * 14
    gains = [0, 36, 18, 19, 17] + [18] * 11
    exp = frames(gains, freqs, qs)
    p = subprocess.run([tool, "--file", conf(eq_text(gains, freqs, qs, "custom"), "custom")], capture_output=True, text=True, timeout=10)
    shown = [l.split(": ", 1)[1] for l in p.stdout.splitlines() if l.startswith("11/")]
    check(p.returncode == 0 and shown == [f.hex(" ") for f in exp], "custom EQ: frames byte-exact incl. AF byte in payload and Q 1/295")
    for f in exp:
        x = 0
        for b in f[:-2]:
            x ^= b
        check(f[-2] == x and f[-1] == 0xAF and f[4] == len(f) - 7, "frame 11/%02x: XOR, end marker, length byte" % f[3])

    # 3 dry runs write nothing and do not look at the enable file
    for args in ([], ["--dry-run"], ["--send", "--dry-run"], ["-n", "--send"]):
        master, slave, name = raw_pty()
        p = subprocess.run([tool, *args, "--tty", name, "--file", conf(eq_text(FLAT), "dry")], capture_output=True, text=True, timeout=10)
        got = base.drain(master, 0.3)
        check(p.returncode == 0 and "dry run" in p.stdout and got == b"", "dry run %s writes nothing" % (args or "(default)"))
        os.close(master)
        os.close(slave)

    # 4 not enabled
    rc, out, err, sim = send(eq_text(BASS), "off", enabled=False)
    check(rc == 8 and "sending is off" in out, "no enable file: exit 8 (rc %s, %r)" % (rc, out.strip()[-80:]))
    check(sim.cmds == [] and sim.inside == b"" and sim.outside == b"", "no enable file: the gate is never touched, nothing written")

    # 4b the switch path from the environment (the UI runs outside the root and
    # passes $ROOT paths): without --enable-file, OPENP2000_DSP_ENABLE decides
    envd = os.path.join(tmp, "envroot")
    os.makedirs(envd, exist_ok=True)
    env_enable = os.path.join(envd, "dsp-eq.enable")
    env_file = conf(eq_text(FLAT), "envfile")
    env = dict(os.environ, OPENP2000_DSP_ENABLE=env_enable, OPENP2000_DSP_FILE=env_file)
    p = subprocess.run([tool, "--send", "--tty", "/nonexistent-tty", "--gate-file", "/nonexistent-gate",
                        "--lock-file", lock], capture_output=True, text=True, timeout=10, env=env)
    check(p.returncode == 8 and "sending is off" in p.stdout,
          "env: no file at OPENP2000_DSP_ENABLE: exit 8 (rc %s)" % p.returncode)
    open(env_enable, "w").close()
    p = subprocess.run([tool, "--send", "--tty", "/nonexistent-tty", "--gate-file", "/nonexistent-gate",
                        "--lock-file", lock], capture_output=True, text=True, timeout=10, env=env)
    check(p.returncode != 8 and "sending is off" not in p.stdout,
          "env: file at OPENP2000_DSP_ENABLE switches sending on (got past the switch, rc %s)" % p.returncode)
    p = subprocess.run([tool, "--send", "--enable-file", os.path.join(envd, "absent"), "--tty", "/nonexistent-tty",
                        "--gate-file", "/nonexistent-gate", "--lock-file", lock],
                       capture_output=True, text=True, timeout=10, env=env)
    check(p.returncode == 8, "env: --enable-file still wins over OPENP2000_DSP_ENABLE (rc %s)" % p.returncode)

    # 5 enabled: three sessions
    rc, out, err, sim = send(eq_text(BASS, preset="bass"), "on")
    exp = frames(BASS)
    check(rc == 0, "enabled: exit 0 (rc %s, %r)" % (rc, err))
    check(sim.inside == b"".join(exp), "enabled: exactly 11/51, 11/70, 11/71 while the gate is open")
    check(sim.outside == b"", "enabled: nothing while the gate is closed")
    check(sim.cmds == ["open 23", "close", "open 39", "close", "open 39", "close"], "enabled: one gate session per frame (%s)" % sim.cmds)

    # 6 gains only
    rc, out, err, sim = send(eq_text(FLAT), "gains", ["--only", "gains"])
    check(rc == 0 and sim.inside == frames(FLAT)[0] and sim.cmds == ["open 23", "close"], "--only gains: one 23-byte session (%s)" % sim.cmds)

    # 7 invalid files
    good = eq_text(FLAT)
    row = "EQ " + " ".join("%d,81,18" % f for f in FREQS) + "\n"
    bad = {
        "gain37": good.replace("63,81,18", "63,81,37"), "gain-1": good.replace("63,81,18", "63,81,-1"),
        "q0": good.replace("63,81,18", "63,0,18"), "q296": good.replace("63,81,18", "63,296,18"),
        "freq30": good.replace("31,81,18", "30,81,18"), "freq18001": good.replace("18000,81,18", "18001,81,18"),
        "15": row.rsplit(" ", 1)[0] + "\n", "17": row.rstrip("\n") + " 100,81,18\n",
        "dup": good + good, "none": "# nothing\n", "junk": good + "volume=3\n",
        "crlf": good.replace("\n", "\r\n"), "double-space": good.replace("31,81,18 63", "31,81,18  63"),
        "leading-zero": good.replace("63,81,18", "063,81,18"), "trailing-space": good.replace("\n", " \n"),
        "preset-bad": "preset=Bass!\n" + good, "preset-twice": "preset=a\npreset=b\n" + good,
        "no-newline": good.rstrip("\n"), "long": "# " + "x" * 600 + "\n" + good,
    }
    for tag, text in bad.items():
        rc, out, err, sim = send(text, "bad-" + tag)
        check(rc == 5 and sim.cmds == [] and sim.inside == b"", "invalid file (%s): exit 5, nothing sent (rc %s)" % (tag, rc))
    master, slave, name = raw_pty()
    open(enable, "w").close()
    p = subprocess.run([tool, "--send", "--tty", name, "--enable-file", enable, "--lock-file", lock,
                        "--file", os.path.join(tmp, "absent")], capture_output=True, text=True, timeout=10)
    check(p.returncode == 0 and base.drain(master, 0.2) == b"", "absent file: exit 0, nothing sent")
    os.close(master)
    os.close(slave)

    # 8 gate misbehaviour
    for mode, why in (("sent8", "one byte short"), ("dropped", "a dropped byte"), ("busy", "not idle")):
        rc, out, err, sim = send(eq_text(FLAT), "gate-" + mode, mode=mode)
        check(rc == 4 and sim.cmds[:2] == ["open 23", "close"] and len(sim.cmds) == 2,
              "gate reports %s: exit 4, stops after the first frame (rc %s, %s)" % (why, rc, sim.cmds))
    rc, out, err, sim = send(eq_text(FLAT), "no-open", mode="no-open")
    check(rc == 1 and sim.inside == b"" and sim.outside == b"", "gate that does not open: exit 1, nothing written (rc %s)" % rc)

    # 9 lock held by another sender
    rc, out, err, sim = send(eq_text(FLAT), "locked", holder=True)
    check(rc == 6 and sim.cmds == [] and sim.inside == b"", "lock held: exit 6, gate untouched (rc %s)" % rc)

    # 10 usage
    for args in (["--bogus"], ["--only", "bands"], ["--file"]):
        p = subprocess.run([tool, *args], capture_output=True, text=True, timeout=10)
        check(p.returncode == 2, "usage error %s: exit 2" % args)

    print("%d failed" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
