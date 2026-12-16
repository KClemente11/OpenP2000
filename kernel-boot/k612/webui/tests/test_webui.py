#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Yoni Gozman
"""Host tests for openp2000-webui against the mock tree, mock core and mock DSP;
RealDsp repeats the equaliser tests with tools/openp2000-dsp.c (built here, or
$OPENP2000_DSP_BIN) writing to a pseudo-terminal behind a simulated gate.
usage: python3 -I tests/test_webui.py [-v]   (after `make`)"""
import http.client
import importlib.util
import json
import os
import random
import socket
import stat
import struct
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.dirname(HERE)
BIN = os.path.join(TOP, "build/host/openp2000-webui")
DSP = os.path.join(TOP, "mock/openp2000-dsp")
TONE = os.path.join(TOP, "mock/openp2000-testsignal")
CODE = "246810"

sys.path.insert(0, HERE)	# (-I: the script's directory is not on the path by itself)
from test_testsignal import alive, fake_root


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


class Unit:
    """a server plus mock core in a fresh temporary tree"""

    def __init__(self, write=True, core="ok", dsp=DSP, fixed_code=True, mdns=False, write_file=None, tone=TONE, env_extra=None):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        subprocess.run([sys.executable, "-I", os.path.join(TOP, "mock/mktree.py"), self.dir + "/tree"], check=True,
                       stdout=subprocess.DEVNULL)
        self.port = free_port()
        self.core = None
        # relative socket path (macOS limits AF_UNIX paths to 104 bytes)
        self.sock = "core.sock"
        if core != "none":
            args = [sys.executable, "-I", os.path.join(TOP, "mock/core.py"), self.sock]
            if core == "refuse":
                args.append("--refuse")
            if core == "silent":
                args.append("--silent")
            self.core = subprocess.Popen(args, cwd=self.dir, stdout=subprocess.PIPE)
            self.core.stdout.readline()
        cmd = [BIN, "--listen", "127.0.0.1:%d" % self.port, "--prefix", self.dir + "/tree", "--core-sock", self.sock,
               "--dsp", dsp, "--tone", tone, "--pair-file", self.dir + "/run/pair-code", "--no-idle", "--host", "localhost"]
        if fixed_code:
            cmd += ["--pair-code", CODE]
        if write:
            cmd.append("--write")
        if write_file:
            cmd += ["--write-file", write_file]
        if mdns:
            self.mport = free_port()
            cmd += ["--mdns", "openp2000", "--mdns-if", "lo0" if sys.platform == "darwin" else "lo", "--mdns-port", str(self.mport)]
        env = dict(os.environ, OPENP2000_DSP_STATE=self.dir + "/dsp.json", OPENP2000_TESTSIGNAL_RUN=self.dir)
        env.update(env_extra or {})
        self.log = open(self.dir + "/server.log", "w")
        self.proc = subprocess.Popen(cmd, cwd=self.dir, env=env, stderr=self.log)
        for _ in range(100):
            try:
                socket.create_connection(("127.0.0.1", self.port), 0.1).close()
                break
            except OSError:
                time.sleep(0.05)
        self.cookie = None
        self.csrf = None

    def close(self):
        self.proc.kill()
        self.proc.wait()
        if self.core:
            self.core.kill()
            self.core.wait()
            self.core.stdout.close()
        self.log.close()
        self.tmp.cleanup()

    def req(self, method, path, body=None, headers=None, host=None, raw_body=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        h = {"Host": host or "127.0.0.1:%d" % self.port}
        if self.cookie:
            h["Cookie"] = self.cookie
        data = raw_body
        if body is not None:
            data = json.dumps(body)
            h["Content-Type"] = "application/json"
            if self.csrf:
                h["X-CSRF-Token"] = self.csrf
        h.update(headers or {})
        c.request(method, path, body=data, headers=h)
        r = c.getresponse()
        text = r.read()
        c.close()
        try:
            j = json.loads(text)
        except ValueError:
            j = None
        return r.status, dict((k.lower(), v) for k, v in r.getheaders()), j, text

    def pair(self):
        st, h, j, _ = self.req("POST", "/api/pair", {"code": CODE})
        assert st == 200, (st, j)
        self.cookie = h["set-cookie"].split(";")[0]
        self.csrf = j["csrf"]
        return h, j


def dsp_roundtrip(t, u):
    """get, apply, refuse, save, reset as the page does them: one equaliser, applying keeps it"""
    u.pair()
    st, _, j, _ = u.req("GET", "/api/dsp")
    t.assertEqual(st, 200, j)
    t.assertEqual(len(j["default"]["bands"]), 16)
    t.assertEqual(j["limits"]["bands"], 16)
    bands = [{"freqHz": b["freqHz"], "q": b["q"], "gainDb": 0} for b in j["default"]["bands"]]
    bands[1] = {"freqHz": 90, "q": 1.4, "gainDb": -6}
    st, _, j, _ = u.req("POST", "/api/dsp/eq", {"eq": {"bands": bands, "preset": "autotune"}, "apply": True})
    t.assertEqual(st, 200, j)
    t.assertEqual((j["applied"]["bands"][1]["freqHz"], j["applied"]["bands"][1]["gainIndex"]), (90, 9))
    t.assertEqual(j["saved"], j["applied"])
    first = j["applied"]
    bands[2] = {"freqHz": 80, "q": 1, "gainDb": 20}
    st, _, j, _ = u.req("POST", "/api/dsp/eq", {"eq": {"bands": bands}, "apply": True})
    t.assertEqual(st, 400)	# refused by the backend before any I/O
    t.assertEqual(j["error"]["code"], "invalid_value")
    t.assertEqual(u.req("GET", "/api/dsp")[2]["applied"], first)	# unchanged
    st, _, j, _ = u.req("POST", "/api/dsp/save", {})
    t.assertEqual((st, j["saved"]["bands"][1]["gainIndex"]), (200, 9))
    st, _, j, _ = u.req("POST", "/api/dsp/reset", {})
    t.assertEqual(st, 200, j)
    t.assertTrue(all(b["gainIndex"] == 18 for b in j["applied"]["bands"]))
    t.assertEqual(j["saved"], j["applied"])
    # Undo, as the page sends it back
    undo = [{k: b[k] for k in ("freqHz", "qIndex", "gainIndex")} for b in first["bands"]]
    st, _, j, _ = u.req("POST", "/api/dsp/eq", {"eq": {"bands": undo, "preset": first["preset"]}, "apply": True})
    t.assertEqual((st, j["applied"]), (200, first))


class RealDsp(unittest.TestCase):
    """the server with the real tool: a pty and a simulated gate instead of the MCU"""

    @classmethod
    def setUpClass(cls):
        tools = os.path.join(TOP, "../tools")
        spec = importlib.util.spec_from_file_location("mcuready", os.path.join(tools, "p2000-mcu-ready-test.py"))
        cls.sim = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.sim)
        cls.build = tempfile.TemporaryDirectory()
        cls.tool = os.environ.get("OPENP2000_DSP_BIN")
        if not cls.tool:
            cls.tool = cls.build.name + "/openp2000-dsp"
            subprocess.run(["cc", "-O2", "-Wall", "-Wextra", "-Werror", "-o", cls.tool, tools + "/openp2000-dsp.c"], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.build.cleanup()

    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        d = self.dir.name
        self.state, self.enable = d + "/dsp-eq.conf", d + "/dsp-eq.enable"
        self.master, self.slave, name = self.sim.new_pty()
        self.gate = self.sim.GateSim(d + "/gate", self.master)
        # what the server runs: the tool, with the test port, gate and lock
        with open(d + "/dsp", "w") as f:
            f.write("#!/bin/sh\nexec '%s' --tty '%s' --gate-file '%s' --lock-file '%s' \"$@\"\n"
                    % (self.tool, name, self.gate.path, d + "/tx.lock"))
        os.chmod(d + "/dsp", 0o755)
        self.u = Unit(write=False, write_file=self.enable, dsp=d + "/dsp",
                      env_extra={"OPENP2000_DSP_FILE": self.state, "OPENP2000_DSP_ENABLE": self.enable})

    def tearDown(self):
        self.u.close()
        self.gate.stop = True
        time.sleep(0.1)	# let its reader end before the fd number is reused
        os.close(self.master)
        os.close(self.slave)
        self.dir.cleanup()

    def wire(self):
        time.sleep(0.2)
        with self.gate.lock:
            self.gate.pump()
        return self.gate.cmds, bytes(self.gate.inside), bytes(self.gate.outside)

    def test_roundtrip(self):
        open(self.enable, "w").close()
        dsp_roundtrip(self, self.u)
        cmds, inside, outside = self.wire()
        self.assertEqual(outside, b"")
        seen = []
        while inside:	# only whole frames of group 0x11, 51/70/71, fixed lengths
            self.assertEqual((inside[0], inside[2]), (0xFA, 0x11))
            n = inside[4] + 7
            self.assertIn((inside[3], n), ((0x51, 23), (0x70, 39), (0x71, 39)))
            seen.append(inside[3])
            inside = inside[n:]
        self.assertEqual(seen, [0x51, 0x70, 0x71] * 3)	# apply, reset, undo; refusal and save sent nothing

    def test_switch_absent(self):
        self.u.pair()
        st, _, j, _ = self.u.req("GET", "/api/dsp")
        self.assertEqual((st, j["enabled"], j["saved"], j["applied"]), (200, False, None, None))
        for path in ("eq", "reset", "save"):
            self.assertEqual(self.u.req("POST", "/api/dsp/" + path, {})[0], 403, path)
        self.assertEqual(self.wire(), ([], b"", b""))
        self.assertFalse(os.path.exists(self.state))

    def test_screen_file_shows_on_the_page(self):
        with open(self.state, "w") as f:	# as the Equalizer screen writes it
            f.write("# OpenP2000 equalizer, written by the Equalizer page (research/dsp-eq/README.md).\n"
                    "preset=custom\nEQ " + " ".join("%d,81,%d" % (fr, 27 if fr == 63 else 18) for fr in
                    (31, 63, 80, 160, 375, 600, 800, 1000, 1250, 1600, 2200, 3150, 4400, 6300, 8000, 18000)) + "\n")
        self.u.pair()
        j = self.u.req("GET", "/api/dsp")[2]
        self.assertEqual((j["saved"]["preset"], j["saved"]["bands"][1]["gainDb"]), ("custom", 6.0))


class Basic(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.u = Unit()

    @classmethod
    def tearDownClass(cls):
        cls.u.close()

    def setUp(self):
        self.u.cookie = self.u.csrf = None

    def test_page_self_contained_with_csp(self):
        st, h, _, text = self.u.req("GET", "/")
        self.assertEqual(st, 200)
        csp = h["content-security-policy"]
        self.assertIn("default-src 'none'", csp)
        self.assertIn("script-src 'sha256-", csp)
        self.assertNotIn("unsafe-inline", csp)
        self.assertEqual(h["x-frame-options"], "DENY")
        self.assertNotIn(b"https://", text)
        self.assertNotIn(CODE.encode(), text)
        self.assertLess(len(text), 80 * 1024)	# (64 KiB until the CarPlay cards, 2026-12-16: 69 KB)

    def test_info_unpaired(self):
        st, _, j, _ = self.u.req("GET", "/api/info")
        self.assertEqual((st, j["paired"], j["write"]), (200, False, True))
        self.assertNotIn("csrf", j)

    def test_host_header_guard(self):
        for host in ("evil.example", "192.168.43.1.evil.example", "[::1]"):
            st, _, _, _ = self.u.req("GET", "/api/info", host=host)
            self.assertEqual(st, 421, host)
        st, _, _, _ = self.u.req("GET", "/", headers={"Host": "openp2000.local"})
        self.assertEqual(st, 200)

    def test_needs_pairing(self):
        for p in ("/api/status", "/api/logs", "/api/logs/net", "/api/dsp"):
            self.assertEqual(self.u.req("GET", p)[0], 401, p)
        self.assertEqual(self.u.req("POST", "/api/dsp/reset", {})[0], 401)

    def test_wrong_code(self):
        st, _, j, _ = self.u.req("POST", "/api/pair", {"code": "000000"})
        self.assertEqual(st, 403)

    def test_pair_and_cookie_flags(self):
        h, j = self.u.pair()
        ck = h["set-cookie"]
        for flag in ("HttpOnly", "SameSite=Strict", "Path=/"):
            self.assertIn(flag, ck)
        self.assertRegex(j["csrf"], "^[0-9a-f]{32}$")
        st, _, info, _ = self.u.req("GET", "/api/info")
        self.assertTrue(info["paired"])
        self.assertEqual(info["csrf"], j["csrf"])

    def test_status(self):
        self.u.pair()
        st, _, s, text = self.u.req("GET", "/api/status")
        self.assertEqual(st, 200)
        for k in ("uptime_s", "versions", "cpu", "memory_kib", "temperatures", "storage", "ubi", "wifi", "bluetooth",
                  "mcu", "autostart", "processes", "carplay"):
            self.assertIn(k, s)
        self.assertEqual(s["versions"]["kernel"], "6.12.21-p2000")
        self.assertEqual(s["versions"]["core"], "0.9.3-openp2000")
        self.assertEqual(s["wifi"]["count"], 2)
        self.assertTrue(all(c["mac"].startswith("xx:xx:xx:xx:") for c in s["wifi"]["clients"]))
        self.assertEqual(s["mcu"]["reverse"], True)
        self.assertEqual(s["mcu"]["version"], "NBT3.21")
        self.assertEqual(s["bluetooth"], {"adapters": 1, "connections": 1})
        st_ = {f["name"]: f for f in s["storage"]}
        self.assertEqual((st_["flash state"]["type"], st_["flash state"]["rw"]), ("ubifs", True))
        self.assertEqual({v["name"] for d in s["ubi"] for v in d["volumes"]}, {"p2000-state", "openp2000-root"})
        cp = s["carplay"]
        self.assertEqual(cp["sessions"]["active"], "carplay")
        self.assertEqual(cp["now_playing"]["title"], "Midnight City")
        self.assertNotIn(b"artwork", text)
        self.assertNotIn(b"config", text.split(b'"carplay"')[1][:20000])
        self.assertLess(len(text), 20000)
        # the hello is the only thing sent to core
        with open(os.path.join(self.u.dir, "core.sock.log")) as f:
            hello = json.loads(f.readline())
        self.assertEqual(hello, {"type": "hello", "protocol": 11, "client": "openp2000-webui"})
        # CPU share appears from the second sample on
        time.sleep(0.2)
        self.assertIn("busy_pct", self.u.req("GET", "/api/status")[2]["cpu"])

    def test_logs(self):
        self.u.pair()
        st, _, j, _ = self.u.req("GET", "/api/logs")
        self.assertIn("net", [l["name"] for l in j["logs"]])
        st, _, j, text = self.u.req("GET", "/api/logs/net")
        self.assertEqual(st, 200)
        self.assertNotIn(b"hunter2", text)
        self.assertEqual(j["withheld"], 2)	# the passphrase line and "...network name and passphrase..."
        st, _, j, text = self.u.req("GET", "/api/logs/hostapd")
        self.assertNotIn(b"a4:83:e7:12", text)
        st, _, j, _ = self.u.req("GET", "/api/logs/kernel?lines=2")
        self.assertEqual(len(j["lines"]), 2)
        self.assertEqual(j["lines"], ["[    0.001520] Linux version 6.12.21-p2000", "[    4.021000] rtw88: wlan0 ready"])
        st, _, j, _ = self.u.req("GET", "/api/logs/core")
        self.assertIn("[core] listening", j["lines"])
        self.assertEqual(self.u.req("GET", "/api/logs/nope")[0], 404)
        self.assertEqual(self.u.req("GET", "/api/logs/../../carry/hostapd.conf")[0], 400)
        self.assertEqual(self.u.req("GET", "/api/logs/%2e%2e%2fcarry")[0], 400)

    def test_post_guards(self):
        self.u.pair()
        csrf = self.u.csrf
        self.u.csrf = None
        self.assertEqual(self.u.req("POST", "/api/dsp/reset", {})[0], 403)	# no CSRF token
        self.u.csrf = "0" * 32
        self.assertEqual(self.u.req("POST", "/api/dsp/reset", {})[0], 403)	# wrong token
        self.u.csrf = csrf
        st = self.u.req("POST", "/api/dsp/reset", raw_body="{}", headers={"Content-Type": "text/plain", "X-CSRF-Token": csrf})[0]
        self.assertEqual(st, 415)
        st = self.u.req("POST", "/api/dsp/reset", {}, headers={"Origin": "http://evil.example"})[0]
        self.assertEqual(st, 403)
        st = self.u.req("POST", "/api/dsp/reset", raw_body="{nope", headers={"Content-Type": "application/json", "X-CSRF-Token": csrf})[0]
        self.assertEqual(st, 400)
        st = self.u.req("POST", "/api/dsp/reset", {}, headers={"Origin": "http://127.0.0.1:%d" % self.u.port})[0]
        self.assertEqual(st, 200)
        self.assertEqual(self.u.req("PUT", "/api/dsp")[0], 405)

    def test_dsp_roundtrip(self):
        """the openp2000-dsp --json contract through the server (the mock)"""
        dsp_roundtrip(self, self.u)

    def test_test_signal_clamped(self):
        self.u.pair()
        st, _, j, _ = self.u.req("POST", "/api/dsp/test", {"signal": "pink", "level_dbfs": 0, "seconds": 999})
        self.assertEqual(st, 200)
        self.assertEqual(j["playing"]["level_dbfs"], -10)
        self.assertLessEqual(j["playing"]["until"] - time.time(), 31)
        self.assertEqual(self.u.req("POST", "/api/dsp/test", {"signal": "white"})[0], 400)
        self.assertEqual(self.u.req("POST", "/api/dsp/test", {"signal": "pink; reboot"})[0], 400)
        self.assertEqual(self.u.req("POST", "/api/dsp/test", {"signal": "stop"})[2]["playing"], None)

    def test_left_right_sweep_and_recording(self):
        self.assertEqual(self.u.req("GET", "/api/dsp/recording")[0], 401)	# paired browsers only
        self.u.pair()
        self.u.req("POST", "/api/dsp/test", {"signal": "stop"})
        self.assertEqual(self.u.req("GET", "/api/dsp/recording")[0], 404)
        for bad in ({"signal": "pink", "record": True}, {"signal": "lrsweep", "record": 1}, {"signal": "lrsweep", "record": "yes"}):
            self.assertEqual(self.u.req("POST", "/api/dsp/test", bad)[0], 400, bad)
        st, _, j, _ = self.u.req("POST", "/api/dsp/test", {"signal": "lrsweep", "record": False})
        self.assertEqual((st, j["playing"]["signal"], j["playing"]["record"]), (200, "lrsweep", False))
        self.assertEqual(self.u.req("GET", "/api/dsp/recording")[0], 404)
        st, _, j, _ = self.u.req("POST", "/api/dsp/test", {"signal": "lrsweep", "record": True})
        self.assertEqual((st, j["playing"]["record"]), (200, True))
        st, hdrs, _, body = self.u.req("GET", "/api/dsp/recording")
        self.assertEqual(st, 200)
        self.assertEqual(body[:4] + body[8:12], b"RIFFWAVE")
        self.assertGreater(len(body), 16 * 16000 * 2)
        self.u.req("POST", "/api/dsp/test", {"signal": "stop"})
        self.assertEqual(self.u.req("GET", "/api/dsp/recording")[0], 404)

    def test_limits(self):
        c = socket.create_connection(("127.0.0.1", self.u.port))
        c.sendall(b"GET / HTTP/1.1\r\nHost: 127.0.0.1\r\nX: " + b"a" * 5000 + b"\r\n\r\n")
        self.assertIn(b" 413 ", c.recv(200))
        c.close()
        self.u.pair()
        st = self.u.req("POST", "/api/dsp/eq", raw_body="{" + " " * 9000 + "}",
                        headers={"Content-Type": "application/json", "X-CSRF-Token": self.u.csrf})[0]
        self.assertEqual(st, 413)
        c = socket.create_connection(("127.0.0.1", self.u.port))
        c.sendall(b"POST /api/pair HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\n")
        self.assertIn(b" 400 ", c.recv(200))
        c.close()

    def test_slow_client_does_not_block(self):
        slow = [socket.create_connection(("127.0.0.1", self.u.port)) for _ in range(3)]
        for s in slow:
            s.sendall(b"GET / HT")
        t = time.time()
        self.assertEqual(self.u.req("GET", "/api/info")[0], 200)
        self.assertLess(time.time() - t, 1)
        slow[0].settimeout(8)
        self.assertIn(b" 408 ", slow[0].recv(200))	# after the 5 s request deadline
        for s in slow:
            s.close()

    def test_zz_fuzz_survives(self):
        rnd = random.Random(1)
        pieces = [b"GET ", b"POST ", b"/api/", b"status", b"pair", b"\r\n", b"Host: 127.0.0.1", b"Content-Length: ",
                  b"99999999", b"-1", b"{", b"}", b"\"", b"\\", b"\x00", b"\xff", b"%", b"..", b":", b"Cookie: omsid=", b" "]
        for _ in range(300):
            data = b"".join(rnd.choice(pieces) for _ in range(rnd.randint(1, 40)))
            if rnd.random() < 0.3:
                data += bytes(rnd.getrandbits(8) for _ in range(rnd.randint(0, 200)))
            try:
                c = socket.create_connection(("127.0.0.1", self.u.port), 2)
                c.sendall(data + (b"\r\n\r\n" if rnd.random() < 0.7 else b""))
                c.shutdown(socket.SHUT_WR)
                c.settimeout(6)
                c.recv(100)
                c.close()
            except OSError:
                pass
        self.assertIsNone(self.u.proc.poll())
        self.assertEqual(self.u.req("GET", "/api/info")[0], 200)


class Variants(unittest.TestCase):
    def test_lockout_after_five_wrong_codes(self):
        u = Unit()
        try:
            for _ in range(5):
                self.assertEqual(u.req("POST", "/api/pair", {"code": "111111"})[0], 403)
            st, _, j, _ = u.req("POST", "/api/pair", {"code": CODE})
            self.assertEqual(st, 429)	# even the right code waits
            self.assertGreater(j["retry_s"], 20)
        finally:
            u.close()

    def test_read_only_unit(self):
        u = Unit(write=False)
        try:
            u.pair()
            self.assertEqual(u.req("GET", "/api/dsp")[0], 200)
            st, _, j, _ = u.req("POST", "/api/dsp/eq", {"bands": []})
            self.assertEqual(st, 403)
            self.assertIn("off", j["error"])
            self.assertFalse(u.req("GET", "/api/info")[2]["write"])
        finally:
            u.close()

    def test_write_switch_file_is_checked_at_every_request(self):
        # the unit's /etc/openp2000/dsp-eq.enable: no restart needed to turn writes on or off
        flag = tempfile.mkdtemp() + "/dsp-eq.enable"
        u = Unit(write=False, write_file=flag)
        try:
            u.pair()
            self.assertFalse(u.req("GET", "/api/info")[2]["write"])
            self.assertEqual(u.req("POST", "/api/dsp/eq", {"bands": []})[0], 403)
            self.assertEqual(u.req("POST", "/api/dsp/reset", {})[0], 403)
            self.assertEqual(u.req("POST", "/api/dsp/test", {"signal": "pink"})[0], 403)
            open(flag, "w").close()
            self.assertTrue(u.req("GET", "/api/info")[2]["write"])
            self.assertNotEqual(u.req("POST", "/api/dsp/reset", {})[0], 403)
            os.unlink(flag)
            self.assertEqual(u.req("POST", "/api/dsp/reset", {})[0], 403)
            self.assertFalse(u.req("GET", "/api/info")[2]["write"])
        finally:
            u.close()

    def test_random_code_file(self):
        u = Unit(fixed_code=False)
        try:
            p = u.dir + "/run/pair-code"
            with open(p) as f:
                code = f.read().strip()
            self.assertRegex(code, r"^\d{6}$")
            self.assertEqual(stat.S_IMODE(os.stat(p).st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(os.stat(u.dir + "/run").st_mode), 0o700)
            self.assertEqual(u.req("POST", "/api/pair", {"code": code})[0], 200)
        finally:
            u.close()

    def test_core_absent_refused_silent(self):
        for mode, expect in (("none", "not running"), ("refuse", "refused"), ("silent", "time budget")):
            u = Unit(core=mode)
            try:
                u.pair()
                t = time.time()
                st, _, s, _ = u.req("GET", "/api/status")
                self.assertEqual(st, 200)
                self.assertLess(time.time() - t, 1.5)
                self.assertIn(expect, json.dumps(s["carplay"]), mode)
                self.assertIsNone(s["versions"]["core"])
            finally:
                u.close()

    def test_dsp_backend_missing_and_hanging(self):
        u = Unit(dsp="/nonexistent/openp2000-dsp")
        try:
            u.pair()
            self.assertEqual(u.req("GET", "/api/dsp")[0], 503)
        finally:
            u.close()
        with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as f:
            f.write("#!/bin/sh\nsleep 20\n")
        os.chmod(f.name, 0o755)
        u = Unit(dsp=f.name)
        try:
            u.pair()
            t = time.time()
            self.assertEqual(u.req("GET", "/api/dsp")[0], 504)
            self.assertLess(time.time() - t, 7.5)
        finally:
            u.close()
            os.unlink(f.name)

    def test_tone_backend_missing(self):
        u = Unit(tone="/nonexistent/openp2000-testsignal")
        try:
            _, j = u.pair()
            self.assertFalse(j["tone"])
            self.assertFalse(u.req("GET", "/api/info")[2]["tone"])
            st, _, j, _ = u.req("POST", "/api/dsp/test", {"signal": "pink"})
            self.assertEqual((st, j["error"]), (503, "Test signal not available on this build"))
            self.assertIn(b"Test signal not available on this build", u.req("GET", "/")[3])
        finally:
            u.close()

    def test_real_tone_tool(self):
        """the shipped openp2000-testsignal behind the server (fake root, fake pacat)"""
        top = tempfile.TemporaryDirectory()
        tool = fake_root(top.name)
        with open(top.name + "/tmp/pacat.mode", "w") as f:
            f.write("hang")
        u = Unit(tone=tool, env_extra={"OPENP2000_ALLOW_NONROOT": "1", "OPENP2000_TESTSIGNAL_RUN": top.name + "/tmp"})
        try:
            self.assertTrue(u.pair()[1]["tone"])
            t = time.time()
            st, _, j, _ = u.req("POST", "/api/dsp/test", {"signal": "pink", "level_dbfs": 0, "seconds": 999})
            self.assertEqual((st, j["playing"]), (200, {"signal": "pink", "level_dbfs": -20, "seconds": 30, "record": False}))
            self.assertLess(time.time() - t, 3)	# the server is not held while it plays
            with open(top.name + "/tmp/pacat.pid") as f:
                pid = int(f.read())
            self.assertTrue(alive(pid))
            self.assertEqual(u.req("POST", "/api/dsp/test", {"signal": "stop"})[2]["playing"], None)
            time.sleep(0.2)
            self.assertFalse(alive(pid))
            with open(top.name + "/tmp/source-outputs", "w") as f:
                f.write("1\n")
            st, _, j, _ = u.req("POST", "/api/dsp/test", {"signal": "sweep"})
            self.assertEqual((st, j["error"]["code"]), (429, "mic_in_use"))
        finally:
            u.req("POST", "/api/dsp/test", {"signal": "stop"})
            u.close()
            top.cleanup()

    def test_mdns_legacy_unicast(self):
        u = Unit(mdns=True)
        try:
            time.sleep(1.3)	# joins on the first tick
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.settimeout(1.5)

            def ask(name, qtype=1, qid=0x1234):
                q = struct.pack(">HHHHHH", qid, 0, 1, 0, 0, 0)
                for label in name.split("."):
                    q += bytes([len(label)]) + label.encode()
                q += b"\x00" + struct.pack(">HH", qtype, 1)
                s.sendto(q, ("127.0.0.1", u.mport))
                try:
                    return s.recv(512)
                except socket.timeout:
                    return None

            a = ask("OpenP2000.local")
            self.assertIsNotNone(a)
            self.assertEqual(struct.unpack(">H", a[:2])[0], 0x1234)	# legacy: id echoed
            self.assertEqual(a[2] & 0x80, 0x80)
            self.assertEqual(struct.unpack(">HH", a[4:8]), (1, 1))	# question echoed, one answer
            self.assertEqual(a[-4:], bytes([127, 0, 0, 1]))
            self.assertEqual(struct.unpack(">I", a[-10:-6])[0], 10)	# legacy TTL
            self.assertIsNone(ask("other.local"))
            self.assertIsNone(ask("openp2000.local", qtype=28))
            s.close()
        finally:
            u.close()

    def test_idle_costs_nothing(self):
        u = Unit()
        try:
            def cpu_ticks():
                out = subprocess.run(["ps", "-o", "time=,rss=", "-p", str(u.proc.pid)], capture_output=True, text=True).stdout.split()
                # macOS prints M:SS.ss, procps [[DD-]HH:]MM:SS
                secs = 0.0
                for part in out[0].split("-")[-1].split(":"):
                    secs = secs * 60 + float(part)
                return secs, int(out[1])
            t0, _ = cpu_ticks()
            time.sleep(3)
            t1, rss = cpu_ticks()
            print("\n  idle: %.2f s CPU in 3 s, RSS %d KiB (host build)" % (t1 - t0, rss), file=sys.stderr)
            self.assertLess(t1 - t0, 0.05)
        finally:
            u.close()


class WifiCountry(unittest.TestCase):
    """the Wi-Fi country page (research/wifi-country-20261212.md): the in-car table from the
    initramfs (the repository's install/wifi-country.tab in the mock tree), the choice saved in
    the root for the next start, nothing applied now"""

    def setUp(self):
        self.u = Unit(write=False)	# no DSP write switch: the country does not need it

    def tearDown(self):
        self.u.close()

    def conf(self):
        return os.path.join(self.u.dir, "tree/newroot/var/lib/openp2000/wifi-country.conf")

    def test_needs_pairing_and_csrf(self):
        self.assertEqual(self.u.req("GET", "/api/wifi-country")[0], 401)
        self.assertEqual(self.u.req("POST", "/api/wifi-country", {"country": "AU"})[0], 401)
        self.u.pair()
        csrf, self.u.csrf = self.u.csrf, None
        self.assertEqual(self.u.req("POST", "/api/wifi-country", {"country": "AU"})[0], 403)
        st = self.u.req("POST", "/api/wifi-country", {"country": "AU"}, headers={"Origin": "http://evil.example", "X-CSRF-Token": csrf})[0]
        self.assertEqual(st, 403)
        self.assertFalse(os.path.exists(self.conf()))

    def test_table_and_default(self):
        self.u.pair()
        st, _, j, _ = self.u.req("GET", "/api/wifi-country")
        self.assertEqual(st, 200)
        self.assertTrue(j["available"])
        self.assertEqual((j["saved"], j["effective"], j["pending"]), ("00", "00", False))
        self.assertEqual(j["running"], {"country": "00", "band": "2.4", "channel": 6})
        rows = dict((r["cc"], r) for r in j["countries"])
        self.assertEqual(j["countries"][0]["cc"], "00")
        self.assertEqual((rows["00"]["band"], rows["00"]["channel"], rows["00"]["country_code"]), ("2.4", 6, False))
        for cc in ("AU", "NZ", "US"):
            self.assertEqual((rows[cc]["band"], rows[cc]["channel"], rows[cc]["width_mhz"]), ("5", 36, 20), cc)
        for cc in ("CA", "DE", "FR", "GB", "CH", "JP", "NO"):
            self.assertEqual((rows[cc]["band"], rows[cc]["channel"]), ("2.4", 6), cc)
        self.assertTrue(all(r["cap_dbm"] is None and r["country_code"] == (r["cc"] != "00") for r in j["countries"]))
        self.assertIn("40 mW", rows["DE"]["note"])
        self.assertIn("indoor", rows["CA"]["note"])
        # the page carries the responsibility note and the next-start rule
        page = self.u.req("GET", "/")[3].decode()
        self.assertIn("Choosing the country where the car is driven is your responsibility.", page)
        self.assertIn("at the next start of the unit", page)

    def test_save_for_the_next_start(self):
        self.u.pair()
        st, _, j, _ = self.u.req("POST", "/api/wifi-country", {"country": "AU"})
        self.assertEqual(st, 200, j)
        with open(self.conf()) as f:
            self.assertEqual(f.read(), "country=AU\n")
        self.assertEqual(stat.S_IMODE(os.stat(self.conf()).st_mode), 0o644)
        self.assertFalse(os.path.exists(self.conf() + ".new"))
        # saved, not running yet: the access point still runs the default
        self.assertEqual((j["saved"], j["effective"], j["pending"]), ("AU", "AU", True))
        self.assertEqual(j["running"]["band"], "2.4")
        # back to not set
        st, _, j, _ = self.u.req("POST", "/api/wifi-country", {"country": "00"})
        self.assertEqual(st, 200)
        with open(self.conf()) as f:
            self.assertEqual(f.read(), "country=00\n")
        self.assertEqual((j["saved"], j["pending"]), ("00", False))

    def test_refusals(self):
        self.u.pair()
        for bad in ({"country": "ZZ"}, {"country": "au"}, {"country": "AUS"}, {"country": ""}, {"country": "../x"},
                    {"country": 36}, {"nope": "AU"}):
            st, _, j, _ = self.u.req("POST", "/api/wifi-country", bad)
            self.assertEqual(st, 400, bad)
            self.assertIn("error", j)
        self.assertFalse(os.path.exists(self.conf()))
        # a link where the setting goes is not written through
        os.makedirs(os.path.dirname(self.conf()), exist_ok=True)
        target = os.path.join(self.u.dir, "elsewhere")
        os.symlink(target, self.conf() + ".new")
        st = self.u.req("POST", "/api/wifi-country", {"country": "US"})[0]
        self.assertEqual(st, 200)
        self.assertFalse(os.path.exists(target))
        self.assertFalse(os.path.islink(self.conf()))

    def test_saved_value_as_the_flash_carry_reads_it(self):
        self.u.pair()
        os.makedirs(os.path.dirname(self.conf()), exist_ok=True)
        for text, saved, eff in (("country=US\n", "US", "US"), ("country=ZZ\n", "ZZ", "00"), ("country=us\n", "00", "00"),
                                 ("junk\n", "00", "00"), ("country=" + "A" * 400 + "\n", "00", "00")):
            with open(self.conf(), "w") as f:
                f.write(text)
            j = self.u.req("GET", "/api/wifi-country")[2]
            self.assertEqual((j["saved"], j["effective"]), (saved, eff), text[:20])

    def test_capped_or_dfs_rows_are_not_offered(self):
        tab = os.path.join(self.u.dir, "tree/lib/p2000/wifi-country.tab")
        with open(tab) as f:
            text = f.read()
        text = text.replace("AU|Australia|5|36|-|", "AU|Australia|5|36|16|").replace("US|United States|5|36|", "US|United States|5|52|")
        with open(tab, "w") as f:
            f.write(text)
        self.u.pair()
        ccs = [r["cc"] for r in self.u.req("GET", "/api/wifi-country")[2]["countries"]]
        self.assertNotIn("AU", ccs)
        self.assertNotIn("US", ccs)
        self.assertIn("NZ", ccs)
        self.assertEqual(self.u.req("POST", "/api/wifi-country", {"country": "AU"})[0], 400)

    def test_no_table(self):
        os.remove(os.path.join(self.u.dir, "tree/lib/p2000/wifi-country.tab"))
        self.u.pair()
        st, _, j, _ = self.u.req("GET", "/api/wifi-country")
        self.assertEqual(st, 200)
        self.assertFalse(j["available"])
        self.assertEqual(self.u.req("POST", "/api/wifi-country", {"country": "AU"})[0], 503)



class CarPlaySettings(unittest.TestCase):
    """CarPlay's driving side and the button back to the car (research/carplay-hand-and-button-20261216.md):
    files in the root for the next start, which carplay-config.sh puts into LIVI's config.json"""

    BRANDING = os.path.join(TOP, "..", "branding")
    HEADER = ("# Settings kept across power-offs, written by the OpenP2000 settings pages.\n"
              "# carplay-config.sh puts the valid lines into LIVI's config.json at start.\n")

    def setUp(self):
        self.u = Unit(write=False)	# no DSP write switch: these do not need it

    def tearDown(self):
        self.u.close()

    def path(self, name):
        return os.path.join(self.u.dir, "tree/newroot/var/lib/openp2000", name)

    def read(self, name, mode="r"):
        with open(self.path(name), mode) as f:
            return f.read()

    def put(self, name, data):
        os.makedirs(os.path.dirname(self.path(name)), exist_ok=True)
        with open(self.path(name), "wb" if isinstance(data, bytes) else "w") as f:
            f.write(data)

    def pics(self):
        out = {}
        for n in (120, 180, 256):
            with open(os.path.join(self.BRANDING, "carplay-icon-%d.png" % n), "rb") as f:
                out[n] = f.read()
        return out

    @staticmethod
    def b64(d):
        import base64
        return base64.b64encode(d).decode()

    def files(self):
        d = self.path("")
        return sorted(os.listdir(d)) if os.path.isdir(d) else []

    def test_needs_pairing_csrf_and_origin(self):
        for path, body in (("/api/driving-side", {"side": "rhd"}), ("/api/carplay-brand", {"label": "x"})):
            self.assertEqual(self.u.req("GET", path)[0], 401)
            self.assertEqual(self.u.req("POST", path, body)[0], 401)
        self.u.pair()
        csrf, self.u.csrf = self.u.csrf, None
        for path, body in (("/api/driving-side", {"side": "rhd"}), ("/api/carplay-brand", {"label": "x"})):
            self.assertEqual(self.u.req("POST", path, body)[0], 403)
            st = self.u.req("POST", path, body, headers={"Origin": "http://evil.example", "X-CSRF-Token": csrf})[0]
            self.assertEqual(st, 403)
            st = self.u.req("POST", path, raw_body=json.dumps(body), headers={"Content-Type": "text/plain", "X-CSRF-Token": csrf})[0]
            self.assertEqual(st, 415)
        self.assertEqual(self.files(), [])

    def test_driving_side_rewrites_only_its_line(self):
        self.u.pair()
        st, _, j, _ = self.u.req("GET", "/api/driving-side")
        self.assertEqual((st, j["saved"]), (200, None))
        # default with no file: nothing is written
        self.assertEqual(self.u.req("POST", "/api/driving-side", {"side": "default"})[0], 200)
        self.assertEqual(self.files(), [])
        # a new file: what the UI writes first, then the line
        st, _, j, _ = self.u.req("POST", "/api/driving-side", {"side": "rhd"})
        self.assertEqual((st, j["saved"]), (200, "rhd"), j)
        self.assertEqual(self.read("ui-settings.conf"), self.HEADER + "hand=1\n")
        self.assertEqual(stat.S_IMODE(os.stat(self.path("ui-settings.conf")).st_mode), 0o644)
        # the UI's own file: its lines stay as they are, the hand= lines become one
        self.put("ui-settings.conf", self.HEADER + "autoConn=false\nhand=0\naudioVolume=0.60\nhand=1\nautoSwitchOnReverse=true")
        st, _, j, _ = self.u.req("POST", "/api/driving-side", {"side": "lhd"})
        self.assertEqual((st, j["saved"]), (200, "lhd"))
        self.assertEqual(self.read("ui-settings.conf"), self.HEADER + "autoConn=false\naudioVolume=0.60\nautoSwitchOnReverse=true\nhand=0\n")
        st, _, j, _ = self.u.req("POST", "/api/driving-side", {"side": "default"})
        self.assertEqual((st, j["saved"]), (200, None))
        self.assertEqual(self.read("ui-settings.conf"), self.HEADER + "autoConn=false\naudioVolume=0.60\nautoSwitchOnReverse=true\n")
        self.assertEqual(self.files(), ["ui-settings.conf"], "no .new left")
        # what is saved is read as carplay-config.sh reads it: the last valid line
        for text, saved in (("hand=1\nhand=x\n", "rhd"), ("hand=0\nhand=1 \n", "lhd"), ("hand=2\n", None), ("HAND=1\n", None),
                            ("hand=1\r\n", None), ("x" * 1100 + "\nhand=1\n", None)):
            self.put("ui-settings.conf", text)
            self.assertEqual(self.u.req("GET", "/api/driving-side")[2]["saved"], saved, text[:20])

    def test_driving_side_refusals(self):
        self.u.pair()
        for bad in ({"side": "left"}, {"side": "RHD"}, {"side": ""}, {"side": 1}, {"hand": "rhd"}, {"side": "rhd\n"}):
            st, _, j, _ = self.u.req("POST", "/api/driving-side", bad)
            self.assertEqual(st, 400, bad)
            self.assertIn("error", j)
        self.assertEqual(self.files(), [])
        # a directory in the file's place: refused, not replaced
        os.makedirs(self.path("ui-settings.conf"))
        self.assertEqual(self.u.req("POST", "/api/driving-side", {"side": "rhd"})[0], 409)
        os.rmdir(self.path("ui-settings.conf"))
        # a file too long for anyone to read is replaced by a fresh one
        self.put("ui-settings.conf", "autoConn=false\n" * 100)
        self.assertEqual(self.u.req("POST", "/api/driving-side", {"side": "rhd"})[0], 200)
        self.assertEqual(self.read("ui-settings.conf"), self.HEADER + "hand=1\n")
        # nearly full: one more line would pass 1024 bytes
        self.put("ui-settings.conf", "#" * 1020 + "\n")
        self.assertEqual(self.u.req("POST", "/api/driving-side", {"side": "rhd"})[0], 409)
        # a link where the new file goes is not written through
        target = os.path.join(self.u.dir, "elsewhere")
        os.remove(self.path("ui-settings.conf"))
        os.symlink(target, self.path("ui-settings.conf.new"))
        self.assertEqual(self.u.req("POST", "/api/driving-side", {"side": "lhd"})[0], 200)
        self.assertFalse(os.path.exists(target))
        self.assertFalse(os.path.islink(self.path("ui-settings.conf")))

    def test_button_name_and_pictures(self):
        self.u.pair()
        st, _, j, _ = self.u.req("GET", "/api/carplay-brand")
        self.assertEqual(st, 200)
        self.assertEqual((j["label"], j["icons"], j["default_label"], j["label_max"], j["icon_max_bytes"], j["sizes"]),
                         (None, False, "OpenP2000", 20, 24576, [120, 180, 256]))
        self.assertNotIn("icon120", j)
        st, _, j, _ = self.u.req("POST", "/api/carplay-brand", {"label": "My car"})
        self.assertEqual((st, j["label"], j["icons"]), (200, "My car", False), j)
        self.assertEqual(self.read("carplay-label.conf"), "label=My car\n")
        p = self.pics()
        st, _, j, _ = self.u.req("POST", "/api/carplay-brand", {"icons": dict((str(n), self.b64(d)) for n, d in p.items())})
        self.assertEqual((st, j["label"], j["icons"]), (200, "My car", True), j)
        for n, d in p.items():
            self.assertEqual(self.read("carplay-icon-%d.png" % n, "rb"), d)
        self.assertEqual(j["icon120"], self.b64(p[120]))
        # the name alone back to the default; then the pictures
        self.assertEqual(self.u.req("POST", "/api/carplay-brand", {"label": ""})[2]["label"], None)
        self.assertFalse(os.path.exists(self.path("carplay-label.conf")))
        self.assertEqual(self.u.req("POST", "/api/carplay-brand", {"icons": None})[2]["icons"], False)
        self.assertEqual(self.files(), [])
        # both, then reset
        body = {"label": "It's (my) car: 1&2?", "icons": dict((str(n), self.b64(d)) for n, d in p.items())}
        self.assertEqual(self.u.req("POST", "/api/carplay-brand", body)[0], 200)
        self.assertEqual(len(self.files()), 4)
        st, _, j, _ = self.u.req("POST", "/api/carplay-brand", {"reset": True})
        self.assertEqual((st, j["label"], j["icons"]), (200, None, False))
        self.assertEqual(self.files(), [])

    def test_button_refusals_write_nothing(self):
        self.u.pair()
        p = self.pics()
        good = dict((str(n), self.b64(d)) for n, d in p.items())
        big = p[256] + b"\0" * (24577 - len(p[256]))
        for bad in ({}, {"label": "x" * 21}, {"label": " lead"}, {"label": "trail "}, {"label": 'a"b'}, {"label": "a\\b"},
                    {"label": "<b>"}, {"label": "caf\u00e9"}, {"label": "tab\there"}, {"label": 5}, {"label": None},
                    {"label": "ok", "icons": dict(good, **{"180": good["120"]})},
                    {"icons": {"120": good["120"], "180": good["180"]}},
                    {"icons": dict(good, **{"256": "not base64!"})},
                    {"icons": dict(good, **{"256": good["256"][:-1]})},
                    {"icons": dict(good, **{"256": "=" + good["256"][1:]})},
                    {"icons": dict(good, **{"256": self.b64(big)})},
                    {"icons": dict(good, **{"120": self.b64(b"GIF89a" + b"x" * 100)})},
                    {"icons": dict(good, **{"120": self.b64(p[120][:30])})},
                    {"icons": "yes"}, {"icons": [good["120"]]},
                    {"reset": False}, {"reset": True, "label": "x"}):
            st, _, j, _ = self.u.req("POST", "/api/carplay-brand", bad)
            self.assertEqual(st, 400, str(bad)[:80])
            self.assertIn("error", j)
            self.assertEqual(self.files(), [], str(bad)[:80])
        # the names the boot script takes are taken here too
        for name in ("A", "12345678901234567890", "a-b_c.d,e+f!", "My BMW"):
            self.assertEqual(self.u.req("POST", "/api/carplay-brand", {"label": name})[0], 200, name)

    def test_body_limit_is_raised_for_this_route_only(self):
        self.u.pair()
        h = {"Content-Type": "application/json", "X-CSRF-Token": self.u.csrf}
        self.assertEqual(self.u.req("POST", "/api/carplay-brand", raw_body="{" + " " * 99000 + "}", headers=h)[0], 400)
        self.assertEqual(self.u.req("POST", "/api/carplay-brand", raw_body="{" + " " * 110000 + "}", headers=h)[0], 413)
        self.assertEqual(self.u.req("POST", "/api/driving-side", raw_body="{" + " " * 9000 + "}", headers=h)[0], 413)
        self.assertEqual(self.u.req("POST", "/api/wifi-country", raw_body="{" + " " * 9000 + "}", headers=h)[0], 413)
        # three pictures at the limit fit
        pics = {}
        for n in (120, 180, 256):
            d = b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR" + struct.pack(">II", n, n) + b"\x08\x06\0\0\0"
            pics[str(n)] = self.b64(d + os.urandom(24576 - len(d)))
        st, _, j, _ = self.u.req("POST", "/api/carplay-brand", {"label": "Twenty characters ok", "icons": pics})
        self.assertEqual((st, j.get("icons")), (200, True), j)
        self.assertIsNone(self.u.proc.poll(), "the server is still running")

    def test_page_says_when_it_applies(self):
        page = self.u.req("GET", "/")[3].decode()
        for text in ("Driving side", "CarPlay button", "it applies at the next start of the unit",
                     "Settings &gt; CarPlay &gt; Driving side changes it at once", "OpenP2000 comes with no car maker's logo"):
            self.assertIn(text, page)
        self.assertNotIn("certified", page.lower())

    def test_carplay_config_reads_what_was_saved(self):
        """end to end, offline: the files written here, then rootfs/outer/carplay-config.sh on them"""
        self.u.pair()
        p = self.pics()
        self.put("ui-settings.conf", self.HEADER + "autoConn=false\n")
        self.assertEqual(self.u.req("POST", "/api/driving-side", {"side": "lhd"})[0], 200)
        body = {"label": "My car", "icons": dict((str(n), self.b64(d)) for n, d in p.items())}
        self.assertEqual(self.u.req("POST", "/api/carplay-brand", body)[0], 200)
        cc = os.path.join(TOP, "..", "rootfs/outer/carplay-config.sh")
        ap = os.path.join(self.u.dir, "hostapd.conf")
        with open(ap, "w") as f:
            f.write("ssid=x\nhw_mode=a\nchannel=36\ncountry_code=AU\nwpa_passphrase=made-up-test-value\n")
        out = os.path.join(self.u.dir, "config.json")
        env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOSTAPD_CONFS": ap, "OUT": out, "CP_HAND": "rhd",
               "UI_SETTINGS": self.path("ui-settings.conf"), "UI_SETTINGS_LOG": os.path.join(self.u.dir, "ui.log"),
               "CARPLAY_BUTTON_DIR": self.path("")}
        r = subprocess.run(["sh", cc], env=env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(out) as f:
            c = json.load(f)
        import base64
        self.assertEqual((c["hand"], c["autoConn"], c["oemName"]), (0, False, "My car"))
        for n, d in p.items():
            self.assertEqual(base64.b64decode(c["carplayIcon%d" % n]), d)
        self.assertNotIn("made-up-test-value", r.stderr + r.stdout)
        # back to the defaults: the stick's CP_HAND and LIVI's own name and picture
        self.assertEqual(self.u.req("POST", "/api/driving-side", {"side": "default"})[0], 200)
        self.assertEqual(self.u.req("POST", "/api/carplay-brand", {"reset": True})[0], 200)
        r = subprocess.run(["sh", cc], env=env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(out) as f:
            c = json.load(f)
        self.assertEqual(c["hand"], 1)
        self.assertFalse(any(k == "oemName" or k.startswith("carplayIcon") for k in c))


if __name__ == "__main__":
    unittest.main()
