# OpenMMI rename (MrLIVI / OpenNBT -> OpenMMI)

> Naming note (2026-12-08): OpenMMI was renamed again, to OpenP2000 (`openmmi` -> `openp2000`,
> `mrlivi-ui` -> `openp2000-ui`); this record keeps the old names
> because they are its subject. The project is now OpenP2000.

Checkout: `.local/mrlivi`, branch `codex/mrlivi-p2000`, HEAD f13514f1. Changes left uncommitted (git mv for renames).

## Boundary
Last upstream commit: `e7b20b81` (JackHuang021, "feat(i18n): add Simplified Chinese (#395)").
Fork commits start at `bb5f07fa` (gozmanyoni, "Make the tested Pi CarPlay foundation available for BMW development") through
`f13514f1`. `git diff --stat e7b20b81..HEAD` = 141 files; only fork-introduced names were touched.

## Renamed files (old -> new, all via git mv)
- native/crates/mrlivi-ark-video/ -> native/crates/openmmi-ark-video/ (package, lib `openmmi_ark_video`)
- .../src/bin/mrlivi-h264.rs -> .../src/bin/openmmi-h264.rs (bin `mrlivi-h264` -> `openmmi-h264`)
- native/crates/livi-ui/examples/mrlivi_simulator.{rs,md} -> openmmi_simulator.{rs,md}
- native/crates/livi-ui/examples/opennbt_preview.rs -> openmmi_preview.rs
- docs/MRLIVI.md -> docs/OPENMMI.md; docs/OPENNBT_DESIGN.md -> OPENMMI_DESIGN.md; docs/OPENNBT_MAP_PREVIEW.md -> OPENMMI_MAP_PREVIEW.md
- docs/evidence/mrlivi.json -> docs/evidence/openmmi.json
- docs/media/opennbt-{home-swipe.gif,home.png,home2.png,media.png,settings.png} -> openmmi-*

## Renamed identifiers / strings (old -> new)
- Cargo: package `mrlivi-ark-video` -> `openmmi-ark-video`; bin `mrlivi-h264` -> `openmmi-h264`; Cargo.lock regenerated offline in the container (entry renamed and re-sorted, nothing else changed). Workspace members use a glob, so no member list edit.
- Rust: `mrlivi_ark_video::` -> `openmmi_ark_video::`; `CARGO_BIN_EXE_mrlivi-h264`; `mod opennbt_tests` -> `openmmi_tests` (livi-ui/src/main.rs); SPDX "MrLIVI/OpenNBT contributors" -> "OpenMMI contributors" (fork-added files only).
- Product name shown to users: app.slint `product-name` "OpenNBT" -> "OpenMMI"; secondary.rs Screen::Main title; home.slint "Configure your OpenMMI"; simulator `ui.set_product_name/set_app` and JSON marker `"product":"OpenMMI"`; simulator mock state `carPlayName/androidAutoName` "OpenMMI"; Config default `oem_name` "OpenNBT" -> "OpenMMI" (livi-core-proto config.rs); updater `USER_AGENT` "OpenNBT-updater" -> "OpenMMI-updater"; Cargo.toml workspace description; Linux metainfo name/description; xtask package_linux (.desktop Name) and package_mac (bundle name, display name, usage strings).
- p2000 artifacts: `mrlivi-ui-armv7` -> `openmmi-ui-armv7`, `mrlivi-h264-armv7` -> `openmmi-h264-armv7`, `mrlivi-activate-virtual-fb` -> `openmmi-activate-virtual-fb`; example bin `mrlivi_simulator` -> `openmmi_simulator`.
- Env vars: `MRLIVI_SOURCE`, `MRLIVI_P2000_REPO`, `MRLIVI_BUILD`, `MRLIVI_VENDOR_ROOT`, `MRLIVI_LINK_DIR` -> `OPENMMI_*` (build.sh, simulator.py, vendor-linker.sh, docs). No fallback to the old names (they are tooling env vars, not persisted).
- Markers: `MRLIVI_VIRTUAL_FRAMEBUFFER_ACTIVATED`, `MRLIVI_VENDOR_INIT_COMPLETED`, `MRLIVI_ARM32_CP_AA_INGRESS_PASS`, `MRLIVI_NO_ASIC_CORRECTLY_REJECTED`, `MRLIVI_ARM_EXECUTABLE_STARTING`, `MRLIVI_APPLICATION_EXITED`, `MRLIVI_UNEXPECTED_HARDWARE_SUCCESS` -> `OPENMMI_*`; simulator HTML title/headings, in-VM paths `/emulation/mrlivi*`, `/tmp/mrlivi*`, virtio port `mrlivi.input`, container name prefix, `/tmp/openmmi-ui`, `openmmi-fb-*.bin`, vendor link dir `/target/openmmi-vendor-link`, ffmpeg replay text.
- Docs/READMEs: README.md (intro reworded, see below), AGENTS.md, docs/BMW_CIC_PROJECT.md, OPENMMI*.md, P2000_SIMULATOR.md, VIDEO.md, evidence/video-pipeline.json, platform/p2000/README.md, ui/assets/README.md, three id6-*.svg "Original OpenMMI artwork" comments.
- docs/SESSION_HANDOFF.md: only 4 section headings, the links to renamed docs/media/example files. Body kept as historical.
- docs/evidence/openmmi.json: file renamed; content kept verbatim as dated evidence; added one top-level key `naming_note` saying it was recorded under the old name.

## README framing
Top section now reads: OpenMMI is LIVI (software with the CarPlay and Android Auto stacks, by Lasse Heitgres and the LIVI authors, linked) combined with OpenMMI's own design and platform support for the P2000 MMI. The second (former "OpenNBT") section heading is now "OpenMMI interface for the BMW E90 (Pi 5 baseline)". Existing "Based on LIVI by Lasse Heitgres" lines and the License section were kept.

## Deliberately NOT renamed
- Path literals of this checkout and its build cache: `.local/mrlivi`, `.local/mrlivi-build` (build.sh default cache, docs), `validation/mrlivi` (ignored output dir in the parent repo), branch `codex/mrlivi-p2000` (AGENTS.md, P2000_SIMULATOR.md). Note the build artifacts therefore still land under `.local/mrlivi-build/artifacts/` (new names inside).
- Docker image tags/toolchain: `mrlivi-builder:0.1`, base image `opennbt-ui-verify:local` (Dockerfile FROM, docs).
- Everything upstream: `livi-*`/`iap2-*` crates, "LIVI", `LIVI/config.json`, D-Bus names, `livid`, upstream docs/i18n/assets; the metainfo/Cargo URLs `github.com/gozmanyoni/LIVI` (not a MrLIVI/OpenNBT name; the owner may want a repo rename later).
- LICENSE, CREDITS.md, CLA.md, CONTRIBUTING.md untouched; NOTICE existing text untouched.
- Stale old-name artifacts in `.local/mrlivi-build/artifacts/` (mrlivi-ui-armv7 etc.) were left in place (outside the checkout).

## Persisted values / aliases
No config key, theme id or persisted identifier introduced by the fork carried the old names, so no alias was added.
One case for the owner: `oem_name` default (phone-facing UI label) changed "OpenNBT" -> "OpenMMI". It is a free-text label, and a unit that was installed fresh under the old default has "OpenNBT" saved in `LIVI/config.json` and will keep showing it until edited (docs already state saved labels are preserved). I did not add a read-time mapping because it would also overwrite a deliberate custom label; say if you want a one-line alias anyway.

## NOTICE text appended (existing text untouched)
```
OpenMMI

OpenMMI is a derivative of LIVI (https://github.com/f-io/LIVI): LIVI, including
its CarPlay and Android Auto stacks, is the work of Lasse Heitgres and the LIVI
authors. OpenMMI adds its own design and platform support for the P2000 MMI.
OpenMMI's additions are licensed under the same GNU General Public License v3.0
or later as LIVI.
```
CREDITS.md was not changed (the NOTICE statement is the one the README License section points to). No trademark claim made.

## Verification
Baseline on clean tree (before edits): `build.sh tests` pass, `ui` built (old `mrlivi-ui-armv7` sha256 53647d89...), `video` built (old `mrlivi-h264-armv7` sha256 5b0f7fba...).
After:
1. `sh platform/p2000/build.sh tests`: pass (ark-video 19 unit + 3 cli, simulator example 2). `ui`: pass. `video`: pass. Python `platform/p2000/tests`: 4 OK.
   - `.local/mrlivi-build/artifacts/openmmi-ui-armv7` (17305244 bytes) sha256 `fc2c8295fe4d001185657c532cf78bd2d681505ddeea7f30e3e245445c29969b`
   - `openmmi-h264-armv7` sha256 `0c0938509430801fd28433b3faa58e8e5b4beac848975332d84482ecf012ab18`
   - `openmmi-activate-virtual-fb` sha256 `a4e030ad819c328f5b87ca19852b94dfbfedbbb4f6ed4c8dea1694bce47a3868`
2. `cargo test --offline -p livi-cp -p livi-core -p livi-aa-stack -p livi-core-proto -p livi-ui-model`: 173 / 328 / 41 / 64 / 90 pass, 0 failed. `-p livi-core --features p2000`: 326 pass.
   Also `cargo check` of `openmmi_preview` example (no-default-features) and `xtask`: OK.
3. Host example `--width 1280 --height 480 --check`: prints `{"check":"pass","ok":true,...}`; state JSON `"product":"OpenMMI"`; home.png viewed, the header reads "OpenMMI".
4. Remaining `git grep -n -i -E "mrlivi|opennbt"` hits (all justified):
   - AGENTS.md:3, docs/P2000_SIMULATOR.md:13: branch `codex/mrlivi-p2000`.
   - docs/P2000_SIMULATOR.md:13,21,22,71 and platform/p2000/README.md:5,19,74, platform/p2000/build.sh:7: `.local/mrlivi` and `.local/mrlivi-build` path literals.
   - docs/P2000_SIMULATOR.md:24,72, platform/p2000/README.md:6: `validation/mrlivi` path.
   - build.sh:23,31,36, README.md:15 (platform/p2000), docs/P2000_SIMULATOR.md:60: image tag `mrlivi-builder:0.1`.
   - platform/p2000/Dockerfile:1, platform/p2000/README.md:18, docs/OPENMMI_DESIGN.md:123, docs/P2000_SIMULATOR.md:61: base image tag `opennbt-ui-verify:local`.
   - docs/SESSION_HANDOFF.md (about 30 lines): dated historical record: old branch `codex/opennbt-id6`, `.cache/`, `dist/`, `.omx/` paths, Pi path `/opt/LIVI/.opennbt-backups/...`, image tag, old product name in prose.
   - docs/evidence/openmmi.json (about 35 lines): dated observed evidence (old paths, artifact names, markers, `validation/mrlivi`, branch); has `naming_note`.
5. `git status --short`: 52 changed paths: 5 renamed unchanged (media), 15 renamed and modified, 32 modified (incl. NOTICE), 0 added/untracked, 0 deleted.
