# client-openclaw
Status: handed in. lib/src/openclaw/** complete, 54 tests in test/openclaw pass, analyze clean.
## For the others
- `openClawMachine(record, context)` / `OpenClawMachine`, exported from fc_client.dart.
- record.address is ws(s)://host:port[/path]. signIn: SignInWay.key (token, then password), setupCode (code as `key`),
  approval/none (no credential). Before a sign-in: LinkBlocked(signInNeeded), nothing connects.
- Added `MachineInfo.warning` (Trouble?): node approval of this phone pending etc. The app has to show it.
- sender.upload returns {name, mimeType, content(base64)}; the outbox keeps it and passes it to submit.
- Works with SqliteOutbox + SqliteMemory (test/openclaw/outbox_test.dart).
## Missing
- Queued messages are not held after stop (gateway has no hold); regenerate = resend; no edit/branch.
- Media over pinned TLS; assistant-made documents/audio (fc_openclaw drops those blocks).
- isBusy for node commands is approximated (up to 30 s after a command).
- Not run against a real gateway.
## Traps
- Under concurrent dart test runs the sqlite3 native asset sometimes vanishes from /tmp/dart_native_assets_*
  ("Couldn't resolve native function"); run again. At load > 60 tests can hit the 30 s timeout.
