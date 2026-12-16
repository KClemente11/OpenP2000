#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Offline smoke for the first-start setup in the --core mode of openp2000_simulator
(patch 0011): a fake livi-core and key source, test files for the in-car table,
the saved country, the setup's record and a fake p2000-wifi-country.

  python3 ui-0003-setup-smoke.py path/to/openp2000_simulator

Checks: the setup shows at the start; a phone session that starts during the
setup takes the screen (the setup waits behind CarPlay, keys go to the phone);
the setup is back where it was when the UI is; the reverse view takes the keys
from it; no Wi-Fi switch while a session exists; the clock is blank until core
has the phone's offset, then the phone's local time; the setup is not shown
again once finished.
"""
import json, os, select, socket, struct, subprocess, sys, tempfile, time

BIN = sys.argv[1]
TMP = tempfile.mkdtemp(prefix="ui-setup-smoke-")
BIND = {"left": "ArrowLeft", "right": "ArrowRight", "up": "ArrowUp", "down": "ArrowDown",
        "selectDown": "Enter", "back": "Backspace", "home": "KeyH", "next": "KeyN", "prev": "KeyB",
        "voiceAssistant": "KeyV", "knobLeft": "", "knobRight": ""}
TABLE = """# CC|name|band|channel|cap_dbm|note|source
00|Not set (worldwide)|2.4|6|-|No country chosen.|smoke
AU|Australia|5|36|-|5 GHz channel 36 is allowed in a car.|smoke
DE|Germany|2.4|6|-|In a car 5 GHz is allowed only up to 40 mW.|smoke
US|United States|5|36|-|5 GHz channel 36 is allowed in a car.|smoke
"""

fails = []
def check(what, got, want=True):
    ok = got == want
    print(("ok   " if ok else "FAIL ") + what + ": " + repr(got)[:200] + ("" if ok else " (want " + repr(want) + ")"))
    if not ok:
        fails.append(what)

def frame(msg):
    b = json.dumps(msg).encode()
    return struct.pack("<I", len(b)) + b

class Conn:
    def __init__(self, s): self.s, self.buf, self.rev = s, b"", 1
    def send(self, msg): self.s.sendall(frame(msg))
    def recv(self, timeout=3.0):
        end = time.time() + timeout
        while True:
            if len(self.buf) >= 4:
                n = struct.unpack("<I", self.buf[:4])[0]
                if len(self.buf) >= 4 + n:
                    m = json.loads(self.buf[4:4 + n]); self.buf = self.buf[4 + n:]
                    return m
            left = end - time.time()
            if left <= 0: return None
            r, _, _ = select.select([self.s], [], [], left)
            if r:
                d = self.s.recv(65536)
                if not d: return {"type": "EOF"}
                self.buf += d
    def drain(self, quiet=0.4):
        got = []
        while True:
            m = self.recv(quiet)
            if m is None: return got
            got.append(m)
    def welcome(self, st): self.send({"type": "welcome", "protocol": 11, "version": "smoke", "rev": 1, "state": st})
    def patch(self, path, value):
        self.rev += 1
        self.send({"type": "patch", "rev": self.rev, "ops": [{"op": "set", "path": path, "value": value}]})

def state(front, active):
    return {"front": {"main": front, "cluster": "livi", "aux": "livi"},
            "sessions": {"active": active, "position": 1 if active else 0, "total": 1 if active else 0},
            "config": {"bindings": BIND, "darkMode": True, "carPlayName": "OpenP2000", "androidAutoName": "OpenP2000"},
            "system": {}, "telemetry": {}, "devices": [], "nowPlaying": {}}

def shows(msgs):
    return [m["action"]["front"] for m in msgs if m.get("type") == "action" and m["action"].get("kind") == "show"]
def inputs(msgs):
    return [(m["input"]["code"], m["input"]["down"]) for m in msgs if m.get("type") == "input"]

class Ui:
    def __init__(self, tag):
        self.dir = os.path.join(TMP, tag); os.makedirs(os.path.join(self.dir, "state"), exist_ok=True)
        self.sock, self.log = os.path.join(self.dir, "core.sock"), os.path.join(self.dir, "ui.log")
        if os.path.exists(self.sock): os.unlink(self.sock)
        self.srv = socket.socket(socket.AF_UNIX); self.srv.bind(self.sock); self.srv.listen(2); self.srv.settimeout(20)
        env = dict(os.environ, LIVI_CORE_SOCKET=self.sock,
                   OPENP2000_WIFI_COUNTRY_TAB=f(TMP, "wifi-country.tab"),
                   OPENP2000_WIFI_COUNTRY_FILE=f(TMP, "state", "wifi-country.conf"),
                   OPENP2000_SETUP_FILE=f(TMP, "state", "setup.conf"),
                   OPENP2000_AP_INFO=f(TMP, "ap.info"),
                   OPENP2000_WIFI_APPLY=f(TMP, "p2000-wifi-country"))
        self.p = subprocess.Popen([BIN, "--width", "1280", "--height", "480", "--output", self.dir,
                                   "--partial-repaint", "--core"],
                                  stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=open(self.log, "w"), env=env)
    def accept(self):
        c = Conn(self.srv.accept()[0]); c.recv()
        return c
    def line(self, obj): self.p.stdin.write((json.dumps(obj) + "\n").encode()); self.p.stdin.flush()
    def tap(self, name): self.line({"key": name, "pressed": True}); self.line({"key": name, "pressed": False})
    def status(self, settle=0.3):
        time.sleep(settle)
        for _ in range(40):
            try: return json.load(open(os.path.join(self.dir, "state.json")))
            except Exception: time.sleep(0.05)
        return {}
    def stop(self): self.p.kill(); self.p.wait()

def f(*p): return os.path.join(*p)
os.makedirs(f(TMP, "state"), exist_ok=True)
open(f(TMP, "wifi-country.tab"), "w").write(TABLE)
open(f(TMP, "ap.info"), "w").write("country=00\nband=2.4\nchannel=6\n")
tool = f(TMP, "p2000-wifi-country")
open(tool, "w").write('#!/bin/sh\necho "$@" >> "$0.calls"\necho applied\n')
os.chmod(tool, 0o755)
calls = lambda: open(tool + ".calls").read() if os.path.exists(tool + ".calls") else ""
setup = lambda st: (st.get("setup") or {})

print("== A: the setup at the first start, a phone that connects during it")
ui = Ui("a")
c = ui.accept()
c.welcome(state("livi", None))
c.drain()
st = ui.status()
check("the setup shows at the start", (st.get("page"), st.get("setup_shown"), setup(st).get("step")), ("Home", True, "Welcome"))
check("no clock before the phone has set it", st.get("clock"), "")
ui.tap("Enter")
st = ui.status()
check("Continue: the country step", setup(st).get("step"), "Country")
ui.tap("RotateRight")
check("the knob moves on the list", setup(ui.status()).get("focus"), 1)
# A phone session starts: the UI asks for its picture, core puts it in front.
c.patch(["sessions", "active"], "carplay")
check("a starting session asks for the projection", shows(c.drain()), ["projection"])
c.patch(["front", "main"], "projection")
c.drain()
st = ui.status()
check("CarPlay takes the screen; the setup waits behind it",
      (st.get("page"), st.get("setup_shown"), setup(st).get("hidden"), setup(st).get("step")),
      ("Projection", False, True, "Country"))
ui.tap("RotateRight"); ui.tap("Enter")
check("the keys are the phone's", inputs(c.drain()), [("ArrowRight", True), ("ArrowRight", False), ("Enter", True), ("Enter", False)])
check("not the setup's", setup(ui.status()).get("focus"), 1)
# The phone's OEM icon: core flips front to livi on its own.
c.patch(["front", "main"], "livi")
check("the UI follows and says so", shows(c.drain()), ["livi"])
st = ui.status()
check("the setup is back where it was", (st.get("page"), st.get("setup_shown"), setup(st).get("step"), setup(st).get("focus")),
      ("Home", True, "Country", 1))
# Core learns the phone's offset (iAP2 time update); the helper set the clock.
c.patch(["system", "utcOffsetMinutes"], 600)
c.drain()
want = time.strftime("%H:%M", time.gmtime(time.time() + 600 * 60))
got = ui.status().get("clock")
check("the clock shows the phone's local time", got in (want, time.strftime("%H:%M", time.gmtime(time.time() + 600 * 60 - 1))), True)
# Reverse: the setup takes no key.
ui.line({"signal": "reverse", "on": True})
st = ui.status()
check("reverse covers the setup", (st.get("reverse"), setup(st).get("step")), (True, "Country"))
ui.tap("Enter")
check("a push while reversing does nothing to the setup", setup(ui.status()).get("step"), "Country")
ui.line({"signal": "reverse", "on": False})
check("reverse off: the setup again", (ui.status().get("reverse"), ui.status().get("setup_shown")), (False, True))
# Germany (the second row) chosen while the session exists: saved, no switch now.
ui.tap("Enter")
ui.status()
check("the country is saved", open(f(TMP, "state", "wifi-country.conf")).read(), "country=DE\n")
ui.tap("Enter")
st = ui.status()
check("done", setup(st).get("step"), "Done")
check("a session: no Wi-Fi switch", calls(), "")
check("and the screen says when", setup(st).get("wifi"), "Wi-Fi changes to 2.4 GHz at the next start: CarPlay is running.")
check("recorded as done", "done=1" in open(f(TMP, "state", "setup.conf")).read())
ui.tap("Enter")
st = ui.status()
check("closed", (st.get("setup"), st.get("setup_shown"), st.get("page")), (None, False, "Home"))
check("ui alive", ui.p.poll(), None)
ui.stop()

print("== B: the next start")
ui = Ui("b")
c = ui.accept()
c.welcome(state("livi", None))
c.drain()
st = ui.status()
check("not shown again", (st.get("page"), st.get("setup")), ("Home", None))
ui.stop()

print("== C: a start without a session: the band switches at the end")
os.unlink(f(TMP, "state", "setup.conf"))
os.unlink(f(TMP, "state", "wifi-country.conf"))
ui = Ui("c")
c = ui.accept()
c.welcome(state("livi", None))
c.drain()
ui.tap("Enter"); ui.tap("Enter")   # Australia (the first row)
ui.tap("Enter")
time.sleep(0.5)
st = ui.status()
check("the switch is asked for", calls(), "apply\n")
check("its answer shows", setup(st).get("wifi"), "Wi-Fi now runs on 5 GHz. A phone may need a moment to find it again.")
ui.stop()

print("== D: CarPlay in front when the UI starts: the setup waits behind it")
os.unlink(f(TMP, "state", "setup.conf"))
ui = Ui("d")
c = ui.accept()
c.welcome(state("projection", "carplay"))
c.drain()
st = ui.status()
check("the projection keeps the screen", (st.get("page"), st.get("setup_shown"), setup(st).get("hidden")), ("Projection", False, True))
ui.stop()

for name in "abcd":
    log = open(f(TMP, name, "ui.log")).read().strip()
    if "panicked" in log:
        print(log); fails.append("panic in " + name)
print("PASS" if not fails else "FAIL: %d" % len(fails))
sys.exit(1 if fails else 0)
