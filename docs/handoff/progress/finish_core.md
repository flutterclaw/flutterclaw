# finish_core (brief: briefs/finish-core.md, points 1-18, and four from the coordinator:)
19. picture lost when Android ends the app while camera/photo picker is open (lib/device/outside/lost_answer.dart:53, lib/device/camera/picker.dart:78, lib/device/outside/file_picking.dart): at next start into the composer of the chat it was taken for (fc_client store/draft_shelf.dart), and only there.
20. packages/fc_runtime/lib/src/engine/prompts.dart:302-315 resolveUnknown(retry: true) does not lift a held queue (queue_held, admission_store.dart:200,:223).
21. packages/fc_runtime/lib/src/engine/turn_runner.dart:44 phone full during a turn: say it in plain words (StateDb.isFullError).
22. lib/app/parts/lend_card.dart:46-63 long texts (notifications, calendar entries, notes) must be openable and readable completely.
## State
- 2: code and tests written (WebViews.open homeHosts, content_rules filtersOfAllowed, test/device/web/content_rules_test.dart)
- 1: written (kept_share.dart, launch_desk, agent_finder), test/boot/launch_test.dart waits for a heavy slot
- 4: written (player.dart), player_test waits for a heavy slot
- 19: written (picture_note.dart, phone_outside, outside.dart, chat composer passes chat), tests wait for a heavy slot
- 3: MessageRevised (runtime) -> message.updated (Hermes, ours) / session.message with the same id (OpenClaw, as the reference) -> clients. Tests in fc_client e2e + openclaw, fc_openclaw, fc_runtime pass; gateway test being fixed
- 13: voice agent has released the hearing files; supportsOnDeviceRecognition filter for "Only this phone"
READY 22:16 14,15,20,21,3: packages/fc_runtime (api/event,energy,model_trouble; engine/feed,turn_files,turn_runner,prompts; kernel/refuse; energy/energy_policy; services/cron/local_cron,cron_runs(new); testing/test_runtime; tests), packages/fc_gateway (hermes/wire/session_reporter, openclaw/wire/run_relay,transcript_feed; test run_events_test), packages/fc_hermes (events), packages/fc_openclaw (chat,chat_update), packages/fc_client (chat_sync, openclaw/chat/chat_log,chat_session; tests), lib/words/phrases, docs/architecture/hermes.md energy.md
- 01:15: 7,8,9,10,11,12,13,16,17,18 written, analyzer clean. Tests of everything wait for `heavy`; I run them on a snapshot of the tree (finish_core/tree). 13: Kotlin/Swift checks queued.
READY 01:50 all points (1-22) are in the tree; most went in with c5fa504. After it: lib/features/search/result_news.dart (format), packages/fc_design/lib/src/chat/cards/question_card.dart (a part answered elsewhere now shows in its open field), test/features/{routines/result_test,lending/pages_test}.dart, test/app/parts/cards_test.dart, packages/fc_design/test/controls/buttons_test.dart, packages/fc_native/test/platform_test.dart
- passed: Kotlin check, Swift check (fc_native, RunnerTests), fc_client 41, fc_phone lending 188 + web/tools 326, fc_design controls + cards. Last app rerun (d) queued.
