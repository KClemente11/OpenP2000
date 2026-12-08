# OpenP2000 rename (OpenMMI -> OpenP2000), fork side

Owner's decision: rename everything. Fork `.local/mrlivi`, branch `codex/mrlivi-p2000`, base a23523bf
(33249aa4 + ui-0018..0027). Delivered as `patches-proposed/ui-0029-rename-openmmi-to-openp2000.patch`
(after ui-0028, Call quality under Audio). Fork commit 8c4a9b2f in an agent clone; `git am` of ui-0028 + ui-0029
on a23523bf gives the same tree. Template and rules: `openmmi-rename.md` (MrLIVI -> OpenMMI). The image side
(root files, init scripts, install paths) is done separately and must use the names below.

## Mapping (fork part)

| Old | New |
| --- | --- |
| `OpenMMI` (display name) | `OpenP2000` |
| `openmmi` (lowercase id) | `openp2000` |
| `OPENMMI_*` env vars | `OPENP2000_*` (no fallback) |
| `/etc/openmmi`, `/var/lib/openmmi`, `/usr/lib/openmmi` | `/etc/openp2000`, `/var/lib/openp2000`, `/usr/lib/openp2000` |
| `/run/openmmi-webui` | `/run/openp2000-webui` |
| `openmmi-dsp`, `-services`, `-webui`, `-call-aec`, `-carplay`, `-keys` | `openp2000-*` |
| `openmmi.local` | `openp2000.local` |
| `openmmi-ui-armv7`, `openmmi-h264-armv7`, `openmmi-activate-virtual-fb` | `openp2000-*` |
| example `openmmi_simulator`, `openmmi_preview` | `openp2000_simulator`, `openp2000_preview` |
| source URL placeholder `https://github.com/gozmanyoni/OpenMMI` | `https://github.com/gozmanyoni/OpenP2000` |

`p2000-*` names (p2000-ssh, p2000-mcu-ready, /run/p2000-keys, /run/p2000-modules, /etc/p2000-root*, p2000_tx_gate)
are unchanged. Version stays 0.1.0.

## Renamed files (all rename-detected, content changes only for names)
- `native/crates/openmmi-ark-video/` -> `openp2000-ark-video/` (package, lib `openp2000_ark_video`;
  `src/bin/openmmi-h264.rs` -> `openp2000-h264.rs`, bin `openp2000-h264`)
- `native/crates/openmmi-arkfb/` -> `openp2000-arkfb/` (lib `openp2000_arkfb`; dependency of `livi-video-player`)
- `native/crates/openmmi-keys/` -> `openp2000-keys/` (bin `openp2000-keys`)
- `native/crates/livi-ui/examples/openmmi/` -> `examples/openp2000/` (`#[path]` lines updated)
- `examples/openmmi_simulator.{rs,md}` -> `openp2000_simulator.{rs,md}`; `examples/openmmi_preview.rs` -> `openp2000_preview.rs`
- `docs/OPENMMI.md`, `OPENMMI_DESIGN.md`, `OPENMMI_MAP_PREVIEW.md` -> `docs/OPENP2000*.md`
- `docs/media/openmmi-{home,home2,media,settings}.png`, `openmmi-home-swipe.gif` -> `openp2000-*` (bytes unchanged)
- `docs/evidence/openmmi.json` -> `openp2000.json` (content kept; `naming_note` now says MrLIVI, later OpenMMI, now OpenP2000)

## Renamed identifiers and strings
- Cargo: three package names; `native/Cargo.lock` changes only those three names (cargo `--offline` leaves it
  as is, i.e. it is consistent). Workspace members are a glob. `native/Cargo.toml` description.
- Rust identifiers: `Facts::openmmi_version` / `openmmi_copyright` -> `openp2000_*`; i18n key `settings.openmmi`
  -> `settings.openp2000` (fork-only key with an English fallback; no locale file had it); test names
  `about_without_an_openp2000_version_is_livis`, `openp2000_tests`; `CARGO_BIN_EXE_openp2000-h264`.
- Product name shown: header (`app.slint` product-name), home "Configure your OpenP2000", About row
  "OpenP2000", About Name "OpenP2000 - BMW CIC infotainment", About copyright "© 2026 Yoni Gozman (OpenP2000)"
  (holder unchanged, the bracketed project name follows the rename), `oem_name` default (livi-core-proto
  config.rs), updater user agent `OpenP2000-updater`, secondary.rs title, simulator `"product":"OpenP2000"`,
  metainfo name/description, xtask Linux .desktop Name and mac bundle/display names and usage strings,
  `theme.slint`/`reverse.slint` comments, three id6 SVG artwork comments.
- Settings pages (livi-ui-model): call_audio.rs, car_setting.rs, dsp_eq.rs, web_setting.rs, ssh_access.rs,
  sysinfo.rs, profile.rs, view.rs, custom/system.rs, schemas/{audio,system}.rs, node.rs: paths, tool names,
  env vars, comments, file headers written (`# Call quality, written by the OpenP2000 settings page.` /
  `Read by openp2000-call-aec`; `# OpenP2000 equalizer ...`; these are comments, readers ignore them).
- Wi-Fi network fixture `OpenMMI-CIC` -> `OpenP2000-CIC` (tests only; the shown SSID is whatever hostapd.conf says).
- Build/tooling: `platform/p2000/build.sh` (env vars, `openp2000_version`/`openp2000_source_url`, artifact
  names, `/artifacts/openp2000-app`), `simulator.py` (markers `OPENP2000_*`, in-VM `/emulation/openp2000*`,
  `/tmp/openp2000*`, virtio port `openp2000.input`, container prefix), `vendor-linker.sh`
  (`/target/openp2000-vendor-link`), `verify_video.py`, `activate_virtual_fb.c` marker,
  `tests/test_tools.py`, `examples/p2000-art/prescale.py`.
- Docs: README.md (title, framing, links, licence lines; LIVI credit and "Based on LIVI by Lasse Heitgres" kept),
  AGENTS.md, NOTICE (only the fork's appended block: "OpenP2000 is a derivative of LIVI ...", "OpenP2000
  additions Copyright (C) 2026 Yoni Gozman", source placeholder), docs/BMW_CIC_PROJECT.md, OPENP2000*.md,
  P2000_SIMULATOR.md, VIDEO.md, evidence/video-pipeline.json, platform/p2000/README.md, ui/assets/README.md.
- docs/SESSION_HANDOFF.md (dated record): 4 headings and the links/file names of renamed files; a naming note
  added under the title. Body otherwise as written (still says OpenNBT where it did).

## Deliberately not renamed
- Upstream LIVI: `livi-*`/`iap2-*` crates, `LIVI`, `LIVI/config.json`, D-Bus names, `livid`, LICENSE, CREDITS.md,
  CLA.md, CONTRIBUTING.md, LIVI's NOTICE text, "Based on LIVI by Lasse Heitgres", copyright holders,
  `github.com/gozmanyoni/LIVI` URLs (repo of the fork, not a product name).
- Checkout/build paths and images: `.local/mrlivi`, `.local/mrlivi-build`, `validation/mrlivi`, branch
  `codex/mrlivi-p2000`, `mrlivi-builder:0.1`, `opennbt-ui-verify:local`.
- `p2000-*` names (above).
- Remaining `git grep -i openmmi` hits, both intended: the SESSION_HANDOFF.md naming note and the
  evidence `naming_note`.

## Persisted values
- No fallback for the old env vars, paths or tool names (owner's rule). A unit updated in place keeps its
  saved files under `/var/lib/openmmi/` (call-audio.conf, car-settings.conf, dsp-eq.conf, webui.conf,
  developer.enable); the new UI reads `/var/lib/openp2000/`. The image side has to move or re-create that state
  (or the settings start from the image's defaults once).
- `oem_name` default is a free-text label saved in `LIVI/config.json`; a unit installed with the old default keeps
  showing "OpenMMI" there until edited (same situation as the OpenNBT -> OpenMMI rename; no read-time alias added).

## What the image side must match (names the UI uses)

| Use | Value |
| --- | --- |
| UI artifact built by `platform/p2000/build.sh ui` | `.local/mrlivi-build/artifacts/openp2000-ui-armv7` |
| UI install path on the unit | not defined in the fork: the parent repo copies the artifact; owner's target `/opt/openp2000/openp2000-ui` |
| Other artifacts | `openp2000-h264-armv7`, `openp2000-activate-virtual-fb`, `artifacts/openp2000-app/` (livi-core, livi-helperd, livi-gst-host: names unchanged), bin `openp2000-keys` |
| Profile / developer | `OPENP2000_PROFILE` (p2000/full), `OPENP2000_DEVELOPER=1`, `/etc/openp2000/developer.enable`, `/var/lib/openp2000/developer.enable` |
| Car settings | `/var/lib/openp2000/car-settings.conf`, `/etc/openp2000/car-settings.conf`, `OPENP2000_CAR_SETTINGS_FILE`, `OPENP2000_CAR_SETTINGS_DEFAULT`, `OPENP2000_MCU_READY` (tool stays `/run/p2000-modules/bin/p2000-mcu-ready`) |
| Call quality | `/var/lib/openp2000/call-audio.conf`, `/etc/openp2000/call-audio.conf`, `OPENP2000_CALL_AUDIO_FILE`, `OPENP2000_CALL_AUDIO_DEFAULT`; helper `openp2000-call-aec` |
| Equalizer | `/run/p2000-modules/bin/openp2000-dsp`, `/var/lib/openp2000/dsp-eq.conf`, `/etc/openp2000/dsp-eq.enable`, `OPENP2000_DSP_TOOL`, `OPENP2000_DSP_FILE`, `OPENP2000_DSP_ENABLE`, `OPENP2000_DSP_DEBOUNCE_MS` |
| Web interface | `/newroot/usr/local/sbin/openp2000-services`, `/newroot/usr/lib/openp2000/openp2000-webui`, `/newroot/var/lib/openp2000/webui.conf`, `/run/openp2000-webui/pair-code`, `http://openp2000.local`; `OPENP2000_WEBUI_CTL`, `_BIN`, `_FILE`, `_PAIR` |
| SSH access | `/bin/p2000-ssh` (unchanged), `OPENP2000_SSH_HELPER` |
| About / sysinfo | `OPENP2000_INFO_ROOT`; `/etc/p2000-kernel-id`, `/etc/p2000-root`, `/etc/p2000-root-nand` (unchanged) |
| Startup trace | `OPENP2000_STARTUP_TRACE` |
| Build-time (build.sh) | `OPENP2000_VERSION`, `OPENP2000_BUILD_SHA`, `OPENP2000_BUILD_DATE`, `OPENP2000_SOURCE_URL`, `OPENP2000_SOURCE`, `OPENP2000_P2000_REPO`, `OPENP2000_BUILD`, `OPENP2000_STICK_ROOT`, `OPENP2000_VENDOR_ROOT`, `OPENP2000_LINK_DIR` |
| Keys | `/run/p2000-keys` FIFO (unchanged) |

## Verification
See `ui-0028-0029-notes.md` (tests per crate, simulator `--check` both profiles host and armv7/qemu, screenshots
`screens-openp2000/3-renamed-openp2000/` (since removed from the repository): header, home, About show OpenP2000, BMW CIC wording, LIVI credit).
