# client-fleet
Status: handed in. lib/src/{store,outbox,fleet,finder}/** complete; 229 tests pass, 1 skipped; analyze clean.

## For the app / integrator
- `LocalFleet(paths: ClientPaths(directory:, passing: [temporary, cache and picker dirs]), factories:
  {MachineKind.phone: ..., hermes: HermesMachine.remote, openClaw: openClawMachine}, keyStore:, deviceName:,
  appVersion:, isAndroid:, loans:)`. Set `isForeground = true` when the first screen is there.
- FoundMachine.address: always with port; http(s) for Hermes, ws(s) for OpenClaw. Setup code: ways [setupCode].
- A Trouble with a suggestion holds an address to pass to identify() again after asking the user.
- test/e2e/whole_fleet_test.dart runs the fleet with the real machines against the real gateway.

## Contract changes (additive)
TroubleKind notAnAddress, codeExpired, notEncrypted; MachineContext.busyChanged; docs in memory.dart, outbox.dart.

## Open, in files of others
- lib/src/openclaw/openclaw_sign_in.dart:61 presents a setup code as operator. OpenClaw and our gateway accept
  one only from a node (mode node, no scopes) and then hand out both tokens. So a setup code never signs in
  (AUTH_BOOTSTRAP_TOKEN_INVALID after the code is spent). Remove `skip` in whole_fleet_test.dart when fixed.
- Hermes: chats cannot be opened yet (hermes/open_chats.dart is a stub), so e2e covers sign-in and removal only.
- fc_core message_socket.dart:73: WebSocket.connect follows redirects, also from wss to plain http.
