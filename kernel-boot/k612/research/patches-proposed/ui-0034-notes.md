# ui-0034 notes

Base: the fork, branch `codex/mrlivi-p2000` c063e472. `git am -3` tried in a fresh clone: tree cfb4f967, the
same as the agent clone's. Goes with the `openp2000-services` change of 2026-12-09
(`research/webui-integration.md`, last section): the first start of the web page on the unit failed
(`nice: not found`) and the Settings page showed nothing wrong.

- **ui-0034** `openp2000-ui: Web interface page shows a failed start and http addresses`
  (`livi-ui-model/src/settings/web_setting.rs`, `livi-ui/examples/openp2000_simulator.rs`).
  - Rows: Web interface (switch), **Status**, Address, **Or by number**, Pairing code.
  - Status: `Off`, `Starting...`, `On` (exactly while there is a pairing code), `Starting after boot...`,
    `Failed: <reason>`; the title gets ` - could not start`. The reason is the control script's last stderr
    line (`openp2000-services: web: could not start: REASON (log FILE)`, prefixes and the log note removed),
    else its exit status, cut to 30 characters (what fits the row at 1280x480; looked at in the
    simulator's `web-interface-error` frame). For a start nobody ran from the page (the boot hook) the
    page reads the one-line file the script leaves beside the pairing code (`/run/openp2000-webui/error`).
  - Address `http://openp2000.local  (not https)`, Or by number `http://192.168.43.1`.
  - A script that fails without the new messages (an older root) still shows `Failed: openp2000-services exit N`.

## Tests (container `mrlivi-builder:0.1`, `beta-2026-10-18`, `--offline`, `--network none`, aarch64 host build)

| Suite | Result |
| --- | --- |
| `cargo test -p livi-ui-model` | 146 ok (one new: the reason parsing; the web page tests extended) |
| `cargo test -p livi-ui --example openp2000_simulator --no-default-features` | 47 ok |
| simulator `--check`, default profile and `OPENP2000_PROFILE=p2000` | pass / pass (off, on, off, a start failing with `nice: not found`) |

Not run: the armv7 musl build, qemu-arm `--check`, rustfmt (the tree is not rustfmt-clean at the base), the unit.
