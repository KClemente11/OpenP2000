#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Verify pinned sources and static, hard-float ARM Dropbear build evidence."""
import argparse
import hashlib
import json
import re
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parent
BUILD = ROOT / "build"
SOURCES = {
    "dropbear-2026.94.tar.bz2": {
        "sha256": "e098034a843699200c8c977a991fff73159735bf795d5f72ef672c41a6b1ae81",
        "url": "https://matt.ucc.asn.au/dropbear/releases/dropbear-2026.94.tar.bz2",
        "checksum_reference": "https://matt.ucc.asn.au/dropbear/SHA256SUM.asc",
        "release_signing_fingerprint": "F7347EF2EE2E07A267628CA944931494F29C6773",
    },
    "musl-1.2.6.tar.gz": {
        "sha256": "d585fd3b613c66151fc3249e8ed44f77020cb5e6c1e635a616d3f9f82460512a",
        "url": "https://deb.debian.org/debian/pool/main/m/musl/musl_1.2.6.orig.tar.gz",
        "upstream": "https://musl.libc.org/releases/musl-1.2.6.tar.gz",
        "checksum_reference": "https://deb.debian.org/debian/pool/main/m/musl/musl_1.2.6-2.dsc",
        "release_signing_fingerprint": "836489290BB6B70F99FFDA0556BCDB593020450F",
    },
}


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def audit_elf(path):
    data = path.read_bytes()
    require(data[:7] == b"\x7fELF\x01\x01\x01", f"{path.name}: expected ELF32 little endian")
    fields = struct.unpack_from("<HHIIIIIHHHHHH", data, 16)
    elf_type, machine = fields[:2]
    phoff, flags, phentsize, phnum = fields[4], fields[6], fields[8], fields[9]
    require(elf_type == 2 and machine == 40, f"{path.name}: expected executable ARM")
    require(flags >> 24 == 5, f"{path.name}: expected ARM EABI5")
    require(flags & 0x400 and not flags & 0x200, f"{path.name}: expected hard-float ABI")
    require(phentsize == 32 and phnum > 0 and phoff + phnum * phentsize <= len(data),
            f"{path.name}: invalid program-header table")
    headers = [struct.unpack_from("<IIIIIIII", data, phoff + i * phentsize) for i in range(phnum)]
    types = [header[0] for header in headers]
    require(2 not in types and 3 not in types, f"{path.name}: dynamic segment or interpreter found")
    stacks = [header for header in headers if header[0] == 0x6474E551]
    require(len(stacks) == 1 and not stacks[0][6] & 1, f"{path.name}: missing or executable GNU stack")
    evidence = path.with_name(path.name + ".readelf.txt").read_text()
    for expected in ("Tag_CPU_arch: v7", "Tag_FP_arch: VFPv3-D16", "Tag_ABI_VFP_args: VFP registers"):
        require(expected in evidence, f"{path.name}: missing {expected}")
    require("NEEDED" not in evidence, f"{path.name}: unexpected shared library")
    return {"sha256": sha256(path), "size": len(data), "static": True,
            "elf_class": "ELF32", "machine": "ARM", "hard_float": True,
            "cpu": "ARMv7-A", "fpu": "VFPv3-D16", "interpreter": None,
            "shared_libraries": [], "executable_stack": False}


def verify_pty_configuration(config):
    # The upstream AC_DEFINE intentionally has an empty replacement, and
    # sshpty.c selects this implementation using defined(HAVE_OPENPTY).
    require(re.search(r"^#define HAVE_OPENPTY(?:[ \t]+(?:1|/\*\*/))?[ \t]*$", config, re.M),
            "Linux openpty support was not configured; refusing legacy BSD PTY fallback")
    require(re.search(r"^#define HAVE_PTY_H 1[ \t]*$", config, re.M),
            "Linux PTY header support was not configured")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sources-only", action="store_true")
    args = parser.parse_args()
    for name, source in SOURCES.items():
        require(sha256(BUILD / "sources" / name) == source["sha256"], f"Source checksum mismatch: {name}")
    if args.sources_only:
        print("PASS: Dropbear and musl source hashes")
        return
    local = (BUILD / "localoptions.h").read_text()
    required = {"DROPBEAR_SVR_PASSWORD_AUTH": 0, "DROPBEAR_SVR_PAM_AUTH": 0,
                "DROPBEAR_SVR_PUBKEY_AUTH": 1, "DROPBEAR_ED25519": 1,
                "DROPBEAR_DSS": 0, "DROPBEAR_RSA_SHA1": 0,
                "DROPBEAR_SHA1_HMAC": 0, "DROPBEAR_SHA1_96_HMAC": 0,
                "DROPBEAR_DH_GROUP14_SHA1": 0, "DROPBEAR_X11FWD": 0,
                "DROPBEAR_SFTPSERVER": 0}
    for macro, value in required.items():
        require(re.search(rf"^#define {macro} {value}$", local, re.M), f"Wrong option: {macro}")
    verify_pty_configuration((BUILD / "config.h").read_text())
    pty_probe = audit_elf(BUILD / "openpty-probe")
    pty_runtime = (BUILD / "openpty-runtime.txt").read_text()
    require(re.search(r"^PASS: openpty /dev/pts/[0-9]+ and terminal data transfer$", pty_runtime, re.M),
            "ARM Linux openpty runtime probe did not pass")
    binaries = {name: audit_elf(BUILD / name) for name in ("dropbear", "dropbearkey")}
    provenance = {"status": "PASS", "dropbear_version": "2026.94", "musl_version": "1.2.6",
                  "sources": SOURCES, "binaries": binaries, "configuration": required,
                  "compiler": (BUILD / "compiler-version.txt").read_text().splitlines()[0],
                  "toolchain_images": [{"id": image["Id"], "tags": image.get("RepoTags", [])}
                                       for image in json.loads((BUILD / "toolchain-images.json").read_text())],
                  "linux_pty": {"implementation": "openpty", "have_openpty": True,
                                "configure_static_linking": True, "configure_cache_override": False,
                                "runtime_probe": "openpty-runtime.txt", "runtime_passed": True,
                                "probe_binary": pty_probe},
                  "license_files": ["LICENSE.dropbear", "LICENSE.musl"],
                  "limitations": ["Static ELF audit does not prove execution on the vendor Linux 3.4 kernel.",
                                  "No SFTP server, SCP binary, credentials or device host keys are included."]}
    for filename in ("verification.json", "build-provenance.json"):
        (BUILD / filename).write_text(json.dumps(provenance, indent=2) + "\n")
    print("PASS: pinned sources, static ARMv7 hard-float binaries, public-key-only configuration")


if __name__ == "__main__":
    main()
