# conf_hermes: conformance of clients of Hermes
Work dir: scratchpad/conf_hermes; scripts: packages/fc_daemon/conformance/hermes (run.sh, lab.mts, alone.py = own network namespace)
Run: `DAEMON=$S/conf_hermes/build/bundle/bin/flutterclaw OUT=$S/conf_hermes/out ./run.sh client` (build: dart build cli in snap/packages/fc_daemon)
Scenarios (client x feature), tick with date:
features F = sign-in(page+number), sign-in(key), list, new chat, streaming, tool, approve once/always/deny, choice question, stop, steer,
 second client, network gone 5 s, network gone 10 min, phone restart mid-turn, file+picture up, file+picture down, slash commands,
 profiles create/rename/activate/delete, routines, skills, models, usage
clients: desktop, web app, TUI, hermes chat, TypeScript client (all F); peers both ways; MCP; our client vs real server (fc_hermes live, HermesMachine, device access, bridge)
other: -32601/404 log, compare with real gateway, docs/connect.md + automation.md commands, hermes -z
STATUS: writing scripts
EXTRA (coordinator): A) cron deliver bare messenger = owner's private chat (reuse _ownersChat of fc_runtime conversation_commands.dart), /api/cron/delivery-targets lists connected messengers, tests + scenario routines
 B) turn_errors.dart provider_label must be the display name (compare real Hermes), test
DONE: B (turn_errors + test turn_errors_test.dart), clarify multi_select list (fc_runtime clarify_tool + test)
client.mts, terminal.mts written; TODO implement: rollback.list (off), prompt.background, prompt.btw, plugins.manage list; image.attach_bytes ok
17:40 DONE: A (runtime DeliveryService.ownersChat, services/delivery/owners_chat.dart; gateway cron_input/cron_view/cron_routes; tests cron_delivery_test, agent_tools_test); session.interrupt answers before the end events (TUI marks [interrupted]). TODO snap fc_runtime+fc_gateway, rebuild daemon
real gateway as target: TARGET=hermes run.sh
19:55 resumed after restart; daemon built with A+B; running client+terminal (o1)
20:10 Desktop sign-in by page+number works (scratch explore: x.sh ex); writing desktop.mts
Desktop OK so far: sign-in page, streaming, markdown, thinking, tool, approval run/reject, clarify2, stop, queue, new chat, refresh, branch. session preview = latest text here, first user message in Hermes (document)
READY 20:20 packages/fc_gateway/lib/src/{hermes,api}, packages/fc_gateway/test/hermes, packages/fc_runtime/lib/src/services/delivery, .../commands, .../tools/agent, api/services.dart, packages/fc_runtime/test (extra A, extra B, interrupt order, clarify list, branch rows), packages/fc_daemon/conformance/hermes (scripts, not all yet)
READY 20:52 packages/fc_gateway/lib/src/hermes, packages/fc_gateway/test/hermes (both failures of 38e6765 repaired: uploads take forms too, as the reference; hostile_test states the three routes with the reason)
20:47 Desktop compared with real gateway (TARGET=hermes): doubled message after editing in a branch, spinner of the model button in a branch, whole path under a sent file = the same there (Desktop's own). Fixed: branch vanished (_lineage_root_id), pictures not sendable (chat uploads), error notices on every agent page (connectors/plugins/vault/env), SOUL.md written by Desktop (bot_mode_protocol), /btw and /background
READY 21:02 packages/fc_gateway/lib/src/hermes/{methods/profiles.dart,rest}, packages/fc_gateway/test/hermes/rest (custom endpoints list, titles of agents made by clients, model choice with address; found with Desktop)
READY 21:20 packages/fc_daemon/{lib/src/headless,test/headless_test.dart,conformance/hermes}, docs/connect.md, docs/automation.md
21:20 passed today: cli (all), peers (all), mcp (client library + hermes mcp test), guides (all commands of connect.md and automation.md). Not offered: an agent of the phone has no tool to write to an agent of a Hermes machine
READY 21:51 packages/fc_gateway/lib/src/hermes/{methods/handshake.dart,wire/client_sessions.dart,rest/views/cron_view.dart}, packages/fc_gateway/test/hermes/{wire/reconnect_test.dart,rest/lists_test.dart}, packages/fc_hermes/live/device.dart, packages/fc_daemon/conformance/hermes (Desktop now shows the turn that goes on after a restart of the phone: it needs `session.reclaimed`; a real Hermes leaves it standing there; length of a run)
21:51 Desktop passed (runs d2, d3): sign-in page + key, chat, markdown, thinking, tool, approvals, question, stop, queue, edit, branch, pictures + files both ways, slash commands, model, cuts 5 s and 100 s, restart, skills, tools, library, inbox, routine created and run on the phone. To run again: agents, pages, second client, steer
TODO webapp (first run), live.mts (first run), compare, README, block in hermes.md, full runs with LONG_CUT=600
READY 01:16 packages/fc_client/live, packages/fc_hermes/live, packages/fc_daemon/conformance/hermes
01:16 live.mts passes: fc_hermes/live (chat, sign_in, device with Device Access and bridge, reconnect) and new fc_client/live/machine.dart (12 scenarios with LocalFleet + HermesMachine) against the real gateway
READY 01:24 packages/fc_gateway/{lib/src/hermes/methods/subagents.dart,test/hermes/{helpers_test,contract_test}.dart,test/hermes/catalog/decisions.dart,test/hermes/schema/hermes_schema.json}, docs/architecture/hermes.md (process.stop is mine; decision, schema and docs agree now; 43 tests pass)
01:40 webapp all ok (w2); desktop d4+d5 all ok; compare: 52 differences, explained; full final run with LONG_CUT=600 started (conf_hermes/final.log)
READY 01:42 packages/fc_daemon/conformance/hermes, packages/fc_hermes/live, packages/fc_client/live, docs/architecture/hermes.md (block of results; numbers of the full run follow)
