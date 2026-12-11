#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Bump the OpenP2000 version.

    python3 release/bump-version.py patch|minor|major|X.Y.Z [--date YYYY-MM-DD]

Writes VERSION and turns the "## Unreleased" section of CHANGELOG.md into
"## X.Y.Z (date)", leaving a fresh empty "## Unreleased" above it. Refuses
when the Unreleased section is empty or the version would not go up. Commit
the two files and push to main: CI then publishes release vX.Y.Z.
"""
import datetime
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
VERSION = ROOT / "VERSION"
CHANGELOG = ROOT / "CHANGELOG.md"
SEMVER = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")
EMPTY = "Nothing yet."


def parse(v):
    m = SEMVER.match(v)
    if not m:
        sys.exit(f"bump-version: not a version X.Y.Z: {v!r}")
    return tuple(int(x) for x in m.groups())


def main(argv):
    args = [a for a in argv if not a.startswith("--date")]
    date = datetime.date.today().isoformat()
    for a in argv:
        if a.startswith("--date="):
            date = a.split("=", 1)[1]
    if len(args) != 1:
        sys.exit(__doc__.strip())
    old = parse(VERSION.read_text().strip())
    kind = args[0]
    if kind == "major":
        new = (old[0] + 1, 0, 0)
    elif kind == "minor":
        new = (old[0], old[1] + 1, 0)
    elif kind == "patch":
        new = (old[0], old[1], old[2] + 1)
    else:
        new = parse(kind)
    if new <= old:
        sys.exit(f"bump-version: {'.'.join(map(str, new))} is not above {'.'.join(map(str, old))}")
    newv = ".".join(map(str, new))
    text = CHANGELOG.read_text()
    m = re.search(r"^## Unreleased\n(.*?)(?=^## )", text, re.S | re.M)
    if not m:
        sys.exit("bump-version: CHANGELOG.md has no '## Unreleased' section followed by a release")
    body = m.group(1).strip()
    if not body or body == EMPTY:
        sys.exit("bump-version: the Unreleased section of CHANGELOG.md is empty; write what changed first")
    text = text[: m.start()] + f"## Unreleased\n\n{EMPTY}\n\n## {newv} ({date})\n\n{body}\n\n" + text[m.end():]
    CHANGELOG.write_text(text)
    VERSION.write_text(newv + "\n")
    print(f"OpenP2000 {'.'.join(map(str, old))} -> {newv}: VERSION and CHANGELOG.md updated; commit and push to main to release v{newv}")


if __name__ == "__main__":
    main(sys.argv[1:])
