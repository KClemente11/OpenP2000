#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Yoni Gozman
"""Mock livi-core state socket (livi-core-proto framing: u32 LE length + JSON).
Answers a hello with a welcome carrying a state shaped like core's State
(camelCase), including a large artwork and config so the server's pruning is
exercised. usage: core.py SOCKET_PATH [--refuse] [--silent]"""
import json
import os
import socket
import struct
import sys
import threading

PROTOCOL = 11
path = sys.argv[1]
refuse = "--refuse" in sys.argv
silent = "--silent" in sys.argv

STATE = {
    "front": {"main": "projection", "cluster": "livi", "aux": "livi"},
    "sessions": {"active": "carplay", "position": 0, "total": 1},
    "nowPlaying": {"title": "Midnight City", "artist": "M83", "album": "Hurry Up, We're Dreaming", "app": "Music",
                   "durationMs": 243000.0, "elapsedMs": 61000.0, "playing": True,
                   "artwork": "data:image/jpeg;base64," + "A" * 60000},
    "navigation": {}, "system": {"wifiInterfaces": ["wlan0"], "btAdapters": ["hci0"]},
    "devices": [{"id": "d1", "name": "Test iPhone", "model": "iPhone16,1", "protocol": "carplay",
                 "lastTransport": "wireless", "status": "connected", "batteryLevel": 0.81}],
    "cameras": [], "mfi": {"certificate": True, "identity": True, "generation": 3, "error": None},
    "telemetry": {"x": list(range(500))}, "update": {}, "cluster": {}, "dab": {},
    "config": {"k%d" % i: "v" * 40 for i in range(400)},
}


def frame(obj):
    b = json.dumps(obj).encode()
    return struct.pack("<I", len(b)) + b


def serve(c):
    with c:
        buf = b""
        while len(buf) < 4 or len(buf) < 4 + struct.unpack("<I", buf[:4])[0]:
            d = c.recv(4096)
            if not d:
                return
            buf += d
        n = struct.unpack("<I", buf[:4])[0]
        hello = json.loads(buf[4:4 + n])
        if silent:
            threading.Event().wait(3)
            return
        if refuse or hello.get("type") != "hello" or hello.get("protocol") != PROTOCOL:
            c.sendall(frame({"type": "refused", "reason": "core speaks protocol %d, not %s" % (PROTOCOL, hello.get("protocol"))}))
            return
        c.sendall(frame({"type": "welcome", "protocol": PROTOCOL, "version": "0.9.3-openp2000", "rev": 1, "state": STATE}))
        with open(path + ".log", "a") as f:
            f.write(json.dumps(hello) + "\n")


try:
    os.unlink(path)
except FileNotFoundError:
    pass
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(path)
s.listen(4)
print("mock core on", path, flush=True)
while True:
    c, _ = s.accept()
    threading.Thread(target=serve, args=(c,), daemon=True).start()
