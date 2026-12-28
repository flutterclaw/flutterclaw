# conf_openclaw (key conf_openclaw)
READY 21:58 packages/fc_gateway/lib/src/openclaw packages/fc_gateway/lib/src/auth/setup_codes.dart packages/fc_gateway/test/openclaw packages/fc_daemon/conformance/openclaw packages/fc_daemon/lib/src/headless/console.dart
Fixed since the restart (fc_gateway, each with a test):
- session.approval, sessionPlacement, cron.add without a name, assistant-media route, TUI waits for Allow, sentences for pages of the Control UI
- `openclaw node run --pair <code>` could never join: the first attempt used the code up, now it holds for the same device until the owner decided
- `openclaw nodes rename/remove`, `devices list` were refused to a device with all rights, since the program asks for operator.pairing only
- console of the daemon: command `node [no]` allows what a node offers
Results: CLI ok, Control UI ok, TUI ok, pairing ok, node ok; versions: 2026.5.7 refused (protocol 3), 2026.5.12 and 2026.11.35 work
Open: ten minutes idle, our client and node against the real gateway, README, run.sh, document, last run of everything
