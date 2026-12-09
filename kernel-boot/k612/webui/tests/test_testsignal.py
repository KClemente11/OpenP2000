#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Yoni Gozman
"""Host tests for openp2000-testsignal: the samples (--pcm) and the playing
process against a fake root with a fake pacat and pactl. No sound is made.
usage: python3 -I tests/test_testsignal.py [-v]   (after `make`)"""
import array
import cmath
import json
import math
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.dirname(HERE)
BIN = os.path.join(TOP, "build/host/openp2000-testsignal")
RATE = 48000

PACAT = """#!/bin/sh
R=${0%/usr/bin/pacat}
if [ "$1" = --record ]; then	# a paced 16 kHz mono recorder
	echo $$ > "$R/tmp/parec.pid"
	echo "$*" > "$R/tmp/parec.args"
	[ "$(cat "$R/tmp/parec.mode" 2>/dev/null)" = fail ] && exit 1
	while :; do head -c 3200 /dev/zero; sleep 0.1; done
fi
echo $$ > "$R/tmp/pacat.pid"
echo "$* XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR PULSE_SERVER=$PULSE_SERVER" > "$R/tmp/pacat.args"
case $(cat "$R/tmp/pacat.mode" 2>/dev/null) in
hang) exec sleep 60 ;;
fail) exit 1 ;;
*) exec cat > "$R/tmp/pacat.pcm" ;;
esac
"""
PACTL = """#!/bin/sh
R=${0%/usr/bin/pactl}
[ "$*" = "list short source-outputs" ] || exit 2
cat "$R/tmp/source-outputs" 2>/dev/null
exit 0
"""


def fake_root(top):
    """a root as the tool expects it; returns the path of the tool inside it"""
    for d in ("usr/lib/openp2000", "usr/bin", "run/user/0/pulse", "tmp"):
        os.makedirs(os.path.join(top, d), exist_ok=True)
    tool = os.path.join(top, "usr/lib/openp2000/openp2000-testsignal")
    shutil.copy(BIN, tool)
    for name, text in (("pacat", PACAT), ("pactl", PACTL)):
        p = os.path.join(top, "usr/bin", name)
        with open(p, "w") as f:
            f.write(text)
        os.chmod(p, 0o755)
    open(os.path.join(top, "run/user/0/pulse/native"), "w").close()
    return tool


def alive(pid):
    try:
        with open("/proc/%d/stat" % pid) as f:
            return f.read().rsplit(")", 1)[1].split()[0] != "Z"
    except FileNotFoundError:
        if os.path.isdir("/proc/self"):
            return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def pcm(*args):
    raw = subprocess.run([BIN, "--pcm"] + list(args), check=True, capture_output=True).stdout
    s = array.array("h", raw)
    if sys.byteorder == "big":
        s.byteswap()
    return s


def dbfs(x):
    return 10 * math.log10(sum(v * v for v in x) / len(x) / 32767.0 ** 2)


def fft(x):
    n = len(x)
    if n == 1:
        return x
    even, odd = fft(x[0::2]), fft(x[1::2])
    t = [cmath.exp(-2j * math.pi * k / n) * odd[k] for k in range(n // 2)]
    return [even[k] + t[k] for k in range(n // 2)] + [even[k] - t[k] for k in range(n // 2)]


class Samples(unittest.TestCase):
    def test_format_duration_level(self):
        for sig in ("pink", "sweep"):
            s = pcm(sig, "--level-dbfs", "-20", "--seconds", "4")
            self.assertEqual(len(s), 4 * RATE * 2, sig)	# S16, stereo, 48 kHz
            self.assertEqual(s[0::2], s[1::2], sig)
            left = s[0::2]
            self.assertAlmostEqual(dbfs(left[RATE // 10:-RATE // 10]), -20, delta=0.7, msg=sig)
            self.assertLessEqual(max(map(abs, s)), round(0.501 * 32767), sig)
            self.assertEqual((left[0], left[-1]), (0, 0), sig)	# faded in and out
        self.assertLessEqual(max(map(abs, pcm("sweep", "--seconds", "1"))), round(0.1415 * 32767))	# -17 dBFS peak

    def test_never_louder_or_longer(self):
        s = pcm("pink", "--level-dbfs", "0", "--seconds", "999")
        self.assertEqual(len(s), 30 * RATE * 2)
        self.assertAlmostEqual(dbfs(s[RATE:-RATE:2]), -20, delta=0.7)
        self.assertLess(max(map(abs, s)), 32767 // 2 + 40)
        self.assertAlmostEqual(dbfs(pcm("pink", "--level-dbfs", "-35", "--seconds", "3")[RATE:-RATE]), -35, delta=1.0)
        self.assertEqual(len(pcm("sweep", "--seconds", "0")), RATE * 2)

    def test_pink_has_equal_power_per_octave(self):
        left = pcm("pink", "--seconds", "6")[0::2]
        n, power = 8192, [0.0] * 4096
        win = [0.5 - 0.5 * math.cos(2 * math.pi * i / n) for i in range(n)]
        for a in range(RATE, RATE + 16 * n, n):
            spec = fft([complex(left[a + i] * win[i]) for i in range(n)])
            for k in range(4096):
                power[k] += abs(spec[k]) ** 2

        def octave(f):
            return 10 * math.log10(sum(power[int(f / 1.414 * n / RATE):int(f * 1.414 * n / RATE)]))
        ref = octave(1000)
        for f in (63, 125, 250, 500, 2000, 4000, 8000):
            self.assertAlmostEqual(octave(f), ref, delta=2.0, msg=f)

    def test_lrsweep_left_right_both(self):
        s = pcm("lrsweep", "--seconds", "3")
        self.assertEqual(len(s), 16 * RATE * 2)	# 16 s whatever --seconds says
        left, right = s[0::2], s[1::2]
        per, sw = int(5.5 * RATE), 4 * RATE

        def rms(x):
            return dbfs(x) if any(x) else -200
        self.assertAlmostEqual(rms(left[RATE // 10:sw - RATE // 10]), -20, delta=0.5)
        self.assertEqual(rms(right[0:per]), -200)
        self.assertEqual(rms(left[per:2 * per]), -200)
        self.assertAlmostEqual(rms(right[per + RATE // 10:per + sw - RATE // 10]), -20, delta=0.5)
        self.assertEqual(list(left[2 * per:2 * per + sw]), list(right[2 * per:2 * per + sw]))
        self.assertEqual(rms(s[2 * (2 * per + sw):]), -200)	# 1 s of silence at the end
        self.assertLess(max(map(abs, pcm("lrsweep", "--level-dbfs", "0"))), round(0.1415 * 32767) + 2)

    def test_bad_arguments(self):
        for args in ([], ["pink"], ["--json"], ["--json", "white"], ["--json", "pink", "--seconds"],
                     ["--json", "pink", "--seconds", "x"], ["--json", "pink", "--level-dbfs", "nan"],
                     ["--json", "pink", "--volume", "1"], ["--pcm", "stop"], ["--json", "pink", "--record"],
                     ["--json", "sweep", "--record"]):
            p = subprocess.run([BIN] + args, capture_output=True, text=True)
            self.assertEqual(p.returncode, 2, args)
            self.assertFalse(json.loads(p.stdout)["ok"], args)


class Playing(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = self.tmp.name
        self.tool = fake_root(self.root)
        # no OPENP2000_TESTSIGNAL_ROOT: the root comes from the tool's own path
        self.env = dict(os.environ, OPENP2000_ALLOW_NONROOT="1", OPENP2000_TESTSIGNAL_RUN=self.root + "/tmp")

    def tearDown(self):
        self.run_tool("stop")
        self.tmp.cleanup()

    def put(self, name, text):
        with open(os.path.join(self.root, name), "w") as f:
            f.write(text)

    def get(self, name):
        with open(os.path.join(self.root, name)) as f:
            return f.read()

    def run_tool(self, *args):
        p = subprocess.run([self.tool, "--json"] + list(args), env=self.env, capture_output=True, text=True, timeout=6)
        return p.returncode, json.loads(p.stdout)

    def wait_gone(self, pid, seconds):
        end = time.time() + seconds
        while alive(pid) and time.time() < end:
            time.sleep(0.05)
        return not alive(pid)

    def test_plays_the_samples_and_leaves_nothing(self):
        t = time.time()
        rc, j = self.run_tool("pink", "--level-dbfs", "-10", "--seconds", "2")
        self.assertEqual((rc, j), (0, {"ok": True, "playing": {"signal": "pink", "level_dbfs": -20, "seconds": 2, "record": False}}))
        self.assertLess(time.time() - t, 3)	# returns while it plays
        pid = int(self.get("tmp/pacat.pid"))
        self.assertTrue(self.wait_gone(pid, 4))
        self.assertEqual(os.path.getsize(self.root + "/tmp/pacat.pcm"), 2 * RATE * 4)
        args = self.get("tmp/pacat.args")
        for want in ("--playback --raw --format=s16le --rate=48000 --channels=2", "XDG_RUNTIME_DIR=/run/user/0",
                     "PULSE_SERVER=unix:/run/user/0/pulse/native"):
            self.assertIn(want, args)
        self.assertNotIn("volume", args)
        time.sleep(0.2)
        self.assertFalse(os.path.exists(self.root + "/tmp/openp2000-testsignal.pid"))

    def test_lrsweep_records_with_the_microphone(self):
        wav = self.root + "/tmp/openp2000-testsignal.wav"
        open(wav, "w").close()	# an old recording goes when a signal starts
        rc, j = self.run_tool("lrsweep", "--record")
        self.assertEqual((rc, j["playing"]), (0, {"signal": "lrsweep", "level_dbfs": -20, "seconds": 16, "record": True}))
        self.assertFalse(os.path.exists(wav))
        self.assertIn("--record --raw --format=s16le --rate=16000 --channels=1", self.get("tmp/parec.args"))
        rec = int(self.get("tmp/parec.pid"))
        daemon = int(self.get("tmp/openp2000-testsignal.pid"))
        self.assertTrue(self.wait_gone(daemon, 22))
        self.assertFalse(alive(rec))
        self.assertEqual(os.path.getsize(self.root + "/tmp/pacat.pcm"), 16 * RATE * 4)
        with open(wav, "rb") as f:
            head = f.read(44)
            body = f.read()
        self.assertEqual((head[:4], head[8:16], head[36:40]), (b"RIFF", b"WAVEfmt ", b"data"))
        self.assertEqual(int.from_bytes(head[24:28], "little"), 16000)
        self.assertEqual(int.from_bytes(head[40:44], "little"), len(body))
        self.assertGreater(len(body), 16 * 16000 * 2 * 0.9)
        self.assertFalse(os.path.exists(wav + ".part"))
        self.assertEqual(self.run_tool("stop")[0], 0)
        self.assertFalse(os.path.exists(wav))

    def test_a_stopped_or_failed_recording_leaves_no_file(self):
        wav = self.root + "/tmp/openp2000-testsignal.wav"
        self.put("tmp/pacat.mode", "hang")
        self.assertEqual(self.run_tool("lrsweep", "--record")[0], 0)
        rec = int(self.get("tmp/parec.pid"))
        time.sleep(1)
        self.assertEqual(self.run_tool("stop")[0], 0)
        self.assertTrue(self.wait_gone(rec, 2))
        time.sleep(0.3)
        self.assertFalse(os.path.exists(wav) or os.path.exists(wav + ".part"))
        self.put("tmp/parec.mode", "fail")	# the recorder dies: the signal stops
        self.run_tool("lrsweep", "--record")
        end = time.time() + 3
        while os.path.exists(self.root + "/tmp/openp2000-testsignal.pid") and time.time() < end:
            time.sleep(0.05)
        self.assertFalse(os.path.exists(self.root + "/tmp/openp2000-testsignal.pid"))	# it ended by itself
        self.assertFalse(os.path.exists(wav) or os.path.exists(wav + ".part"))

    def test_stop_and_replace(self):
        self.put("tmp/pacat.mode", "hang")
        self.assertEqual(self.run_tool("pink", "--seconds", "30")[0], 0)
        first = int(self.get("tmp/pacat.pid"))
        daemon = int(self.get("tmp/openp2000-testsignal.pid"))
        self.assertEqual(self.run_tool("sweep", "--seconds", "30")[0], 0)
        second = int(self.get("tmp/pacat.pid"))
        self.assertNotEqual(first, second)
        self.assertTrue(self.wait_gone(first, 1) and self.wait_gone(daemon, 1))
        daemon = int(self.get("tmp/openp2000-testsignal.pid"))
        self.assertEqual(self.run_tool("stop"), (0, {"ok": True, "playing": None}))
        self.assertTrue(self.wait_gone(second, 1) and self.wait_gone(daemon, 1))
        self.assertEqual(self.run_tool("stop")[0], 0)

    def test_a_stuck_player_is_ended_by_the_deadline(self):
        self.put("tmp/pacat.mode", "hang")
        self.assertEqual(self.run_tool("pink", "--seconds", "1")[0], 0)
        pid = int(self.get("tmp/pacat.pid"))
        daemon = int(self.get("tmp/openp2000-testsignal.pid"))
        t = time.time()
        self.assertTrue(self.wait_gone(pid, 8) and self.wait_gone(daemon, 2))
        self.assertLess(time.time() - t, 6)

    def test_the_player_has_its_own_limit(self):
        """even with the generator killed outright"""
        self.put("tmp/pacat.mode", "hang")
        self.assertEqual(self.run_tool("pink", "--seconds", "1")[0], 0)
        pid = int(self.get("tmp/pacat.pid"))
        os.kill(int(self.get("tmp/openp2000-testsignal.pid")), signal.SIGKILL)
        self.assertTrue(self.wait_gone(pid, 8))	# PR_SET_PDEATHSIG on Linux, else alarm(1 + 5)

    def test_refused_while_the_microphone_is_in_use(self):
        self.put("tmp/source-outputs", "42\t1\t7\tprotocol-native.c\ts16le 1ch 16000Hz\n")
        rc, j = self.run_tool("pink")
        self.assertEqual((rc, j["error"]["code"]), (6, "mic_in_use"))
        self.assertFalse(os.path.exists(self.root + "/tmp/pacat.pid"))

    def call(self):
        p = subprocess.Popen([sys.executable, "-I", "-c", "import time; time.sleep(30)", "openp2000-call-aec.conf"])
        self.addCleanup(lambda: (p.kill(), p.wait()))
        time.sleep(0.1)
        self.put("run/user/0/openp2000-call-aec.pid", "%d\n" % p.pid)

    def test_refused_during_a_call(self):
        self.call()
        rc, j = self.run_tool("pink")
        self.assertEqual((rc, j["error"]["code"]), (6, "call_active"))
        self.assertFalse(os.path.exists(self.root + "/tmp/pacat.pid"))

    def test_a_call_stops_it(self):
        self.put("tmp/pacat.mode", "hang")
        self.assertEqual(self.run_tool("pink", "--seconds", "30")[0], 0)
        pid = int(self.get("tmp/pacat.pid"))
        self.call()
        self.assertTrue(self.wait_gone(pid, 2))

    def test_no_sound_and_a_failing_player(self):
        self.put("tmp/pacat.mode", "fail")
        rc, j = self.run_tool("pink")
        self.assertEqual((rc, j["error"]["code"]), (1, "player_failed"))
        os.unlink(self.root + "/run/user/0/pulse/native")
        rc, j = self.run_tool("pink")
        self.assertEqual((rc, j["error"]["code"]), (1, "no_sound"))
        os.unlink(self.root + "/usr/bin/pacat")
        self.assertEqual(self.run_tool("pink")[1]["error"]["code"], "no_player")


if __name__ == "__main__":
    unittest.main()
