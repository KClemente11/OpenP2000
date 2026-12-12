#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Print the CHANGELOG.md section of one version (the release notes).

    python3 release/changelog-section.py X.Y.Z|Unreleased [BASE_URL]

With BASE_URL (for example https://github.com/OWNER/REPO/blob/v1.2.3), links
relative to the repository root, such as [x](docs/INSTALL.md), become
BASE_URL/docs/INSTALL.md: on a release page a relative link does not resolve.
"""
import pathlib
import re
import sys

text = (pathlib.Path(__file__).resolve().parent.parent / "CHANGELOG.md").read_text()
if len(sys.argv) not in (2, 3):
    sys.exit(__doc__.strip())
want = re.escape(sys.argv[1])
m = re.search(rf"^## {want}(?: \([0-9-]+\))?\n(.*?)(?=^## |\Z)", text, re.S | re.M)
if not m:
    sys.exit(f"changelog-section: no section for {sys.argv[1]} in CHANGELOG.md")
section = m.group(1).strip()
if len(sys.argv) == 3:
    base = sys.argv[2].rstrip("/")
    section = re.sub(r"\]\((?!(?:[a-z][a-z0-9+.-]*:|#|/))([^)\s]+)\)",
                     lambda l: f"]({base}/{l.group(1)})", section)
print(section)
