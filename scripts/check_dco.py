#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Check that every commit in a range carries a DCO sign-off by its author.

A commit passes when one of its Signed-off-by trailers names the commit's
author email (case ignored). Merge commits are skipped. See DCO and
CONTRIBUTING.md.

    python3 scripts/check_dco.py BASE HEAD     # checks BASE..HEAD
"""

from __future__ import annotations

import re
import subprocess
import sys

SIGNOFF = re.compile(r"<([^<>\s]+)>\s*$")


def commits(base: str, head: str, cwd: str | None = None) -> list[tuple[str, str, str, list[str]]]:
    """(sha, subject, author email, Signed-off-by values) of each non-merge commit."""
    fmt = "%H%x00%s%x00%ae%x00%(trailers:key=Signed-off-by,valueonly,separator=%x01)%x1e"
    out = subprocess.run(
        ["git", "log", "--no-merges", f"--format={fmt}", f"{base}..{head}"],
        cwd=cwd, check=True, capture_output=True, text=True,
    ).stdout
    result = []
    for record in out.split("\x1e"):
        record = record.strip("\n")
        if not record:
            continue
        sha, subject, email, trailers = record.split("\x00")
        signoffs = [t.strip() for t in trailers.split("\x01") if t.strip()]
        result.append((sha, subject, email, signoffs))
    return result


def signed_by_author(email: str, signoffs: list[str]) -> bool:
    for value in signoffs:
        match = SIGNOFF.search(value)
        if match and match.group(1).lower() == email.lower():
            return True
    return False


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[-1].strip(), file=sys.stderr)
        return 2
    failed = 0
    checked = commits(argv[1], argv[2])
    for sha, subject, email, signoffs in checked:
        if signed_by_author(email, signoffs):
            continue
        failed += 1
        why = "no Signed-off-by line" if not signoffs else "no Signed-off-by line with the author's email"
        print(f"{sha[:12]} {subject}: {why}")
    if failed:
        print(f"\n{failed} of {len(checked)} commits lack a DCO sign-off by their author. "
              "Sign off with `git commit -s` (or `git rebase --signoff` for commits "
              "already made); see CONTRIBUTING.md.", file=sys.stderr)
        return 1
    print(f"All {len(checked)} commits are signed off by their authors.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
