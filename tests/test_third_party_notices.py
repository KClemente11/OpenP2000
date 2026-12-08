# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""The licence files say what the build scripts really use, and stay that way."""
import json
import re
import subprocess
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
K612 = REPO / "kernel-boot/k612"

SOURCE_SUFFIXES = {".c", ".h", ".cc", ".S", ".py", ".sh", ".dts", ".dtsi", ".js", ".mjs", ".html", ".css", ".rs", ".java"}
SOURCE_NAMES = {"Makefile", "Kbuild", "Kconfig"}
# Not the project's files, or generated data: no project header.
NO_HEADER = ("kernel-boot/k612/ota/monocypher/",)
NO_COPYRIGHT = {"kernel-boot/k612/src/revcam/rn6752-tables.h"}


def read(path):
    return (REPO / path).read_text(encoding="utf-8")


class ThirdPartyNoticesTests(unittest.TestCase):
    def setUp(self):
        self.notices = read("THIRD-PARTY-NOTICES.md")

    def test_versions_match_the_pinned_build_inputs(self):
        dropbear = read("ssh/build-dropbear.sh")
        kernel = read("kernel-boot/k612/build.sh")
        ffmpeg = read("kernel-boot/k612/rootfs/ffmpeg-slim/build.sh")
        aec = json.loads(read("audio/aec3-spa/source.json"))
        pins = {
            "Dropbear": re.search(r"dropbear_version=(\S+)", dropbear).group(1),
            "musl": re.search(r"musl-([0-9.]+)\.tar\.gz", dropbear).group(1),
            "Monocypher": re.search(r"# Monocypher ([0-9.]+)", read("kernel-boot/k612/ota/monocypher/README.md")).group(1),
            "Linux": re.search(r"^VERSION=(\S+)", kernel, re.M).group(1),
            "linux-firmware": re.search(r"\?h=(\d{8})", kernel).group(1),
            "wireless-regdb": re.search(r"wireless-regdb-([0-9.]+)\.tar", kernel).group(1),
            "FFmpeg": re.search(r"^FFMPEG_VER=(\S+)", ffmpeg, re.M).group(1),
            "gst-libav": re.search(r"^GSTLIBAV_VER=(\S+)", ffmpeg, re.M).group(1),
            "webrtc-audio-processing": re.search(r"webrtc-audio-processing-([0-9.]+)$", aec["webrtc"]["root"]).group(1),
            "Abseil": re.search(r"abseil-cpp-([0-9.]+)$", aec["abseil"]["root"]).group(1),
        }
        source = read("SOURCE.md")
        for name, version in pins.items():
            self.assertIn(version, self.notices, f"{name} {version} is not named in the notices")
            self.assertIn(version, source, f"{name} {version} is not named in SOURCE.md")

    def test_limcet_commit_is_the_one_the_build_uses(self):
        commit = re.search(r"^COMMIT=([0-9a-f]{40})", read("kernel-boot/k419/build.sh"), re.M).group(1)
        self.assertIn(commit[:12], self.notices)
        self.assertIn(commit, read("kernel-boot/PROVENANCE.md"))
        self.assertIn(commit, read("SOURCE.md"))

    def test_vendored_licence_texts_are_reproduced_in_full(self):
        text = read("kernel-boot/k612/ota/monocypher/LICENCE.md").rstrip("\n")
        self.assertIn(text, self.notices)

    def test_every_component_the_project_builds_has_its_notice(self):
        for heading in ("### hostapd", "### Dropbear", "### musl", "### webrtc-audio-processing", "### Monocypher",
                        "## LIVI", "## Roboto"):
            self.assertIn(heading + "\n", self.notices)
        self.assertIn("Based on LIVI by Lasse Heitgres (https://github.com/f-io/LIVI)", self.notices)

    def test_every_debian_package_the_root_build_asks_for_is_named(self):
        build = read("kernel-boot/k612/rootfs/build.sh")
        packages = re.search(r'^PKGS="(.*?)"', build, re.M | re.S).group(1).split()
        self.assertGreater(len(packages), 20)
        for package in packages:
            short = package.replace("gstreamer1.0", "")
            self.assertTrue(package in self.notices or f"`{short}`" in self.notices, f"{package} is not named in the notices")

    def test_the_root_build_keeps_the_debian_copyright_files(self):
        build = read("kernel-boot/k612/rootfs/build.sh")
        self.assertNotRegex(build, r"rm -rf[^\n]*/usr/share/doc")
        self.assertIn("find /usr/share/doc -mindepth 2 ! -type d ! -name copyright -delete", build)
        self.assertIn("/usr/share/doc/openp2000/debian-packages.txt", build)
        for name in ("THIRD-PARTY-NOTICES.md", "SOURCE.md", "LICENSING.md"):
            self.assertIn(name, build)
        # the NAND trim must not take them out again
        trim = read("kernel-boot/k612/rootfs-nand/trim-nand.list")
        for line in trim.splitlines():
            if line.startswith(("rm ", "rm-scripts ")):
                self.assertNotRegex(line, r"usr/share/(doc|common-licenses)(/|\s|$)", line)

    def test_no_permission_to_combine_with_vendor_firmware_is_left(self):
        licensing = read("LICENSING.md")
        self.assertNotIn("grant you additional permission", licensing)
        self.assertIn("GPL-3.0-or-later", licensing)
        self.assertIn("GPL-2.0-only", licensing)
        self.assertTrue((REPO / "LICENSE").read_text().lstrip().startswith("GNU GENERAL PUBLIC LICENSE"))


class LicenceHeaderTests(unittest.TestCase):
    def tracked(self):
        try:
            out = subprocess.run(["git", "-C", str(REPO), "ls-files"], capture_output=True, text=True, check=True).stdout
        except (OSError, subprocess.CalledProcessError):
            self.skipTest("not a Git checkout")
        return [f for f in out.splitlines() if (REPO / f).is_file()]

    def is_source(self, path, text):
        p = Path(path)
        return (p.suffix in SOURCE_SUFFIXES or p.name in SOURCE_NAMES or p.name.startswith("Dockerfile")
                or text.startswith("#!"))

    def test_every_source_file_states_its_licence_and_copyright(self):
        missing = []
        for path in self.tracked():
            if path.startswith(NO_HEADER):
                continue
            try:
                text = (REPO / path).read_text(encoding="utf-8")
            except UnicodeDecodeError:
                continue
            if not self.is_source(path, text):
                continue
            head = text[:6000]
            if "SPDX-License-Identifier: " not in head:
                missing.append(path + " (no SPDX line)")
            elif path not in NO_COPYRIGHT and not re.search(r"Copyright|Ported to Linux|ported to Linux|for OpenP2000 by", head):
                missing.append(path + " (no copyright line)")
        self.assertEqual(missing, [])

    def test_ports_keep_the_original_notices(self):
        originals = {
            "src/timer-arkmicro.c": "Copyright 2018-2019 Arkmicro, Inc.",
            "src/musb_ark.c": "Copyright (C) 2012, by Texas Instruments",
            "modules/hx170dec.c": "Copyright (C) 2009  Hantro Products Oy.",
            "modules/memalloc.c": "Copyright (C) 2009  Hantro Products Oy.",
            "src/sound-arkmicro/ark1668_i2s.c": "Jack Tang <jacktang@astri.org>",
            "src/gpio-arkmicro.c": "Licensed under GPLv2 or later.",
            "src/mach-arkmicro/ark1668.c": "Licensed under GPLv2 or later.",
            "src/ark-restart/ark-restart.c": "Licensed under GPLv2 or later.",
            "src/sound-arkmicro/ark1668-sdadc-codec.c": 'MODULE_AUTHOR("Sim")',
            "src/sound-arkmicro/ark1668-sddac-codec.c": 'MODULE_AUTHOR("Sim")',
            "nand/ark_nand_ro.c": 'MODULE_AUTHOR("Sim")',
        }
        provenance = read("kernel-boot/PROVENANCE.md")
        for path, notice in originals.items():
            head = (K612 / path).read_text(encoding="utf-8")[:9000]
            self.assertIn(notice, head, path)
            self.assertIn("by Yoni Gozman, 2026", head, path)
            self.assertIn(path, provenance)


if __name__ == "__main__":
    unittest.main()
