# gwo - OpenClaw gateway core
Done: frames/sockets, auth/pairing/devices, hello/scopes, chat, agent, sessions, approvals, questions, send.
Tests: test/openclaw/auth, test/openclaw/operator; own client fc_openclaw end to end; signature vectors; slow client.
Lab scripts s01 s03 s03b s04 s07 s08 s09 driven against this gateway and compared with the traces.
Core changes: auth/authenticator.dart ofToken, client_store revokeDeviceToken, context.pairing, gateway_socket close codes, exports of pairing types.
Left: gatekeeper.dart is 575 lines, sessions_change.dart about 490; lab s02 s05 s06 s10-s12 not run.
