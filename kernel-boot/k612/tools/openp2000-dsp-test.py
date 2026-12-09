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
 11 --json (the web page): get; the file as the screen writes it; set/reset send
    only changed commands, save the shared file and the record "<file>.sent";
    malformed and out-of-range requests, switch absent, lock, gate failures:
    nothing sent; --only gains from the screen resends frequencies and Q after
    the web page changed them
"""
import fcntl
import importlib.util
import json
import os
import re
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


# livi-ui-model settings/dsp_eq.rs render(), as the screen writes the file
def screen_text(gains, freqs=FREQS, qs=None, preset=None):
    qs = qs or [81] * 16
    t = ("# OpenP2000 equalizer, written by the Equalizer page (research/dsp-eq/README.md).\n"
         "# Read by openp2000-dsp. Vendor indexes: Hz, Q index, gain index (18 = flat).\n")
    t += "preset=%s\n" % preset if preset else ""
    return t + "EQ " + " ".join("%d,%d,%d" % (f, q, g) for f, q, g in zip(freqs, qs, gains)) + "\n"


def screen_parse(text):
    """dsp_eq.rs parse(): what the screen accepts; None if it would fall back to flat"""
    if not text.endswith("\n"):
        return None
    eq, preset = None, None
    for line in text[:-1].split("\n"):
        if not line or line.startswith("#"):
            continue
        if re.fullmatch(r"preset=[a-z0-9-]{1,24}", line) and preset is None:
            preset = line[7:]
        elif re.fullmatch(r"EQ( (0|[1-9]\d*),(0|[1-9]\d*),(0|[1-9]\d*)){16}", line) and eq is None:
            eq = [tuple(map(int, t.split(","))) for t in line[3:].split(" ")]
        else:
            return None
    if eq is None or not all(31 <= f <= 18000 and 1 <= q <= 295 and g <= 36 for f, q, g in eq):
        return None
    return eq, preset


def read(path):
    try:
        with open(path) as fh:
            return fh.read()
    except OSError:
        return None


def json_tests(tool, tmp):
    d = os.path.join(tmp, "json")
    os.makedirs(d)
    state = os.path.join(d, "var", "dsp-eq.conf")	# the directory does not exist yet
    rec = state + ".sent"
    enable, lock = os.path.join(d, "dsp-eq.enable"), os.path.join(d, "tx.lock")
    n = [0]

    def run(args, stdin=None, enabled=True, mode="ok", holder=False):
        n[0] += 1
        master, slave, name = raw_pty()
        if enabled:
            open(enable, "w").close()
        elif os.path.exists(enable):
            os.unlink(enable)
        sim = GateSim(os.path.join(d, "gate-%d" % n[0]), master, mode)
        held = None
        if holder:
            held = open(lock, "w")
            fcntl.flock(held, fcntl.LOCK_EX)
        env = dict(os.environ, OPENP2000_DSP_FILE=state, OPENP2000_DSP_ENABLE=enable)
        p = subprocess.run([tool, *args, "--tty", name, "--gate-file", sim.path, "--lock-file", lock],
                           input=(stdin if isinstance(stdin, bytes) else (stdin or "").encode()),
                           capture_output=True, timeout=30, env=env)
        time.sleep(0.15)
        with sim.lock:
            sim.pump()
        sim.stop = True
        time.sleep(0.1)	# let its reader end before the fd number is reused
        if held:
            held.close()
        os.close(master)
        os.close(slave)
        try:
            j = json.loads(p.stdout) if p.stdout.count(b"\n") == 1 else None
        except ValueError:
            j = None
        return p.returncode, j, sim

    def js(args, req=None, **kw):
        return run(["--json", *args], None if req is None else json.dumps(req), **kw)

    def silent(sim):
        return sim.cmds == [] and sim.inside == b"" and sim.outside == b""

    def gains_of(eq):
        return [b["gainIndex"] for b in eq["bands"]]

    flat_req = [{"freqHz": f, "qIndex": 81, "gainIndex": 18} for f in FREQS]

    rc, j, sim = js(["get"])
    check(rc == 0 and j and j["ok"] and j["enabled"] and j["saved"] is None and j["applied"] is None and silent(sim),
          "json get, nothing saved: saved and applied null, nothing sent (rc %s)" % rc)
    check(j["limits"]["bands"] == 16 and j["limits"]["gainIndex"] == [0, 36] and
          [b["freqHz"] for b in j["default"]["bands"]] == FREQS and gains_of(j["default"]) == FLAT and
          j["default"]["bands"][0]["gainDb"] == 0 and abs(j["default"]["bands"][0]["q"] - 1.662) < 1e-9,
          "json get: the default is the factory flat EQ the screen uses, with limits")
    check(not os.path.exists(state) and not os.path.exists(rec), "json get writes nothing")

    # the screen's own file
    os.makedirs(os.path.dirname(state))
    with open(state, "w") as fh:
        fh.write(screen_text(BASS, preset="bass"))
    rc, j, sim = js(["get"])
    check(rc == 0 and gains_of(j["saved"]) == BASS and j["saved"]["preset"] == "bass" and j["applied"] is None,
          "json get reads the file as the screen writes it")

    # switch absent: every command says so, nothing is sent or written
    before = read(state)
    for args, req in ((["set"], {"eq": {"bands": flat_req}, "apply": True}), (["reset", "--apply"], None), (["save"], None)):
        rc, j, sim = js(args, req, enabled=False)
        check(rc == 8 and j and j["error"]["code"] == "not_enabled" and not j["enabled"] and silent(sim) and
              read(state) == before and not os.path.exists(rec),
              "json %s without the switch: exit 8 not_enabled, nothing sent or written (rc %s)" % (args[0], rc))
    rc, j, sim = js(["get"], enabled=False)
    check(rc == 0 and j["enabled"] is False and silent(sim), "json get without the switch says enabled: false")

    # first apply: what the MCU holds is not recorded, so all three
    bands = [dict(b) for b in flat_req]
    bands[1] = {"freqHz": 90, "q": 1.4, "gainDb": -6}
    rc, j, sim = js(["set"], {"eq": {"bands": bands, "preset": "autotune"}, "apply": True, "save": False})
    saved = screen_parse(read(state) or "")
    check(rc == 0 and j and j["ok"] and j["sent"] == ["51", "70", "71"] and j["bytes"] == 101 and not j["dryRun"],
          "json set, first apply: 11/51, 11/70, 11/71 (rc %s, %s)" % (rc, j))
    check(saved and saved[1] == "autotune" and saved[0][1][0] == 90 and saved[0][1][2] == 9,
          "json set writes the shared file in the form the screen reads")
    freqs = [b[0] for b in saved[0]]
    qs = [b[1] for b in saved[0]]
    gains = [b[2] for b in saved[0]]
    check(sim.inside == b"".join(frames(gains, freqs, qs)) and sim.outside == b"" and
          sim.cmds == ["open 23", "close", "open 39", "close", "open 39", "close"],
          "json set sends exactly the existing tool's three frames, one gate session each")
    check(j["applied"] == j["saved"] and abs(j["applied"]["bands"][1]["q"] - 1.4) < 0.02,
          "json set: applied equals saved, Q converted to the nearest index")

    # gains only changed: only 11/51
    rc, j, sim = js(["set"], {"bands": [{"index": 3, "gainIndex": 24}], "apply": True})
    gains[3] = 24
    check(rc == 0 and j["sent"] == ["51"] and sim.inside == frames(gains, freqs, qs)[0],
          "json partial set merges over the file and sends only what changed (%s)" % (j and j["sent"]))

    # the screen adjusts a band: it keeps the file's frequencies, passes --only gains or all
    gains[5] = 20
    with open(state, "w") as fh:
        fh.write(screen_text(gains, freqs, qs, "custom"))
    rc, j, sim = js(["get"])
    check(gains_of(j["saved"]) == gains and gains_of(j["applied"])[5] == 18,
          "a screen change not yet sent shows as saved, applied still the old one")
    rc, j, sim = run(["--send", "--only", "gains"])
    check(rc == 0 and sim.cmds == ["open 23", "close"], "screen --only gains with the MCU's frequencies: one frame (%s)" % sim.cmds)
    rc, j, sim = js(["get"])
    check(gains_of(j["applied"]) == gains and j["applied"] == j["saved"], "a screen send updates applied")

    # the screen picks a preset: factory frequencies in the file, --only gains
    with open(state, "w") as fh:
        fh.write(screen_text(BASS, preset="bass"))
    rc, j, sim = run(["--send", "--only", "gains"])
    check(rc == 0 and sim.inside == b"".join(frames(BASS)),
          "screen --only gains after the web moved a band: 11/70 and 11/71 go too (%s)" % sim.cmds)
    rc, j, sim = run(["--send", "--only", "gains"])
    check(rc == 0 and sim.cmds == ["open 23", "close"], "and only 11/51 once the MCU has them")

    # reset
    rc, j, sim = js(["reset", "--apply"])
    check(rc == 0 and gains_of(j["saved"]) == FLAT and j["saved"]["preset"] == "flat" and j["sent"] == ["51"] and
          sim.inside == frames(FLAT)[0] and screen_parse(read(state))[1] == "flat",
          "json reset --apply: flat, saved for the screen too (%s)" % (j and j["sent"]))
    before, before_rec = read(state), read(rec)
    rc, j, sim = js(["save"])
    check(rc == 0 and j["sent"] == [] and silent(sim) and read(state) == before, "json save: nothing to do, nothing sent")

    # dry run and apply: false send and write nothing
    req = {"bands": [{"index": 0, "freqHz": 40, "gainIndex": 21}], "apply": True}
    rc, j, sim = js(["set", "--dry-run"], req)
    want = frames([21] + FLAT[1:], [40] + FREQS[1:])
    check(rc == 0 and j["dryRun"] and silent(sim) and read(state) == before and
          j["frames"] == [want[0].hex(" "), want[1].hex(" ")], "json set --dry-run: frames listed, nothing sent or written")
    rc, j, sim = js(["set"], {"bands": [{"index": 0, "gainIndex": 21}]})
    check(rc == 0 and j["dryRun"] and silent(sim) and read(state) == before, "json set without apply: nothing sent or written")

    # malformed and out of range
    good = {"freqHz": 100, "qIndex": 81, "gainIndex": 18}

    def one(**b):
        return {"bands": [dict(index=0, **b)], "apply": True}

    bad_text = {
        "empty": "", "junk": "{nope", "array": "[]", "two objects": "{}{}", "trailing comma": '{"apply":true,}',
        "leading zero": '{"bands":[{"index":0,"gainIndex":07}],"apply":true}', "NaN": '{"bands":[{"index":0,"gainDb":NaN}]}',
        "too long": '{"apply":true' + " " * 9000 + "}", "NUL": b'{"apply":true}\x00', "deep": '{"eq":' + "[" * 200 + "]" * 200 + "}",
        "unterminated": '{"eq":{"bands":["', "bare": "true",
    }
    for tag, body in bad_text.items():
        rc, j, sim = run(["--json", "set"], body)
        check(rc == 2 and j and j["error"]["code"] == "invalid_json" and silent(sim) and read(state) == before,
              "json set, %s stdin: exit 2, nothing sent (rc %s)" % (tag, rc))
    bad_req = {
        "gain 37": one(gainIndex=37), "gain -1": one(gainIndex=-1), "gain 12.5 dB": one(gainDb=12.5),
        "gain -13 dB": one(gainDb=-13), "gain as text": one(gainDb="3"), "Q 0": one(qIndex=0), "Q 296": one(qIndex=296),
        "q 0.1": one(q=0.1), "q 100": one(q=100), "freq 30": one(freqHz=30), "freq 18001": one(freqHz=18001),
        "freq 100.5": one(freqHz=100.5), "freq huge": one(freqHz=1e30), "both gains": one(gainDb=1, gainIndex=19),
        "unknown key": one(gain=1), "index 16": {"bands": [dict(good, index=16)], "apply": True},
        "no index": {"bands": [good], "apply": True}, "15 bands": {"eq": {"bands": [good] * 15}, "apply": True},
        "17 bands": {"eq": {"bands": [good] * 17}, "apply": True}, "no bands": {"eq": {}, "apply": True},
        "empty partial": {"bands": [], "apply": True}, "band not object": {"bands": [3], "apply": True},
        "preset": {"eq": {"bands": [good] * 16, "preset": "Bad Name"}, "apply": True},
        "preset quote": {"eq": {"bands": [good] * 16, "preset": 'a"b'}, "apply": True},
        "eq and bands": {"eq": {"bands": [good] * 16}, "bands": [], "apply": True}, "neither": {"apply": True},
        "apply as text": {"bands": [dict(good, index=0)], "apply": "yes"}, "extra": {"eq": {"bands": [good] * 16}, "raw": "fa"},
        "save only": {"bands": [dict(good, index=0)], "save": True},
        "last band bad": {"eq": {"bands": [good] * 15 + [dict(good, gainIndex=99)]}, "apply": True},
    }
    for tag, req in bad_req.items():
        rc, j, sim = js(["set"], req)
        check(rc == 2 and j and not j["ok"] and j["error"]["code"] in ("invalid_value", "usage") and silent(sim) and
              read(state) == before and read(rec) == before_rec, "json set, %s: refused, nothing sent (rc %s)" % (tag, rc))
    for args in (["apply"], ["boot"], [], ['x"y']):
        rc, j, sim = js(args)
        check(rc == 2 and j and j["cmd"] == "?" and silent(sim), "json unknown command %s: exit 2" % args)
    p = subprocess.run([tool, "--json", "get", "--send"], capture_output=True, timeout=10)
    check(p.returncode == 2 and p.stdout == b"", "--json with --send is a usage error")

    # the values at the limits are accepted
    edge = {"bands": [{"index": 0, "freqHz": 31, "qIndex": 1, "gainDb": -12},
                      {"index": 15, "freqHz": 18000, "q": 0.4, "gainDb": 12}], "apply": True}
    rc, j, sim = js(["set"], edge)
    b = j["applied"]["bands"] if j and j.get("applied") else None
    check(rc == 0 and (b[0]["qIndex"], b[0]["gainIndex"], b[15]["qIndex"], b[15]["gainIndex"]) == (1, 0, 295, 36),
          "json set at the limits (rc %s)" % rc)
    js(["reset", "--apply"])
    before = read(state)

    # lock and gate failures
    rc, j, sim = js(["set"], one(gainIndex=20), holder=True)
    check(rc == 6 and j["error"]["code"] == "busy" and silent(sim) and read(state) == before, "json: lock held: exit 6, nothing changed")
    rc, j, sim = js(["set"], one(gainIndex=20), mode="no-open")
    check(rc == 1 and j["error"]["code"] == "not_sent" and sim.inside == b"" and read(state) == before,
          "json: gate does not open: exit 1, the shared file is put back (rc %s)" % rc)
    rc, j, sim = js(["set"], one(freqHz=45), mode="sent8")
    check(rc == 4 and j["error"]["code"] == "gate_mismatch" and read(state) == before and len(sim.cmds) == 2,
          "json: wrong gate report: exit 4, stops, file put back (rc %s)" % rc)
    rc, j, sim = js(["get"])
    check(j["applied"] is None, "after a send with frequencies that failed, applied is unknown")
    rc, j, sim = run(["--send", "--only", "gains"])
    check(rc == 0 and sim.inside == b"".join(frames(FLAT)), "and the next screen send carries all three")

    # an invalid file is reported and replaced by a full apply only
    with open(state, "w") as fh:
        fh.write("junk\n")
    rc, j, sim = js(["get"])
    check(rc == 0 and j["saved"] is None and j["savedInvalid"] and silent(sim), "json get, invalid file: said so")
    check(not [f for f in os.listdir(os.path.dirname(state)) if ".new." in f or f.endswith(".tmp")],
          "no temporary files left")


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
        time.sleep(0.1)	# let its reader end before the fd number is reused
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

    json_tests(tool, tmp)

    print("%d failed" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
