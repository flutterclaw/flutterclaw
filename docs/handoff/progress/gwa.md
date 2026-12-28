# gwa progress (API server + MCP, fc_gateway): DONE, report sent
- lib/src/api/** and lib/src/mcp/** complete; test/api + test/mcp: 77 pass, own dirs analyze clean.
- Real `hermes peer` (add/list/dm/run/status/stop) worked against a temporary server.
- Full suite: 342 pass, 15 fail in test/gateway_test.dart only, at OpenClaw NodeHost reading
  FakeRuntime.storage (not ours).
- Traps: module constructors must not touch runtime (FakeRuntime); concurrent dart test runs can
  delete native sqlite assets (rerun).
