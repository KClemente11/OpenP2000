#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Yoni Gozman
"""Write a mock unit tree (the files openp2000-webui reads) into DIR.
Values are invented but shaped like the unit's (6.12 kernel, ~174 MiB RAM,
UBI p2000-state, MCU listener log). usage: mktree.py DIR"""
import os
import sys

d = sys.argv[1]


def w(path, text, mode=0o644):
    p = os.path.join(d, path.lstrip("/"))
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w") as f:
        f.write(text)
    os.chmod(p, mode)


def mkdir(path):
    os.makedirs(os.path.join(d, path.lstrip("/")), exist_ok=True)


w("/proc/uptime", "4321.56 3900.12\n")
w("/proc/loadavg", "0.62 0.48 0.40 2/71 1234\n")
w("/proc/stat", "cpu  52000 120 9000 300000 400 0 800 0 0 0\ncpu0 52000 120 9000 300000 400 0 800 0 0 0\n")
w("/proc/version", "Linux version 6.12.21-p2000 (builder@k612) (gcc 12) #1 PREEMPT Sat Dec 6 12:00:00 UTC 2026\n")
w("/proc/meminfo", "MemTotal:         178304 kB\nMemFree:           31220 kB\nMemAvailable:      88412 kB\n"
  "Buffers:               0 kB\nCached:            61200 kB\nShmem:             14100 kB\nSwapTotal:             0 kB\n")
w("/proc/mounts", "/dev/root / rootfs rw 0 0\n/dev/ubiblock0_0 /newroot squashfs ro,relatime 0 0\n"
  "ubi1:p2000-state /r/state ubifs rw,sync,relatime 0 0\ntmpfs /tmp tmpfs rw 0 0\ntmpfs /run tmpfs rw 0 0\n")
w("/proc/net/arp", "IP address       HW type     Flags       HW address            Mask     Device\n"
  "192.168.43.20    0x1         0x2         a4:83:e7:12:34:56     *        wlan0\n"
  "192.168.43.21    0x1         0x2         3c:22:fb:ab:cd:ef     *        wlan0\n"
  "192.168.43.22    0x1         0x0         00:00:00:00:00:00     *        wlan0\n")
procs = [(1, "init", 120), (212, "dropbear", 180), (230, "hostapd", 610), (301, "openp2000-ui", 9200),
         (402, "livi-core", 21500), (410, "livi-gst-host", 17800), (415, "pipewire", 3100),
         (416, "wireplumber", 6100), (420, "bluetoothd", 1400), (430, "avahi-daemon", 700), (2, "kthreadd", 0)]
for pid, comm, rss_kib in procs:
    w(f"/proc/{pid}/stat", f"{pid} ({comm}) S 1 {pid} {pid} 0 -1 4194560 100 0 0 0 {pid * 3} {pid} 0 0 20 0 1 0 100 "
      f"{rss_kib * 1024 * 4} {rss_kib * 1024 // os.sysconf('SC_PAGE_SIZE')} 4294967295 0 0 0 0 0 0 0 0 0 0 0 0 17 0 0 0 0 0 0\n")
mkdir("/sys/class/thermal")
w("/sys/class/ubi/ubi0/mtd_num", "6\n")
w("/sys/class/ubi/ubi0/total_eraseblocks", "180\n")
w("/sys/class/ubi/ubi0/avail_eraseblocks", "0\n")
w("/sys/class/ubi/ubi0/bad_peb_count", "1\n")
w("/sys/class/ubi/ubi0/reserved_for_bad", "19\n")
w("/sys/class/ubi/ubi0/max_ec", "3\n")
w("/sys/class/ubi/ubi0/eraseblock_size", "131072\n")
w("/sys/class/ubi/ubi0_0/name", "openp2000-root\n")
w("/sys/class/ubi/ubi0_0/data_bytes", "19660800\n")
w("/sys/class/ubi/ubi0_0/corrupted", "0\n")
w("/sys/class/ubi/ubi1/mtd_num", "12\n")
w("/sys/class/ubi/ubi1/total_eraseblocks", "25\n")
w("/sys/class/ubi/ubi1/avail_eraseblocks", "0\n")
w("/sys/class/ubi/ubi1/bad_peb_count", "0\n")
w("/sys/class/ubi/ubi1/reserved_for_bad", "2\n")
w("/sys/class/ubi/ubi1/max_ec", "41\n")
w("/sys/class/ubi/ubi1/eraseblock_size", "131072\n")
w("/sys/class/ubi/ubi1_0/name", "p2000-state\n")
w("/sys/class/ubi/ubi1_0/data_bytes", "2396160\n")
w("/sys/class/ubi/ubi1_0/corrupted", "0\n")
mkdir("/sys/class/bluetooth/hci0")
mkdir("/sys/class/bluetooth/hci0:11")
mkdir("/r/state/root")
mkdir("/tmp/openp2000-ui")
mkdir("/newroot/etc")
mkdir("/newroot/tmp")
w("/etc/p2000-kernel-id", "58b5e468c0ffee1234567890abcdef0123456789abcdef0123456789abcdef01\n")
w("/newroot/etc/p2000-root", "rootfs-nand-trim c234faf7\n")
w("/run/p2000-root.src", "NAND (ubi0:openp2000-root)\n")
w("/run/p2000-net.status", "0\n")
w("/run/p2000-autostart.status", "3.10 start 6.12.21-p2000\n3.11 root NAND (ubi0:openp2000-root)\n3.20 modules from the root image\n"
  "3.21 mcu-ready sent (enabled by /etc/openp2000/mcu-ready.enable in the root)\n3.60 lcd started\n3.90 ui started\n"
  "5.20 bt loaded\n6.80 services ok\n7.40 media loaded\n9.10 config written\n9.30 keys ok\n9.80 livi started\n9.81 done 0\n")
w("/var/log/net.log", "net: start at 2.1 s\nnet: entropy_avail 256\np2000: wlan0 up as 192.168.43.1 after 4.0 s\n"
  "p2000: access point started (same network name and passphrase as the stock system)\n"
  "wpa_passphrase=hunter2-should-never-show\np2000: SSH ready on 192.168.43.1:22 at 4.6 s\n")
w("/var/log/mcu.log", "listening on /dev/ttyS2 (receive only), GPIO 5 reverse input watched\n"
  "    0.512 rx 13/30 seq 01: 4e 42 54 33  version \"NBT3.21\"\n"
  "    1.020 rx 13/13 seq 02: 09  status acc=1 bit2=0 reverse=0 headlight=1\n"
  "   12.400 gpio5 reverse=off\n"
  "   60.000 stats bytes=18230 frames=1290 bad=0 skipped=2\n"
  "   61.020 rx 13/13 seq 7f: 0b  status acc=1 bit2=0 reverse=1 headlight=1\n")
w("/var/log/dropbear.log", "[212] Dec 07 10:00:01 Not backgrounding\n[300] Dec 07 10:02:11 Child connection from 192.168.43.20:52144\n")
w("/var/log/hostapd.log", "1765100000.1: wlan0: AP-ENABLED\n1765100100.2: wlan0: STA a4:83:e7:12:34:56 IEEE 802.11: associated\n")
w("/tmp/openp2000-ui/log", "[ui] first frame at 4.21 s\n[ui] core connected (livi-core 0.9.3-openp2000)\n")
w("/newroot/tmp/livi-core.log", "[core] listening\n[core] openp2000-ui connected\n[cp] access point up\n")
w("/dev/kmsg", "6,1,0,-;Booting Linux on physical CPU 0x0\n6,2,1520,-;Linux version 6.12.21-p2000\n"
  "4,300,4021000,-;rtw88: wlan0 ready\n")
# the Wi-Fi country (research/wifi-country-20261212.md): the initramfs's in-car table (the
# repository's own file), what the access point runs (no country chosen), no saved choice
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../install/wifi-country.tab")) as f:
    w("/lib/p2000/wifi-country.tab", f.read())
w("/run/p2000-ap.info", "country=00\nband=2.4\nchannel=6\n")
mkdir("/newroot/var/lib")
print(d)
