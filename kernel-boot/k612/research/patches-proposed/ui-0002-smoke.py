#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Offline smoke run for the --core mode of openmmi_simulator after ui-0002..ui-0006.

A fake livi-core (Unix socket, framing and message shapes from livi-core-proto), a fake
telemetry port, a key source on stdin, and a plain file standing for fb0
(--raw-framebuffer), so that what would reach the display is checked byte for byte.
Not the real core, not the real panel.

usage: ui-0002-smoke.py /path/to/openmmi_simulator
"""
import http.server, json, os, select, socket, struct, subprocess, sys, tempfile, threading, time

BIN = sys.argv[1]
TMP = tempfile.mkdtemp(prefix="ui-smoke-")
W, H = 1280, 480
SIZE = W * H * 4
BIND = {"left": "ArrowLeft", "right": "ArrowRight", "up": "ArrowUp", "down": "ArrowDown",
        "selectDown": "Enter", "back": "Backspace", "home": "KeyH", "next": "KeyN", "prev": "KeyB",
        "voiceAssistant": "KeyV", "knobLeft": "", "knobRight": ""}
PHONE = {"id": "aa:bb", "name": "Smoke iPhone", "protocol": "carplay", "lastTransport": "wifi",
         "status": "active", "session": 1}
OLD = {"id": "cc:dd", "name": "Old Pixel", "protocol": "androidauto", "status": "offline"}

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
    def welcome(self, st): self.send({"type": "welcome", "protocol": 11, "version": "smoke", "rev": 1, "state": st})
    def patch(self, path, value): self.send({"type": "patch", "rev": 2, "ops": [{"op": "set", "path": path, "value": value}]})

def state(front, active, devices=()):
    return {"front": {"main": front, "cluster": "livi", "aux": "livi"},
            "sessions": {"active": active, "position": 1 if active else 0, "total": 1 if active else 0},
            "config": {"bindings": BIND, "darkMode": True, "carPlayName": "OpenMMI", "androidAutoName": "OpenMMI"},
            "system": {}, "telemetry": {}, "devices": list(devices),
            "nowPlaying": {"title": "Smoke Song", "artist": "The Fakes", "playing": True}}

def shows(msgs):
    return [m["action"]["front"] for m in msgs if m.get("type") == "action" and m["action"].get("kind") == "show"]
def inputs(msgs):
    return [(m["input"]["code"], m["input"]["down"]) for m in msgs if m.get("type") == "input"]
def actions(msgs):
    return [m["action"] for m in msgs if m.get("type") == "action" and m["action"].get("kind") != "show"]

class Ui:
    """One UI process with its own socket path, output directory and frame-buffer file."""
    def __init__(self, tag, listen=True, extra=()):
        self.dir = os.path.join(TMP, tag); os.makedirs(self.dir, exist_ok=True)
        self.sock, self.fb, self.log = (os.path.join(self.dir, n) for n in ("core.sock", "fb0.bin", "ui.log"))
        for p in (self.sock, self.fb):
            if os.path.exists(p): os.unlink(p)
        with open(self.fb, "wb") as f: f.write(b"\xaa" * SIZE)   # sentinel: "never written"
        self.srv = None
        if listen: self.listen()
        self.p = subprocess.Popen([BIN, "--width", str(W), "--height", str(H), "--output", self.dir,
                                   "--raw-framebuffer", self.fb, "--core", *extra],
                                  stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=open(self.log, "w"),
                                  env=dict(os.environ, LIVI_CORE_SOCKET=self.sock))
    def listen(self):
        self.srv = socket.socket(socket.AF_UNIX); self.srv.bind(self.sock); self.srv.listen(2); self.srv.settimeout(20)
    def accept(self):
        c = Conn(self.srv.accept()[0]); hello = c.recv()
        return c, (hello.get("type"), hello.get("client"), hello.get("protocol"))
    def line(self, obj): self.p.stdin.write((json.dumps(obj) + "\n").encode()); self.p.stdin.flush()
    def key(self, name, pressed): self.line({"key": name, "pressed": pressed})
    def tap(self, name): self.key(name, True); self.key(name, False)
    def pixels(self): return open(self.fb, "rb").read()
    def status(self):
        for _ in range(40):
            try: return json.load(open(os.path.join(self.dir, "state.json")))
            except Exception: time.sleep(0.05)
        return {}
    def page(self): return self.status().get("page", "?")
    def errors(self): return open(self.log).read()
    def stop(self): self.p.kill(); self.p.wait()

def kinds(px):
    """Counts of: untouched sentinel pixels, holes (all zero), opaque pixels on the colour key
    (every channel below 4), other opaque pixels, anything else (partial alpha)."""
    n = {"untouched": 0, "hole": 0, "key": 0, "opaque": 0, "other": 0}
    for i in range(0, len(px), 4):
        b, g, r, a = px[i:i + 4]
        if (b, g, r, a) == (0xaa, 0xaa, 0xaa, 0xaa): n["untouched"] += 1
        elif (b, g, r, a) == (0, 0, 0, 0): n["hole"] += 1
        elif a != 0xff: n["other"] += 1
        elif (b | g | r) < 4: n["key"] += 1
        else: n["opaque"] += 1
    return {k: v for k, v in n.items() if v}

ALL = W * H

# Core's telemetry port: records the body of every POST /telemetry.
posts = []
class Telemetry(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        posts.append((self.path, json.loads(body)))
        self.send_response(204); self.end_headers()
    def log_message(self, *a): pass
telemetry = http.server.HTTPServer(("127.0.0.1", 0), Telemetry)
threading.Thread(target=telemetry.serve_forever, daemon=True).start()
TELEMETRY = "127.0.0.1:%d" % telemetry.server_address[1]
def posted(wait=0.6):
    time.sleep(wait); got = list(posts); posts.clear(); return got

# ------------------------------------------------------------------ A: started beside CarPlay
print("== A: the UI starts while CarPlay is in front (items c, d, e, a)")
ui = Ui("a", extra=("--telemetry", TELEMETRY))
c, hello = ui.accept()
check("hello", hello, ("hello", "openmmi-ui", 11))
time.sleep(1.2)   # the UI has long drawn its first (home) frame; core has not spoken yet
check("c: before core's state nothing is asked", shows(c.drain(0.2)), [])
check("c: before core's state nothing is written to the display", kinds(ui.pixels()), {"untouched": ALL})
c.welcome(state("projection", "carplay", [PHONE, OLD]))
seen = set()
end = time.time() + 0.6
while time.time() < end:          # watch the display while the first frame goes out
    seen |= set(kinds(ui.pixels()))
check("c: the first frame written is the transparent one, no home page in between",
      sorted(seen - {"untouched"}), ["hole"])
check("c: the projection is adopted and echoed", shows(c.drain()), ["projection"])
check("c: the display is all holes over the video", kinds(ui.pixels()), {"hole": ALL})
check("page", ui.page(), "Projection")

ui.key("Left", True); ui.key("Left", False); ui.tap("RotateRight"); ui.tap("Enter"); ui.tap("Voice")
check("keys go to core under the bindings", inputs(c.drain()),
      [("ArrowLeft", True), ("ArrowLeft", False), ("ArrowRight", True), ("ArrowRight", False),
       ("Enter", True), ("Enter", False), ("KeyV", True), ("KeyV", False)])
ui.key("Back", True); time.sleep(0.1); ui.key("Back", False)
got = c.drain()
check("a short Back is a tap for the phone", (inputs(got), shows(got)), ([("Backspace", True), ("Backspace", False)], []))
ui.key("Back", True); time.sleep(0.9); ui.key("Back", False)
got = c.drain()
check("a long Back asks for the UI", (inputs(got), shows(got)), ([], ["livi"]))
c.patch(["front", "main"], "livi")
check("no echo storm", shows(c.drain()), [])
check("page", ui.page(), "Home")
home1 = ui.pixels()
check("d: the home page over a running session has no hole and no pixel on the colour key",
      kinds(home1), {"opaque": ALL})

# e: steering-wheel media and voice keys from the home screen.
ui.tap("Next"); ui.tap("Previous"); ui.key("Voice", True); time.sleep(0.05); ui.key("Voice", False); ui.tap("Left")
check("e: from the home screen next, previous and voice reach core; navigation does not", inputs(c.drain()),
      [("KeyN", True), ("KeyN", False), ("KeyB", True), ("KeyB", False), ("KeyV", True), ("KeyV", False)])
check("e: and the UI kept the screen", (ui.page(), kinds(ui.pixels()).get("hole")), ("Home", None))

# d: every other page is opaque as a whole while the session runs behind it.
ui.tap("Home")
for index, want in ((0, "Media"), (3, "Telemetry"), (5, "Settings")):
    ui.tap("Home")
    for _ in range(index): ui.tap("RotateRight")
    ui.tap("Enter"); c.drain(0.3)
    k = kinds(ui.pixels())
    check("d: page %s is opaque and off the colour key" % want, (ui.page(), k), (want, {"opaque": ALL}))
ui.tap("Home"); c.drain(0.3)
check("d: back on the home page the display is byte for byte the first home frame", ui.pixels() == home1)

# The CarPlay tile, and back by the phone's own car icon, several times.
for turn in range(3):
    ui.tap("Home"); ui.tap("RotateRight"); ui.tap("Enter")
    check("the CarPlay tile asks for the projection", shows(c.drain()), ["projection"])
    c.patch(["front", "main"], "projection"); c.drain(0.3)
    check("d: switch %d to CarPlay leaves nothing of the UI on the display" % turn, kinds(ui.pixels()), {"hole": ALL})
    c.patch(["front", "main"], "livi")      # what the phone's car icon (requestUI) causes
    check("the UI follows the phone's request and echoes it", shows(c.drain()), ["livi"])
    check("d: switch %d back is byte for byte the first home frame" % turn, ui.pixels() == home1)
check("ui alive", ui.p.poll(), None)

# ------------------------------------------------------------------ S: settings and status from core
print("== S: the settings pages and the status show core's state (item a)")
st = ui.status()
check("a: the status names the phone and the track from core",
      (st.get("phone"), st.get("active_phone"), st.get("paired_devices"), st.get("device_connected"), st.get("track"), st.get("artist"), st.get("playing")),
      ("streaming", "Smoke iPhone", 2, True, "Smoke Song", "The Fakes", True))
def rows(): return [(r["label"], r["kind"], r["enabled"]) for r in ui.status().get("settings_rows", [])]
ui.tap("Home")
for _ in range(5): ui.tap("RotateRight")
ui.tap("Enter"); c.drain(0.3)
check("a: Settings opens", (ui.page(), rows()[0][0]), ("Settings", "Devices"))
ui.tap("Enter"); c.drain(0.3)
check("a: Settings > Devices lists core's paired phones", (ui.status().get("settings_title"), rows()),
      ("Devices", [("Smoke iPhone", "Device", True), ("Old Pixel", "Device", False)]))
check("a: the page is opaque over the running session", kinds(ui.pixels()), {"opaque": ALL})
c.patch(["devices"], [PHONE, OLD, {"id": "ee:ff", "model": "iPhone 16", "protocol": "carplay", "status": "available", "session": 2}])
c.drain(0.3)
check("a: a phone that appears is added to the open page", rows()[-1], ("iPhone 16", "Device", True))
c.patch(["nowPlaying"], {"title": "Next Song", "artist": "The Fakes", "playing": False}); c.drain(0.3)
check("a: the track follows core", (ui.status().get("track"), ui.status().get("playing")), ("Next Song", False))
c.patch(["telemetry"], {"speedKph": 50}); c.patch(["nowPlaying", "elapsedMs"], 1234.0)
check("a: state the pages do not show causes no traffic", c.drain(0.3), [])
ui.tap("RotateRight"); ui.tap("RotateRight"); ui.tap("RotateRight"); ui.tap("Enter")   # back row, phone 1, (offline one is skipped or not), phone 3
got = c.drain()
check("a: choosing a phone asks core for its session and shows the projection",
      ([a for a in actions(got) if a.get("kind") == "selectDevice"][:1], shows(got)[-1:], ui.page()),
      ([{"kind": "selectDevice", "id": "ee:ff"}], ["projection"], "Projection"))
c.patch(["front", "main"], "projection"); c.drain(0.3)
check("a: display", kinds(ui.pixels()), {"hole": ALL})
c.patch(["front", "main"], "livi"); c.drain(0.3)
check("the UI returns to the home page", (ui.page(), kinds(ui.pixels())), ("Home", {"opaque": ALL}))

# ------------------------------------------------------------------ N: headlights
print("== N: the headlight signal becomes core's nightMode (item b)")
check("b: nothing is posted before the lights are heard", posted(0.2), [])
for _ in range(3): ui.line({"signal": "headlight", "on": True})    # the listener repeats the state
check("b: lights on is one POST of nightMode true", posted(), [("/telemetry", {"nightMode": True})])
ui.line({"signal": "reverse", "on": True}); ui.line({"signal": "headlight", "on": False}); ui.line({"signal": "headlight", "on": False})
check("b: lights off is one POST of nightMode false; other signals are ignored", posted(), [("/telemetry", {"nightMode": False})])
ui.line({"signal": "headlight", "on": True}); posted()
ui.tap("Next")
check("b: signal lines are not taken for keys, keys still work", inputs(c.drain()), [("KeyN", True), ("KeyN", False)])
c.s.close()                                   # core restarts: it starts without a night mode
c, hello = ui.accept()
check("b: nothing is repeated before the new core's state", posted(0.3), [])
c.welcome(state("livi", "carplay", [PHONE, OLD]))
check("b: after a reconnect the last state is posted again", posted(), [("/telemetry", {"nightMode": True})])
check("after a reconnect the UI says what it shows", shows(c.drain()), ["livi"])
SECTION_A_UI, SECTION_A_CORE = ui, c

print("== N2: no telemetry port, and switched off (item b)")
free = socket.socket(); free.bind(("127.0.0.1", 0)); dead = "127.0.0.1:%d" % free.getsockname()[1]; free.close()
un = Ui("n", extra=("--telemetry", dead))
cn, hello = un.accept(); cn.welcome(state("projection", "carplay")); cn.drain()
un.line({"signal": "headlight", "on": True}); t0 = time.time(); un.tap("Left")
got = cn.drain(0.3)
check("b: with no telemetry port the keys are not held up", (inputs(got), time.time() - t0 < 1.0),
      ([("ArrowLeft", True), ("ArrowLeft", False)], True))
time.sleep(0.5)
check("b: and the log says so once", un.errors().count("nightMode not sent"), 1)
un.stop()
un = Ui("n-off", extra=("--telemetry", TELEMETRY, "--no-headlight-night"))
cn, hello = un.accept(); cn.welcome(state("livi", None)); cn.drain()
un.line({"signal": "headlight", "on": True})
check("b: --no-headlight-night posts nothing", posted(), [])
un.stop()

# ------------------------------------------------------------------ B: no core at all, then a core
print("== B: no core when the UI starts; later a core with a session behind the UI (item c)")
ub = Ui("b", listen=False)
end = time.time() + 2.0
while time.time() < end and "untouched" in kinds(ub.pixels()[:4 * W]):
    time.sleep(0.05)
took = 2.0 - (end - time.time())
time.sleep(0.5)     # let the frame that has begun be written out
check("c: without a core the home page is shown at once (well inside the 3 s limit)",
      (kinds(ub.pixels()), took < 2.0), ({"opaque": ALL}, True))
ub.listen()
cb, hello = ub.accept()
cb.welcome(state("livi", "carplay", [PHONE]))
check("c: a session already running behind the UI stays behind it", shows(cb.drain()), ["livi"])
check("page", (ub.page(), kinds(ub.pixels())), ("Home", {"opaque": ALL}))
cb.patch(["sessions", "active"], None); cb.drain(0.2)
cb.patch(["sessions", "active"], "carplay")
check("a session that starts brings the projection up", shows(cb.drain()), ["projection"])
cb.s.close()
cb, hello = ub.accept()
check("reconnect hello", hello[0], "hello")
cb.welcome(state("livi", None))
check("after a reconnect the UI says what it shows", shows(cb.drain()), ["livi"])
check("ui alive", ub.p.poll(), None)
ub.stop()

# ------------------------------------------------------------------ C: a core that never answers
print("== C: a core that accepts and stays silent (item c, the time limit)")
uc = Ui("c", extra=("--core-wait", "1500"))
cc, hello = uc.accept()
time.sleep(0.9)
check("c: held while the limit has not passed", kinds(uc.pixels()), {"untouched": ALL})
time.sleep(1.6)
check("c: after the limit the home page is shown", kinds(uc.pixels()), {"opaque": ALL})
check("c: and the log says why", "no state from core yet" in uc.errors())
cc.welcome(state("projection", "carplay"))
check("c: core's late state is still followed", shows(cc.drain()), ["projection"])
check("c: display", kinds(uc.pixels()), {"hole": ALL})
uc.stop()

# ------------------------------------------------------------------ W: partial repaint against full repaint
print("== W: the same walk drawn in changed regions and as whole frames (item d)")
STEPS = (["RotateRight"] * 5 + ["RotateLeft"] * 5 + ["Enter", "Home", "RotateRight", "RotateRight", "RotateRight", "Enter", "Home"]
         + ["RotateRight"] * 5 + ["Enter"] + ["RotateRight"] * 6 + ["RotateLeft"] * 3
         + ["Enter", "RotateRight", "RotateRight", "Enter", "Back", "Back", "RotateRight", "Enter", "RotateRight",
            "Back", "Back", "Back", "Back", "RotateRight", "Enter", "Back", "Up", "Right", "Right", "Enter", "Home"])
def walker(tag, extra):
    u = Ui(tag, extra=extra); cw, _ = u.accept(); cw.welcome(state("livi", "carplay", [PHONE, OLD])); cw.drain(1.5)
    return u, cw
part, cp = walker("w-partial", ())
full, cf = walker("w-full", ("--full-repaint",))
def differing_rows(a, b):
    return sorted({(i // 4) // W for i in range(0, len(a), 4096) if a[i:i + 4096] != b[i:i + 4096]}) if a != b else []
bad, pages = [], set()
for n, k in enumerate(STEPS):
    for u in (part, full): u.tap(k)
    for u in (part, full):
        for _ in range(100):
            if u.status().get("released_events") == n + 1: break
            time.sleep(0.03)
    time.sleep(0.15); cp.drain(0.05); cf.drain(0.05)
    pages.add(part.page())
    rows_ = differing_rows(part.pixels(), full.pixels())
    if rows_: bad.append((n, k, part.page(), rows_[:4]))
check("d: the walk visits every page", sorted(pages), ["Home", "Media", "Projection", "Settings", "Telemetry"])
check("d: after each of %d steps the display equals a whole-frame repaint (no stale row or column)" % len(STEPS), bad, [])
part.stop(); full.stop()

SECTION_A_UI.stop()
print("\n%d failed" % len(fails) if fails else "\nall passed")
sys.exit(1 if fails else 0)
