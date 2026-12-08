#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Fake livi-core + key source for the --core mode of openmmi_simulator (offline smoke)."""
import json, os, socket, struct, subprocess, sys, time, select

SOCK = "/tmp/smoke-core.sock"
OUT = "/tmp/smoke-out"
BIN = sys.argv[1]
BIND = {"left": "ArrowLeft", "right": "ArrowRight", "up": "ArrowUp", "down": "ArrowDown",
        "selectDown": "Enter", "back": "Backspace", "home": "KeyH", "next": "KeyN", "prev": "KeyB",
        "voiceAssistant": "KeyV", "knobLeft": "", "knobRight": ""}

def frame(msg):
    b = json.dumps(msg).encode()
    return struct.pack("<I", len(b)) + b

class Conn:
    def __init__(self, s): self.s, self.buf = s, b""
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

def state(front, active):
    return {"front": {"main": front, "cluster": "livi", "aux": "livi"},
            "sessions": {"active": active, "position": 1 if active else 0, "total": 1 if active else 0},
            "config": {"bindings": BIND}, "system": {}, "devices": []}

def page():
    for _ in range(40):
        try:
            return json.load(open(OUT + "/state.json"))["page"]
        except Exception:
            time.sleep(0.05)
    return "?"

def shows(msgs):
    return [m["action"]["front"] for m in msgs if m.get("type") == "action" and m["action"].get("kind") == "show"]
def inputs(msgs):
    return [(m["input"]["code"], m["input"]["down"]) for m in msgs if m.get("type") == "input"]

fails = []
def check(what, got, want):
    ok = got == want
    print(("ok   " if ok else "FAIL ") + what + ": " + repr(got) + ("" if ok else " (want " + repr(want) + ")"))
    if not ok: fails.append(what)

if os.path.exists(SOCK): os.unlink(SOCK)
srv = socket.socket(socket.AF_UNIX); srv.bind(SOCK); srv.listen(2)
env = dict(os.environ, LIVI_CORE_SOCKET=SOCK)
ui = subprocess.Popen([BIN, "--width", "1280", "--height", "480", "--output", OUT, "--partial-repaint", "--core"],
                      stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=open("/tmp/smoke-ui.log", "w"), env=env)
def key(name, pressed):
    ui.stdin.write((json.dumps({"key": name, "pressed": pressed}) + "\n").encode()); ui.stdin.flush()
def tap(name):
    key(name, True); key(name, False)

srv.settimeout(20)
c = Conn(srv.accept()[0])
hello = c.recv()
check("hello", (hello.get("type"), hello.get("client"), hello.get("protocol")), ("hello", "openmmi-ui", 11))
time.sleep(0.5)
check("nothing is asked before the welcome", shows(c.drain()), [])
# 1. CarPlay is in front when the UI starts.
c.send({"type": "welcome", "protocol": 11, "version": "smoke", "rev": 1, "state": state("projection", "carplay")})
got = c.drain()
check("the UI adopts the projection and echoes it", shows(got), ["projection"])
check("page", page(), "Projection")
# 2. Keys are the phone's.
key("Left", True); key("Left", False); tap("RotateRight"); tap("Enter"); tap("Voice")
check("keys go to core under the bindings", inputs(c.drain()),
      [("ArrowLeft", True), ("ArrowLeft", False), ("ArrowRight", True), ("ArrowRight", False),
       ("Enter", True), ("Enter", False), ("KeyV", True), ("KeyV", False)])
key("Back", True); time.sleep(0.1); key("Back", False)
got = c.drain()
check("a short Back is a tap for the phone", (inputs(got), shows(got)), ([("Backspace", True), ("Backspace", False)], []))
# 3. Long Back leaves.
key("Back", True); time.sleep(0.9); key("Back", False)
got = c.drain()
check("a long Back asks for the UI", (inputs(got), shows(got)), ([], ["livi"]))
c.send({"type": "patch", "rev": 2, "ops": [{"op": "set", "path": ["front", "main"], "value": "livi"}]})
check("no echo storm", shows(c.drain()), [])
check("page", page(), "Home")
# 4. Media keys still reach core; navigation does not.
tap("Next"); tap("Left")
check("behind the UI only media keys reach core", inputs(c.drain()), [("KeyN", True), ("KeyN", False)])
# 5. Home tile 1 opens the projection.
tap("Home"); tap("RotateRight"); tap("Enter")
got = c.drain()
check("the CarPlay tile asks for the projection", shows(got), ["projection"])
c.send({"type": "patch", "rev": 3, "ops": [{"op": "set", "path": ["front", "main"], "value": "projection"}]})
check("no echo", shows(c.drain()), [])
check("page", page(), "Projection")
# 6. The phone's OEM icon: core flips front to livi on its own.
c.send({"type": "patch", "rev": 4, "ops": [{"op": "set", "path": ["front", "main"], "value": "livi"}]})
check("the UI follows the phone's request and echoes it", shows(c.drain()), ["livi"])
check("page", page(), "Home")
# 7. Core goes away and comes back with no phone; then a session starts.
c.s.close()
c = Conn(srv.accept()[0])
check("reconnect hello", c.recv().get("type"), "hello")
c.send({"type": "welcome", "protocol": 11, "version": "smoke", "rev": 1, "state": state("livi", None)})
check("after a reconnect the UI says what it shows", shows(c.drain()), ["livi"])
c.send({"type": "patch", "rev": 2, "ops": [{"op": "set", "path": ["sessions", "active"], "value": "carplay"}]})
check("a starting session brings the projection up", shows(c.drain()), ["projection"])
check("page", page(), "Projection")
c.send({"type": "patch", "rev": 3, "ops": [{"op": "set", "path": ["sessions", "active"], "value": None}]})
c.drain()
check("page stays until core says front", page(), "Projection")
check("ui alive", ui.poll(), None)
ui.kill()
print(open("/tmp/smoke-ui.log").read())
sys.exit(1 if fails else 0)
