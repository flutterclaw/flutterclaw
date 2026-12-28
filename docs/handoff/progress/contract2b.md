# contract2b (routines, energy, lending, settings)
Decisions: undo = RoutineBook.remove() hides now, deletes when the notice is gone (no protocol can restore). By hand: 'manual' on this phone,
a paused job with cron 59 23 29 2 * on real Hermes/OpenClaw (translated in fc_client). Private-only tools ARE offered in a routine (refused when called).
READY 21:20 packages/fc_runtime (api/cron, services/cron, store/schema v3, tools/policy/tool_policy, tools/registry, tools/agent/cronjob_tool, config_schema web.local_hosts): test/services/cron, config, phrases, store, tools, runtime/routines pass.
READY 21:20 packages/fc_gateway (hermes/rest/views/cron_*, rest/cron_routes, methods/inbox, openclaw/methods/catalog_cron*): their tests pass.
READY 21:20 packages/fc_client routines (api/routines, src/routines, hermes/books, openclaw/openclaw_routine*, testing/fake_routine_book), packages/fc_design notice+haptics+FcApp.reduceTransparency, packages/fc_phone web_addresses + export ContactField.
READY 21:34 lib/features/{routines,lending,this_phone,inbox}, lib/app/app.dart, lib/local energy, lib/boot/core/app_core.dart, settings web.local_hosts, their words, tests and docs. The 3 failures of c069bad are repaired. All done, report sent.
