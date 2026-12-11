#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Print the CHANGELOG.md section of one version (the release notes).

    python3 release/changelog-section.py X.Y.Z|Unreleased
"""
import pathlib
import re
import sys

text = (pathlib.Path(__file__).resolve().parent.parent / "CHANGELOG.md").read_text()
if len(sys.argv) != 2:
    sys.exit(__doc__.strip())
want = re.escape(sys.argv[1])
m = re.search(rf"^## {want}(?: \([0-9-]+\))?\n(.*?)(?=^## |\Z)", text, re.S | re.M)
if not m:
    sys.exit(f"changelog-section: no section for {sys.argv[1]} in CHANGELOG.md")
print(m.group(1).strip())
