# CarPlay's driving side and the button back to the car (2026-12-16)

Status: **built, not confirmed on the car.** Offline tests, the simulator and the web interface
against the mock unit only. Nothing was run on the unit. Branch `claude/carplay-hand-icon-1ae911`
(on `feature/wired-musb-debug`); LIVI fork patches `patches-proposed/openp2000-0015-*` and
`openp2000-0016-*` (fork branch `openp2000/carplay-hand-icon`, on `openp2000/wired-ncm-notify`).

The owner asked for two things: a visible choice of driving side that moves CarPlay's dock, and an
OpenP2000 picture on CarPlay's button back to the car, with the name and picture changeable from
the web interface (for example their own label and picture).

## 1. Driving side

Before: only the stick's `CP_HAND` (`p2000-openmmi.conf`), which `carplay-config.sh` writes as
`"hand": 0|1` into LIVI's `config.json` at every start. LIVI's own row (Steering Wheel Position)
was on the hidden Developer page.

Now:

| Where | What |
| --- | --- |
| Unit's screen | Settings > CarPlay > **Driving side** (last row; LIVI's select, renamed): Left-Hand Drive / Right-Hand Drive. A change goes to core at once; `hand` is in core's restart list, so the CarPlay session ends and the phone connects again with the dock on the new side |
| Kept | `hand` is the eighth kept setting (`settings/kept.rs`, `Form::Hand`, `hand=0\|1` in `/var/lib/openp2000/ui-settings.conf`, already in `NAND_STATE_COPY`) |
| Web interface | CarPlay tab > Driving side: as installed (the stick's `CP_HAND`), left-hand or right-hand drive. `GET/POST /api/driving-side` `{"side":"lhd"\|"rhd"\|"default"}`, pairing + CSRF + Origin + JSON, no write switch (as the Wi-Fi country) |
| Next start | `carplay-config.sh` takes the last valid `hand=` line of `ui-settings.conf` over `CP_HAND`; `CP_HAND` is the default only. The key stays in its usual place in `config.json`, once |

The web interface changes only the `hand=` line: it reads the file (a regular file of at most
1024 bytes; a longer one is ignored by everyone and replaced), keeps every other line as it is,
drops the old `hand=` lines, adds the new one and writes `.new` + rename. "As installed" removes
the line. A web change applies at the **next start of the unit**, because `carplay-config.sh`
runs only in the autostart; LIVI's Settings > System > Restart re-executes core and does not
re-read it. The page says so, and that the unit's own row applies at once.

**Two writers, one file.** The UI used to keep the whole file in memory from its first change
and write that, which would have undone a web change at the UI's next write. The kept settings
now keep only the keys changed on a page since their last write and lay them over the file as it
is when they write (fork patch 0015, test `a_drag_is_one_write_and_only_listed_keys_are_written`).
What is left: two writes within the same few milliseconds (both rename over the file) can lose
one of them. Accepted: both are a person changing a setting. The UI shows the driving side core
has (from `config.json` at its start), so after a web change the unit's row shows the old side
until the next start.

## 2. The button back to the car

Before: LIVI's default pictures (`livi-core-proto/res/icon-{120,180,256}.b64`, LIVI's logo tile)
and the name `oemName` "OpenP2000"; `carplay-config.sh` wrote neither.

Now:

| Where | What |
| --- | --- |
| Default picture | The OpenP2000 ring (the `ring` variant's ring and light dot, `#ed6628`/`#f3f1ed`) on the same dark square gradient LIVI's tile had, RGBA PNG, 120/180/256 px, 2.0/3.0/4.4 KB: `branding/carplay-icon-*.png` from `make-brand.py carplay-icons` (also made and checked byte for byte by `render`/`check`), the same bytes in the fork (patch 0016). The branding README still says **none of the three designs is approved**; this is the default `ring` variant, a proposal like the others |
| Web interface | CarPlay tab > CarPlay button: a name (up to 20 of `A-Z a-z 0-9 space . , : ' & + ( ) / ! ? _ -`, no space at an end) and a picture. The browser cuts the picture to a centre square and draws it at 120, 180 and 256 px (halving steps, canvas, PNG); each must be at most 24 KB, so a simple logo works and a photo is often refused. "Back to the defaults" removes all four files |
| Server | `GET/POST /api/carplay-brand` `{"label"}`, `{"icons":{"120","180","256"}}` (base64) or `{"reset":true}`; pairing + CSRF + Origin + JSON. Everything is checked before anything is written. A picture is checked, not decoded: PNG signature, IHDR first, width and height the slot's, at most 24,576 bytes. The body may be up to 100 KiB on this route only (8 KiB everywhere else): three pictures at the limit are about 96 KiB as base64, so the 32 KiB first planned could not hold them. The client buffers grew to match (BSS, about 630 KiB over 6 clients, only the pages a request fills are used) |
| Files | `/var/lib/openp2000/carplay-label.conf` (`label=NAME`) and `carplay-icon-{120,180,256}.png` in the root, `.new` + rename, all four in `NAND_STATE_COPY`. At most 72 KB of the flash state's ~244 KiB free (measured on the unit 2026-12-07 with one phone, `persistent-state.md`); flash-sync copies a file only when it changed and removes it from the state when it is removed in the root. The four files are synced one by one, so a cut during a sync could leave pictures of two uploads; each still passes the checks |
| Next start | `carplay-config.sh` (`carplay_button`): a valid name becomes `"oemName"`, three valid pictures become `"carplayIcon120/180/256"` (base64); two of three, a wrong size, more than 24,576 bytes or not a PNG: LIVI's own picture stays, with a note on stderr. Never an error |

LIVI sends the name and pictures to the phone in `/info` (`livi-cp/src/info.rs`) at each
session. No car maker's logo is shipped or offered; the page tells the owner to use only a
picture they have the right to use. The name stays a plain label (no "certified" wording).

## 3. Checks run (offline)

| Check | Result |
| --- | --- |
| Fork: `cargo clippy -p livi-ui-model -p livi-core -p livi-core-proto --all-targets -D warnings` (mrlivi-builder:0.1, offline) | clean except lints that were already failing in files not touched here (`clippy::question_mark` in `dsp_eq.rs`, `undocumented_unsafe_blocks` in test code), allowed for the run |
| Fork: `cargo test` on the same three crates | 449 + 69 + 237 passed |
| Fork: `openp2000_simulator --width 1280 --height 480 --check` (P2000 profile) | pass; the CarPlay page has seven rows ending in Driving side; Developer > Car no longer has it |
| Patches: `git format-patch --zero-commit --no-signature 6f08c8c8`, `git am` on 6f08c8c8 | tree `c5396452` = the fork branch's |
| `rootfs/test-carplay-config.sh`, host mode and real BusyBox mode (p2000-k419:0.3) | all passed (the driving side, the button, refusals, the list in `kept.rs` rebuilt from the patches) |
| `webui`: `make test` (node tune tests, `test_webui.py`, `test_testsignal.py`) | 18 + 43 + 15 passed; 8 new tests: guards, the line rewrite, refusals, the per-route body limit, and `carplay-config.sh` run on the files the server wrote |
| Web interface in a browser against the mock unit | a picture chosen in the page was cut and made in the three sizes, saved with a name; the driving side saved; the files are 120/180/256 px RGBA PNGs |
| `install/nand-test.sh` (p2000-k419:0.3) | 148 ok, rc 0 (on the macOS host, "migration old-only" fails before and after this change) |
| `branding/make-brand.py check` | passed, the three new pictures included |

Not run: a release image build (another build was running), anything on the unit.

## 4. Not confirmed on the car

- That the phone moves its dock when the unit's Driving side row changes (core's session
  restart), and when the web choice is applied at the next start.
- That the phone shows the ring, an uploaded picture and name on its button back to the car,
  and how it rounds or scales them.
- The flash state with the four new files (space, sync, removal on reset).
