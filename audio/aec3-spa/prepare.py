# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Prepare hash-pinned, local upstream inputs. Never downloads during a build."""
import hashlib
import json
from pathlib import Path
import shutil
import tarfile
import zipfile

HERE = Path(__file__).resolve().parent


def prepare(directory=HERE / "build"):
    pins = json.loads((HERE / "source.json").read_text())
    # Check every input before replacing any extracted tree.
    for pin in pins.values():
        if hashlib.sha256((directory / pin["archive"]).read_bytes()).hexdigest() != pin["sha256"]:
            raise ValueError("AEC3 source hash mismatch: " + pin["archive"])
    root = directory / pins["webrtc"]["root"]
    for name in ("webrtc", "abseil"):
        pin = pins[name]
        target = directory if name == "webrtc" else root / "subprojects"
        destination = target / pin["root"]
        with tarfile.open(directory / pin["archive"]) as archive:
            for member in archive.getmembers():
                path = Path(member.name)
                if (path.is_absolute() or ".." in path.parts or not path.parts
                        or path.parts[0] != pin["root"]
                        or not (member.isdir() or member.isfile())):
                    raise ValueError("Unsafe source archive member: " + member.name)
            if destination.exists():
                shutil.rmtree(destination)
            archive.extractall(target, filter="data")
    with zipfile.ZipFile(directory / pins["abseil_meson"]["archive"]) as archive:
        for member in archive.infolist():
            path = Path(member.filename)
            if (path.is_absolute() or ".." in path.parts or not path.parts
                    or path.parts[0] != pins["abseil"]["root"]
                    or (member.external_attr >> 16) & 0o170000 == 0o120000):
                raise ValueError("Unsafe Meson patch member: " + member.filename)
        archive.extractall(root / "subprojects")
    return root


if __name__ == "__main__":
    print(prepare())
