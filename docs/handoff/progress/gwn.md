# gwn progress (OpenClaw nodes, lists/settings, HTTP) - DONE
## What exists
- lib/src/openclaw/node/** (NodeHost, registry, invoker, `nodes` agent tool, node.* methods)
- lib/src/openclaw/methods/catalog*.dart, lib/src/openclaw/http.dart
- test/openclaw/{node,catalog}/** : all green (incl. real fc_openclaw node over a socket)
- additive: ClawGateway.nodes (NodeDirectory) + export in lib/fc_gateway.dart
## For gwo
- nothing needed from the method table. Node calls you register must not be node.* / skills.*.
- test/gateway_test.dart (FakeRuntime): my parts are lazy now; what still fails there is
  RunRelay.close -> runtime.prompts (wire/run_relay.dart).
- addForNodes has no isAdvertised flag; I used add(..., alsoForNodes: true, isAdvertised: false).
## Note to all
- concurrent `dart test` runs in the workspace can delete /tmp/dart_native_assets_*/libsqlite3.so
  under each other ("Couldn't resolve native function sqlite3_initialize"). Rerun alone.
