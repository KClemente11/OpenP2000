# Contributing

Reports, fixes and new work are welcome. OpenP2000 is software that people
flash onto hardware in their cars, so a few rules matter more here than
elsewhere.

## Test reports

The most useful contribution is telling us how a build behaved on your unit:
the car and head unit, the MCU version the unit reports, what you built, how
you installed it, and what worked or failed. Failures count as much as
successes. Leave out anything that identifies you or your unit (see below).

## Licence of contributions

By contributing you agree that your contribution is licensed under the terms
that apply to the part of the tree you change, as described in
[LICENSING.md](LICENSING.md) and [LICENSE](LICENSE). Only contribute work you
have the right to license this way.

Third-party code needs its licence file and an entry in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Sign off your commits (DCO)

Every commit needs a `Signed-off-by` line with your name and the email the
commit is authored with:

```text
Signed-off-by: Your Name <you@example.org>
```

With it you certify the [Developer Certificate of Origin](DCO): that you
wrote the change, or otherwise have the right to submit it under the
project's licences. `git commit -s` adds the line; `git rebase --signoff
main` adds it to commits you have already made. A pull request whose commits
are not all signed off by their authors fails the `DCO` check. Merge commits
need no sign-off.

The sign-off is public and stays in the history for good, as the DCO's point
(d) says. If you do not want your personal address there, author and sign off
with your GitHub `noreply` address.

There is no contributor licence agreement: you keep the copyright of your
work, and nobody gets the right to relicense it.

## What not to send

- **No vendor software.** No vendor binaries, firmware images, update
  packages or files copied out of them.
- **No decompiler dumps.** No decompiled listings, long symbol or string
  tables. Findings about the original system belong in `docs/vendor-system/`
  as descriptions: behaviour, protocol facts, frame layouts, short quotes.
- **No secrets.** No private keys, seeds, host keys, password hashes,
  passphrases, access codes, or captures that contain them.
- **No personal or unit identifiers.** No serial numbers, MAC addresses, full
  SSIDs, host-key fingerprints, phone names, or home directory paths.

## Say what was tested

Every claim needs its evidence and its limit. Keep these apart:

- confirmed on the car (say which unit and car, and what was observed),
- built but not confirmed on the car,
- simulator or offline only.

Do not turn an unknown into a feature by leaving its qualification out. Do
not write that OpenP2000 is certified by anyone.

## Before you open a pull request

```sh
python3 -m unittest discover -s tests -q
python3 scripts/check_dco.py origin/main HEAD
```

The operating system parts have shell test suites next to the code, for
example `kernel-boot/k612/install/nand-test.sh`, `autostart-test.sh`,
`ssh-access-test.sh`, `kernel-boot/k612/rootfs/test-webui-outside.sh`,
`kernel-boot/k612/ota/ota-host-test.sh` and
`kernel-boot/k612/nand/write-path-test.sh`. Most run inside the project's
Docker images (`kernel-boot/k419/Dockerfile` for the build and most tests,
`docker_build/Dockerfile.emulation` for the QEMU tests). Run the ones that cover what you
changed, and say which you ran and which you could not.

Some scripts run outside the root image, where the only userland is the
initramfs BusyBox (`kernel-boot/k612/initramfs/busybox-applets.txt` lists its
commands: no `nice`, `nohup`, `flock`, `pkill` or `pgrep`). A test with a
full userland does not show a missing command there. Test such a script
under that BusyBox, as `test-webui-outside.sh` and `ssh-access-test.sh` do.

Never weaken a build check to get an image out. The size limits, geometry
checks and write guards are what keep an image from bricking a unit.
