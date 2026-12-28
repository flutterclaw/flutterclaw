# Open issues collected from reports (delete lines when done)
(reports: `python3 -I S/state/report.py <agentId prefix>`; ids: integrate a98d245f, rev tools ab9b565b, rev services a944a47e, rev hermes ac543894,
 controls a5739f67, chrome a20351a9, chat a7c5e9b0, gwo a9ae0a2a, gwn afb65332, gwa a1589743, ch-core a3bddcdc, tg+signal ab8a310c, discord+slack a8dd39f1,
 cl-hermes a028222f, cl-openclaw ae1b9159, ph-tools aa7deed9, ph-web a62ed34e, ph-lending ac8d6fbc)

## Runtime (fix after review:engine ends)
- [ ] user_message.dart: quoted messages, link previews, text of group members enter a turn WITHOUT marking it untrusted.
- [ ] HostTool: recipient missing in approval scope ("always" for send_sms covers every recipient) → HostTool.scopeArguments in api/host.dart.
- [ ] NoticeKind: value for "a new sender wants to write" + owner notified (channels core).
- [ ] config_schema.dart ~384 text of groups.<id>.allow_from: missing = everybody, empty = nobody but the owner.
- [ ] Skills/memory/AGENTS.md written after untrusted text without a question (injection persists): decide (mark as `outbound`-like ask?).
- [ ] store query for latest sender's canApprove (for /handoff).
- [ ] fc_runtime: export function that wraps untrusted text (channels has its own copy).
- [ ] SessionService: client-chosen id? (API server POST /api/sessions with id answers own id.) Reset gives new id (OpenClaw keeps it).
- [ ] tests that failed in one full run: bypass_test header GET, session_search "no such message", hostile_text timing → rerun full suite when quiet.
- [ ] timezone package data older than IANA 2026f.
- [ ] docs/security.md: MCP reads count as private for non-owners; rules match every spelling; shell floor is a parser, not a sandbox.
- [ ] shell_parser.dart 838 lines → split.
## Channels
- [ ] texts sent to chats English only → strings table by owner's language (stranger reply, Stopped, approval texts).
- [ ] MediaPart/BlobRef re-export from fc_runtime or dep fc_llm (dev dep) to drop `// ignore: depend_on_referenced_packages`.
- [ ] export slackAppManifest, slackBotScopes from fc_channels.dart.
- [ ] ChannelField boolean kind (remove_webhook, link_previews).
- [ ] adapter can report non-fatal problem; "this is me" (owner's own number in Signal) action.
- [ ] shared markdown split out of telegram/discord dirs (nice to have).
## Gateway
- [ ] FakeRuntime.storage / gateway_test.dart; NodeHost lazily reads storage (done?). Full green run needed.
- [ ] gatekeeper.dart 575, sessions_change.dart 490, live_run 452, connection 442 lines.
- [ ] lab scenarios s02 s05 s06 s10 s11 s12, real Control UI, CLI, official apps against our gateway.
- [ ] sessions.reset followed by extra sessions.changed create.
- [ ] response headers of API server (CSP…) optional.
- [ ] /api/jobs not implemented in API server (jobs_admin false).
- [ ] peers: rename/delete session leaves api.owner./api.alias. entries.
## Client
- [ ] HermesConnection open_chats.dart stub → adapter to HermesChats (client-chat or me).
- [ ] fc_core JsonRpcPeer gives no request id to handler (IdentifiedSocket workaround).
- [ ] ClarifyQuestion.splitAnswer must be used to show locked multi-select answers.
## Design
- [ ] FcIcon.key on iOS looks like lock+arrow: other glyph. Filled variants of Cupertino icons for selected.
- [ ] FcNoticeInset around tab bar / page.bottom / composer: check it is done in FcShell/FcPage.
- [ ] role in FcColors for controls standing on a card on Android.
- [ ] testing.dart: load an Arabic + Japanese font.
- [ ] paste of pictures on iOS (fc_native).
## App needs
- gateway: pairing.waiting/.news/approve/deny; setup codes with QR drawn by app; suspend/resume/networkChanged; clients, connections; nodes screen with
  sensitive commands allow/deny (gateway.nodes.commands.allow/deny); switch for peer_api with address; peer key vs MCP key; approvals without session.
- phone tools must be registered under toolsets device/pim/health/phone_control so that /mcp offers them.
- user-side MCP configuration to show: url http://<phone>:8642/mcp, header Authorization: Bearer <key>, timeout 300.
- channels: ServiceClient + LocalChannelHub(runtime, kinds, http) → runtime.attachChannels(hub) → hub.start(); suspend/resume/sync(budget).
- settings: form from ChannelKind.fields, RuntimeRefusal.detail, invalidParams vs executionNotReady (try again), null removes a secret, ChannelView.detail when
  needs_attention + setEnabled(true) = Try again; sender requests; "This is me" → owners; groups need enabled:true.
- Telegram: remove_webhook, link_previews as switches writing 'yes'. Signal: url, number, login; recommend normal/native mode. Slack: manifest with copy, invite bot.
- loans.forget(machineId) on removal, loans.close() at end; Loans.changes → HermesLoan.sharing again + OpenClawNode.updateDeclaration.
- MachineInfo.warning must be shown. iOS NSLocalNetworkUsageDescription.

## From phone developers (05:45)
### fc_runtime api/host.dart + tools/host_tool.dart  (ONE task: "host tools v2")
- [ ] HostTool.isOwnerOnly (accepted non-owner DM senders may otherwise create calendar events, contacts, alarms, clipboard... without approval).
- [ ] HostToolProvider.describe(call) → card text naming event/recipient/app/site (now raw args; long step lists cut at 2,000 chars in the middle).
- [ ] scope per call: `always` limited to app / site / recipient / shortcut (now `tool: action`).
- [ ] per action: needsForeground, hasUntrustedOutput, isParallelSafe, pathArguments; risk from more than `action`.
- [ ] provider told when a turn ends (ScreenTool.endTurn).
- [ ] export isPublicAddress/isMetadataAddress/refusalOfUrl/localTargetMessage, WorkspacePaths.
- [ ] ShellCommand: private home + /tmp per owner, end background processes of ONE owner, separate stderr (runtime host.dart 88/136, fc_native Guest.kt 82/102,
      stopBackgroundJobs(owner)).
- [ ] runtime.md 198-199: toolset table: documents (pdf), browser, screen.
### fc_hermes
- [ ] DeviceCapabilities.execute gets profile + request id; journal "begun" only after the card was answered; bridge grant bound to approved text.
- [ ] closeSession holder counting; openSession loadMessages of first caller; answerApproval/answerClarify with profile; HTTP client closed → StateError.
- [ ] fc_core json_rpc + http_call decode large frames/bodies on the UI isolate.
### fc_openclaw
- [ ] ChatPart: attachment/audio/video blocks dropped, ImagePart no name; ChatMessage lacks openclawAbort/errorMessage/openclawRunError; AgentEvent compaction;
      OpenClawChat.send queueMode; sessions.create key; inbox resolved decision/who; node running commands count; large frames off isolate;
      typed sessions.compact, commands.list, sessions.search.
- [ ] system.run.prepare operation for nodes (agent exec tool of a real gateway may need it) → verify in lab.
### fc_client
- [ ] ports/loans.dart: profiles of a server (setAgents or sharingOf(profile)).
- [ ] MachineInfo.warning shown. machine.routines/skills null until info known.
### fc_native
- [ ] pigeons/screen.dart:100 refusal `protected` list agree with fc_phone protected_apps.dart.
### app `lib/device` (Phone implementation) requirements: see reports aa7deed9, a62ed34e, ac8d6fbc sections appNeeds.
- word/excel/ppt need the sandbox.
### Test infra
- [ ] concurrent `dart test` runs remove each other's /tmp/dart_native_assets_* → run with own TMPDIR per run (put into check_packages.dart!).
- [ ] /mcp offers toolsets device,pim,health,phone_control but fc_phone uses phone, personal, camera, screen, browser, documents → align mcp_tools.dart (offer phone, personal, camera, screen).
- [ ] RICHER APPROVALS (with "host tools v2"): runtime ApprovalPrompt gets facts {operation, recipients, path, diff, canBeUndone, place, host}; built by the tool
      (Tool.describe / HostToolProvider.describe). Gateway (hermes/encode/open_prompt_rows.dart) sends Hermes' optional fields: tool_name, why, risk, path, host,
      effect{action,recipients}, file_diff{path,diff}, runs_on, covers/pattern + own `tool_action`. Client ask_values.dart maps `tool_action` → ApprovalAsk.toolAction
      (field added to fc_client api 05:50), scopeLabel → alwaysCovers.

## AGENT IDS (decided 09:55, me, once a45ea226 + abaca0bb + a3f965d8 have ended)
- LocalAgents.firstId 'main' → 'default'; reserve both 'default' and 'main' when ids are made from names. fc_gateway hermes names.dart: profileName = agent.id;
  agentNamed: find(name) ?? (name=='default' ? defaultAgent : null). OpenClaw module: id 'default' ↔ wire 'main' in one place. profile_view is_default = id=='default';
  /api/profiles/active answers the agent with isDefault. config_schema 113. migration: v1 default agent → id 'default'.
  App and fakes use 'default' for the first agent of this phone.

## From reports read 10:00 (ios aa59a75d, channel reviews a55a2558 + a1cd22e5, fleet afdb63ab, rest a9cd069d); Swift lab: `/home/user/lab/swift-ios/bin/check-repo.sh` PASS, 0 errors
### iOS / release
- [ ] README says iOS 15.0, target is 15.5. Podfile stays only for flutter_tts. assets/audio/silence.mp3 no longer needed. DEVELOPMENT_TEAM in ios/Flutter/Signing.xcconfig → scripts/build-release.sh + fastlane.
- [ ] boot: AppDelegate owns one FlutterEngine; FcNative.didFinishLaunching(startDart); SceneDelegate installs FcChromeController (check).
- [ ] never use background task of flutter_foreground_task on iOS.
### Channels (fixable small)
- [ ] telegram_receiver.fetch waits until a batch is stored before next getUpdates (parts of long text become separate prompts; /stop late).
- [ ] MessageReceived.albumId unused; http dep unused; supervisor.dart 406 lines; ChannelField boolean; slackAppManifest export; chats texts EN only; NoticeKind sender.
### Client
- [ ] fc_client/lib/src/openclaw/openclaw_sign_in.dart:61: setup code presented as operator; must be a node connection of the app without scopes, which returns tokens of both roles
      (openclaw src/gateway/server/ws-connection/connect-pairing-approval-plan.ts isMobileNodeBootstrapConnect; gateway gatekeeper _withSetupCode). e2e test skipped now.
- [ ] fc_openclaw gateway_address.allowsCleartext refuses ws over Tailscale (100.64/10, *.ts.net) and plain LAN names.
- [ ] fc_hermes network_failure drops errno; troubles.dart suggests port 9119 (should be 9120?) → check what real Hermes uses (dashboard default 9119? gateway 9120).
- [ ] ChatHandle/Outbox cannot discard a NotSent message that may have left (takeBack null).
- [ ] test/timeline/dbg_test.dart print warnings → remove.
- App: LocalFleet(ClientPaths(directory, passing: tmp/cache/picker dirs), factories per kind); isForeground; networkChanged; Trouble.suggestion accept with one tap; warn when !isEncrypted; remove(phone) throws unsupported.
### Gateway
- [ ] 404: /api/env /api/logs /api/messaging/platforms /api/dashboard/plugins /api/dashboard/themes /api/webapp/socket-ticket (decide which matter for Desktop/webapp when conformance runs).
- [ ] no handler: image.attach image.detach media.attach pdf.attach message.react process.stop prompt.background prompt.btw session.account_usage session.context_breakdown session.control session.save session.worktrees (hermes-core working on it?).
- [ ] runtime: CronService.cancel, Principal in save/delete, CronRun admission id, unread state of routine results, skill pin + use counts.

## App screens, after their developers have finished (10:25)
- [ ] use lib/app/parts/home_bar.dart (HomeBar.of) on every first page (chats, inbox, agents, routines, search?), delete lib/features/chats/home_items.dart.
- [ ] chat previews: strip Markdown marks (real Hermes previews contain them).
- [ ] agents list on Android 412: second lines wrap to 2 lines → one line with ellipsis.
- [ ] letter spacing of Material lists looks wide (bodyLarge 0.5): android-look reviewer decides against the current M3 tokens.
- [ ] energy: EnergyPolicy does not exist → brief briefs/energy.md. Approvals → briefs/approvals.md. Boot → briefs/app/boot.md.

## From review:phone (10:30, agent a669b0a1, full report in the conversation; package 606 tests green, `Ability` is now `PhoneAbility`)
- [ ] boot/app: PhoneTools(phone, tools:[...deviceTools(), ...browserTools(addresses: WebAddresses(allowedHosts: setting)), screenTool, const PdfTool()], media:, agentName:); setting for allowed hosts at home;
      screenTool.endTurn(turnId) (briefs/approvals.md: turnEnded); WebViews.forget(agentId) when an agent is deleted; PhoneLoans: isOwn true for the own server, setAgents/refresh/forget/close, Loans.changes.
- [ ] LendCard: all long details in the expandable preview, not only runCommand (up to 20,000 characters) (me).
- [ ] cards_test.dart:151 apostrophe (me). machine_page.dart `hide Ability` unnecessary.
- [ ] device-a: calendars.dart events(): `|| event.start == from`; HealthMetric/HealthEntry from fc_phone instead of fc_hermes.
- [ ] fc_runtime HostToolAdapter._indented cuts at 2,000 in the middle → approvals task (expandable preview in the app, whole text on the wire).
- [ ] fc_hermes bridge grant not bound to the text of the command; journal lost within 300 s → change twice; borrowed shell: env -i escapes killing, /root,/tmp shared.
- [ ] MANUAL CHECK Android: picture of a hidden page with a card number must show dots.

## From gateway:hermes-core (11:05, agent a45ea226; fc_gateway 563 tests green, real Desktop/TUI/CLI fine)
- [ ] docs/architecture/security.md:56 says Hermes and OpenClaw share one router: they have a port each.
- [ ] boot: nobody calls NodePhone.suspend/resume/networkChanged yet; iOS: background task → await suspend → end task.
- [ ] OpenClaw module: a repeated reply is sent again in the final `chat` event → check with real Control UI/TUI that it shows once.
- [ ] Paths of the phone are removed from final text but not from streamed pieces (media links?).
- [ ] steer/redirect receipts have no submission_id (runtime receipt lacks it).
- [ ] One ping timer per remote socket instead of one per protocol (energy task).
- [ ] Not run against our gateway: webapp, interactive CLI, lab scenarios 17,18,30-37 → conformance wave.
- [ ] hermes chat --resume ID fails against any remote gateway (CLI looks in its own database): document.
- [ ] Message during a running tool waits for the tool (no background processes in the runtime): document.

## From migration (11:05, agent a3f965d8; 56 tests green)
- [ ] a) lib/local/node/starting.dart: `_moveIn` returns silently when oldVersion or readOldSecret is null → would lose the user's data for ever. Make both one required object or fail loudly (local developer/boot).
- [ ] b) forward logger `fc.migration` from the isolate of the migration to the LogBook.
- [ ] c) keychain entry `gateway_version1_token`: the gateway turns it into an access key "Version 1" without admin rights, then deletes the entry.
- [ ] d) trouble_of.dart drops missingBytes → "Free up 331 MB".
- [ ] e) app asks which channel accounts belong to the owner (channels.<id>.owners) after the migration.
- [ ] Old data: button to delete is shown from day 1; decision was: offered after 30 days (with consent). Keychain leftovers: names beginning with secret_ / api_key_.
- [ ] words: inside a sentence use `machine.nameWithin(context)` ("this phone") instead of `nameIn` ("This phone"): agents.arb agentsElsewhereMore; chat.arb chatFail*There, chatGoneMore, chatAnswersWithOn; chats.arb chatsDeleteText; inbox.arb inboxAgentOn;
      lending.arb lendingLendTo, lendingNotLent; link.arb linkSignedOut; routines.arb routinesUnread, routinesLimited, routinesElsewhereText, routinesByClockOf; settings.arb settingsSignedOutTitle; welcome.arb welcomeConnecting (after the screen developers end).

## From review:engine (11:25, agent abaca0bb; 36 defects fixed, 1,319 tests green)
- [ ] fc_runtime tools/pipeline/tool_executor.dart `_runBatch`: isStarted set before onStart has succeeded (approvals task owns the file).
- [ ] fc_llm error_patterns.dart: add "The final block in an assistant message cannot be `thinking`", "was provided without its required following item", "Expected `thinking` or `redacted_thinking`, but found".
- [ ] App: a damaged state.db is set aside (state.db.damaged-<time>), only a log line → tell the user (runtime notice / PhoneState), offer the file in the storage page.
- [ ] App: completely full phone → say why the agents cannot start; during a turn "Something went wrong in the app (SqliteException)" → plain words.
- [ ] docs/architecture/runtime.md: reset and rewind end a cut-off turn; a turn that others overtook lets the model decide again about calls that had not begun; damaged state.db set aside.
- [ ] resolveUnknown(retry: true) does not lift a held queue; eight files 404–626 lines (ledger_store, session_store largest).

## Remarks on pictures (11:25, accounts, settings, channels, this phone looked at: very good)
- [ ] iOS: the page "This phone" lists "Linux / Not installed" with an Install button; there is no Linux on iOS → the row must not be there on iOS (picture `this_phone/linux glass_light` shows the Install page on an iPhone; samples should use facts of the platform).
- [ ] Settings, Advanced: "Default agent: main" shows an id → name of the agent ("Molty"), sample must be `default`; raw values such as "manual" are fine there.
- [ ] iOS: "Replace key" has a lock in a circle → a key.
- [ ] Android dark: grouped rows are darker than the page (M3: higher surfaces are lighter in dark; the Settings app of Android 16 has lighter cards on a darker page) → android-look reviewer decides.
- [ ] Android: letter spacing of titles/rows looks wide (0.5 is the M3 baseline for bodyLarge; Google's own apps look tighter) → android-look reviewer decides.

## From host a6e80fa, local a28b6fc, device-b a9d8099 (11:30; boot got the wiring points)
- [ ] fc_native round 2 (briefs/native-2.md): PDF reader; presses of notices kept until Dart confirms; run notice = notice of the service; clipboardFiles; volume; settings pages wifi/bluetooth/location/display/sound; vibrate in background; expectedPackage on touches; isMemoryLow/isDozing; browser profiles + real touches (decide).
- [ ] fc_runtime: AgentService.restore + consistent database snapshot (VACUUM INTO / backup API) instead of a synchronous copy of state.db in the agent isolate (local's backup).
- [ ] TroubleKind has no "phone storage full" (tooLarge used); wrong and missing password of a backup both `rejected`; ThisPhone cannot say that a restored backup waits for the restart.
- [ ] play_url does not check addresses of the home network (media_tool / player): use the check of the web tools.
- [ ] PhoneAbility.apps offered on all Android though the play edition has no apps()/openApp.
- [ ] image_picker retrieveLostData after Android killed the app: the camera has no place for it.
- [ ] test files > 400 lines: phone_web_views_test 482, phone_speech_test 420.
- [ ] Listening.done cannot say that the network was missing.
- [x] Backup cipher: ChaCha20-Poly1305 instead of AES-GCM (three times faster).

## From device-a af86ca7 (11:35)
- [ ] Cut-over, pubspec: add `image_picker_android` (direct) and set `useAndroidPhotoPicker = true` (system photo picker instead of GET_CONTENT); remove fc_hermes need.
- [ ] Health writing is off on Android: no health.WRITE_* permission declared (decide: v1 only read; leave off, say so in docs).
- [ ] lib/device/web/web_page_test fails to load only while chat_acts.dart does not compile → run again.
- [ ] Manual checks on real phones: list in the report (permissions, all-day events, iOS position, camera page, photo orientation/GPS, health totals, AlarmKit).

## 11:42 — report of review:client:fleet (ad44808f3fd217b64), done
All of its own files green; 5 open points closed; api: `NotSent.mayHaveArrived`, `ClientMemory.forgetRow`, `HermesMachine.remote(httpClient: maker)`.
For review-client-chat (OpenClaw side, found by reading, not reproduced):
- `OpenClawMachine._running` stays set when the end of a turn is missed during a lost connection → machine never rests in the background.
- Deleting or renaming a chat by its temporary id after it was created does nothing (OpenClaw).
- Chats deleted elsewhere while this phone was offline are never forgotten (OpenClaw).
- `examineGateway` says "offline" also for a loopback address.
- `ListenedValue` exists twice: hermes/listened.dart, openclaw/openclaw_listened.dart.
- `lib/src/testing/fake_chat.dart` (619 lines): `takeBack` accepts more than the real one.
- hermes_machine.dart 455 lines (constructors and plumbing).
Chat screen: could tell when `NotSent.mayHaveArrived` is true.
Not done: signing in again while the app is in the background; detailed read of api/{routines,models,skills}.dart.

## 11:55 — pictures of chats, machines, routines (mine)
- routines/edit: the seven day chips wrap into two rows; one row of seven round one-letter buttons like the Clock apps of both platforms (with full names for screen readers). For the look/screens reviewers.
- machines/add trouble: "This is another service of the same machine." does not say what was found. Better: say that Hermes answers at another port of this machine, and offer it.
- machines/machine down: check that `hermes gateway start` really starts what listens on 9120.
- Cut-over is prepared: state/cutover.sh (tried in /home/user/lab/cut with state/try_cut.sh), pubspec.new.yaml (75 packages fewer), analysis_options.new.yaml (strict), ci.new.yml, CHANGELOG.new.md, README.new.md, CLAUDE.new.md. After it: `flutter pub upgrade`.

## 11:52 — reports of the screens: machines a6940a, routines a9ac04, settings ae3cd9, welcome+talk a29313 (all done; `state/report.py <id>`)
### Contract (fc_client, fc_runtime, fc_phone) → one agent after client:chat, approvals, energy ("contract-2")
- [ ] MachineInfo.address, MachineInfo.timeZone; Fleet.move(order), Fleet.readdress(id, address) (until then a suggested address opens AddMachine).
- [ ] RoutineBook.restore or soft delete → Undo instead of a question.
- [ ] signInAgain/examine: say which ways of signing in a Hermes offers.
- [ ] FakeRoutineBook: nextTrouble + gate (test/features/routines/flaky.dart wraps today). FakeStorage.usage(since).
- [ ] fc_runtime exports config_schema (advanced_fields.dart imports src with an ignore) and CronExpression/zones (two cron parsers now: lib/features/routines/schedule).
- [ ] fc_phone exports HealthMetric, ContactField. Titles of the settings schema are English only (Advanced page) → decide: Advanced stays English? Better words by path.
### lib/host, lib/local, boot (check after boot)
- [ ] notices ask notifiesAbout(preferences, machineId) (lib/features/machines/notify.dart); settings.lockScreenContent; privateScreen → FLAG_SECURE / iOS cover.
- [ ] speech reads settings.voice.{id,speed,language}; chat honors settings.voice.readsAloud; Speech.isInTalk (screen on, audio session), breaks BEFORE listening completes, say() queues without gaps.
- [ ] gateway.port / openclaw_port / peer_api(_port) changed → listeners restart, GatewayStatus.ports updated.
- [ ] PhoneSettings.set(path, null) resets; after eraseEverything the runtime is usable again; bringBack asks for a restart; Outside.pickFiles gives a path; wrong backup password → TroubleKind.rejected; Notices.isOff per Android channel.
- [ ] PhoneReady.movedIn from the migration report until welcomed; default model when the first account is connected; WelcomeCover while preferences.isWelcomed is false.
- [ ] a routine whose result goes to "telegram" (bare channel id) reaches the owner's chat there.
### Look
- [ ] FcChip on Apple: selected differs by color only (weekday chips) → shape cue. Controls of the talk are flat circles, not glass. Welcome title at 200 % fills the first screen. "New routine" button covers a row at 200 %.
- [ ] About: orb with emoji; use the winged orb of Welcome.
- [ ] Machine list bare with one machine; iPad: Settings marks no row for "Who can use this phone" opened directly. Steps/CopyLine/LinkArt/PageHead in lib/features/machines/parts → lib/app/parts or fc_design if others need them.
### Tests
- [ ] test/app: 6 failures: shell_test (2 look for stub texts, inbox count finds 2 labels, "every page and every cover opens" crashes in ChatsSliver chats_page.dart:83), home_bar_test "the settings are not there twice" (LateError), cards_test "a long file leaves room".
- [ ] TestApp.pump(locale: 'ar') mirrors nothing while only English exists → harness needs a text direction; test/features/chat/access_test.dart uses it.
- [ ] sample_phone.dart: 192.168.1.34 on wlan0 has isPrivateNetwork true (= VPN) → false. sample routine "backup": nextRunAt 3:00 local but cron 3:00 Berlin.
- [ ] whole fc_design test run (choice_apple.dart, page.dart, bare_page.dart, voice_view.dart changed).

## 14:50 — after the usage limit (window 14:46–19:46; wake-up 19:50 = trig_01JbZ4wkfKdGCGMoPccLiUNf)
Resumed with SendMessage: boot aa804c6, approvals a577d17, energy af9071a, client-chat a969ee9, migration review a96d4ca, android a7c7d27, docs a0c8ddc, screens chat a0b4ecd, chats a3afc09, agents a850b19, accounts a4f55ff.
New: rev_machines, rev_settings (briefs/review-screens.md).
Then: S1 chat; S2 chats+inbox+search+routines; S3 agents+accounts+services+channels; native-2; review-client-chat; contract-2 (to write); leftovers.md; looks ×2; interaction; swift; kotlin; security; conformance ×2; l10n ×19.
Helpers: native assets bbuj243x8, cleaner b2e9xtbn7 (both end ~16:47).

## 15:00 — report accounts+services+channels (a4f55ff, done)
### contract-2
- [ ] fc_runtime ProviderView: summary, key hint, local/free/signed-in (features/accounts/companies.dart and label parsing stand in).
- [ ] fc_channels exports slackAppManifest (guide_steps.dart imports src/ with an ignore).
- [ ] Channels: names (not only ids) of owners, people and groups; per group its own agent, allow list, on/off (the page has only "Only when mentioned"); owners/people/groups can be removed but not typed in.
- [ ] Services: tools of one service (agents.tools filtered by toolset mcp-<name> today).
- [ ] FakeChannels: Telegram's field is "token", not "bot_token".
### local/host (check after boot)
- [ ] Services.save without credential and Channels.save without secret keep the stored one; null in settings removes a key; Accounts.modelsOf cached; cancelling the signIn stream ends the browser sign-in.
### look
- [ ] assets/providers/groq.svg draws "Chevron" (wrong company) → delete; Signal mark reads as a black disc on light glass; fc_design: large title cut at 200 %.

## 15:12 — new briefs (not launched): review-host.md (parts A and B; after boot), app-e2e.md (after boot + client:chat + cut-over; the whole app on Linux), app-performance.md (after e2e), contract-2.md (after leftovers), leftovers.md (after approvals + energy)
New and finished: tool/upstream.dart + tool/upstream/ + .github/workflows/upstream.yml + docs/architecture/upstream.md + test/tool (8 tests).
fc_gateway test/hermes/wire/turn_test.dart: two approval tests fail because approvals now carry `tool_name`, `covers` → approvals agent.

## 15:20 — report energy (af9071a, done; `state/report.py af9071`)
- [ ] App: EnergyState is not used by the UI: haptics while streaming and blur stop from the saver level down (docs/architecture/energy.md says so); `limits.prefetches` has no user. → perf agent (briefs/app-performance.md) or contract-2.
- [ ] Routines pages: `runtime.cron.waitingFor(job)?.text` / `waiting_reason` over Hermes: say why a routine waits. This phone page: `runtime.energy.state.reason.text`. → contract-2.
- [ ] fc_client/lib/src/hermes/chat/transcript.dart asks for 16,384 characters per tool result: a smaller value saves most of what a long chat costs over the network (500 messages: 184 KB). → review-client-chat.
- [ ] mcp.dart 493 lines, local_cron.dart 471 → leftovers point 16.
- fc_core: `IoMessageSocket.connect(pingInterval:)` became `keepAlive:`; `ReconnectBackoff.cap` mutable; `ClawRuntime.energy`, `CronService.waitingFor`; status kinds `empty_battery`, `overheated`.

## 15:25 — report review of the migration (a96d4c, done): sound; 7 defects fixed; 60 tests. 388 homes with 83,500 messages compared with the real classes of v1; 12 kills, 7 full disks.
- [ ] `MigrationPostponed(unexpected)` returns at every start → way on for the user (in briefs/review-host.md part A).
- [ ] v1 ran "0 9 * * 1" every day, v2 on Mondays as written: only the doc says so; tell the user in "What moved in" (welcome: moved_in) when such routines exist? (small)

## 15:40 — report docs (a0c8ddc, done; `state/report.py a0c8dd`). Guides written and tried against hermes 1.0.6 / openclaw 2026.12.21 on loopback.
- [x→rev_machines] lending page offers camera, photos, motion, notifications… to Hermes machines, but Hermes only serves calendar, reminders, contacts, location, health, alarms, shell (Device Access) → do not offer what cannot be used; missing plugin only logged → say it.
- [ ] A routine's refused tool says "allow it for this routine in its settings"; the editor has no such setting → leftovers (runtime text) + routines page (setting per routine).
- [x→rev_machines] "Check this phone" opens This phone, which shows nothing about battery restrictions.
- [ ] OpenClaw TUI/Control UI say "openclaw devices approve" although the phone approves → conformance-openclaw: which texts of ours can say it (error details, close reason)?
- [ ] send_message's description names WhatsApp, which the phone does not have → leftovers.
- [x→rev_settings] Advanced cannot set map settings (providers.<id>.context_window, approvals.tools); no other screen for the context window.
- [ ] Own Ollama becomes a custom provider: its native API (context window, capabilities) is never used → detect Ollama when a server is added (fc_llm/fc_runtime + accounts page).
- [x→rev_machines] `hermes webapp register --lan/--public-url` in the find guide needs a Nous account.
- [ ] `hermes -z` against the phone: invalid_params → conformance-hermes.
- [x→android] scripts/build-proot.sh writes to src/main/jniLibs from termux/proot master; the binaries are in src/full/jniLibs at 60df4f2a; SHA hint stale.
- [ ] CI: `dart run tool/reference.dart --check` → ci.new.yml (done by me).
- [ ] README/pubspec/CHANGELOG at the cut-over.
- [x→rev_accounts] context window of an own server on the account page (message sent 15:46).
- [ ] agents/asking_page.dart ("When it asks"): `approvals.tools` (allow/ask/deny by tool name or pattern such as `calendar_*`; counts for all agents of the phone → say so; strictest wins) → reviewer of agents.
- Advanced gets a raw editor for map settings (rev_settings).

## 15:50 — report approvals (a577d1, done; `state/report.py a577d1`)
- [ ] lib/host/notices/ask_texts.dart `_whole`: add `?ask.site`. Merge the runtime's `sender:<requestId>` notice with the app's own SenderNeed notice (lib/host) → review-host A.
- [ ] lib/app/look/abilities.dart: lending cards use the finer deeds (addEvent, setAlarm, answerNotification…).
- [ ] Telegram: "[Forwarded from X]" is part of the text, not marked untrusted (telegram_updates.dart:123) → leftovers.
- [ ] Texts of the cards of phone tools and built-in tools are English in every language, dates too → briefs/card-words.md (fc_phone), leftovers point 7 (runtime).
- [ ] fc_client histories_test: 2 failures → client:chat in work.
- approvals: `HostToolProvider.describe/turnEnded`, `ActionFacts`, `ApprovalAsk.content/site`, `ShellExecutor.placeName`.

## 16:05 — report app-chats (a3afc0, done; `state/report.py a3afc0`): chats, inbox, search. 268 + 306 tests.
- [ ] (security) lib/local/api/connections.dart decidePairing takes no powers; the card calls setPowers right after: for a moment the app has everything → decide with powers (gateway + local + card).
- [ ] ChatSummary: a failure with its time (chat in the background failed → Updates) → contract-2.
- [ ] fake_machine openChat with an unknown agent creates doubles; OpenClawFeed.loadMore can return an empty page; sample AskItem(id:'ask') differs from ask.id; FakeFleet.chats never loads past the first page; previews keep Markdown (real ones too?) → contract-2.
- [ ] LendCard differs from design.md (three buttons) → review of cards / rev_machines.
- [ ] Inbox follows the routines of all machines once visited; opens a chat for 3 s after each answer to learn who answered; new request in the open inbox not announced to screen readers → review chats.
- [ ] iOS: line below the last row of a section; accent-colored x in recent searches → look_ios / review chats.
- [ ] ChannelView.detail, RoutineRun.summary/error, Routine.lastError are shown as they come → must be sentences for people → owner-texts.

## 16:15 — report android (a7c7d2, done; `state/report.py a7c7d2`, handover progress/android.md). Both editions build (debug, release, bundle); play release APK 66 MB, full 35 MB.
- [ ] all agents have the same face in notices, share sheet, icon menu: `orbColors` in NoticeAgent + NativeShortcut → native-2.
- [ ] notifications of other apps: offered only in `full`, the `play` manifest has the listener → decide (below).
- [ ] SCHEDULE_EXACT_ALARM (both) and ACCESS_BACKGROUND_LOCATION (full) have no use → remove, with watchRegions on both platforms → native-2.
- [ ] sandbox (PRoot) is no wall against an attacker: docs/architecture/{runtime,security}.md must say so; commands there run without asking → review-security.
- [x→leftovers_gateway] approval answered through a messenger on the same phone by an agent that operates the screen.
- [ ] no caller: authenticate, watchRegions, recentExits, dismissThread, stopBackgroundJobs, terminal calls → native-2 removes what nobody needs.
- [ ] docs/release.md section 8: prominent disclosure if play keeps notification access.
- [ ] CI: check-apk.sh, Kotlin tests, lint, sandbox-conformance.sh → ci.new.yml.

## 16:20 — report rev_device (a5a6dd, done; `state/report.py a5a6dd`): 17 defects repaired; test/device 258, fc_phone 736.
- [x→boot] PhoneTools gets no `media:` (MediaService of the runtime) → pictures of pages and screens point into the temporary folder; same `WebAddresses` for deviceTools and browserTools when home hosts are allowed.
- [x→native2] DevicePermission.limited (photos), reminder by id, openApp without a control session (`Apps.opensAlone`), alarm words in Swift only English, composer reports failed instead of background.
- [ ] play_url: redirects followed by the player are not checked → leftovers/security.
- [ ] Player holds its lock up to 30 s while loading; PhoneOnDevice.close() does not close web views; deleting web data of an agent that fails is never tried again (lib/boot/core/deleted_agents.dart); list of protected apps twice (Kotlin, Dart) → review-host A / native.
- [ ] cut-over: image_picker_android as a direct dependency with useAndroidPhotoPicker = true (cutover.sh patches the photo picker already: check).
- [ ] docs: writing health data stays off on Android.

## 16:30 — report rev_settings (abf2c3, done; `state/report.py abf2c3`): welcome, talk, settings. 598 + 53 tests (private copy).
- [ ] No link to a privacy policy in the app (stores ask for it) → which address? look at version 1.
- [ ] Welcome should offer to restore a backup on a new phone → contract-2.
- [ ] Keys for Brave and Tavily (web search) have no place in the app → contract-2 (page Web search in Services or Settings).
- [ ] Speech: list of languages of the recognition is missing in the interface ("Language you speak" lists voices) → review-host A.
- [ ] App killed in the middle of "Delete everything" can start with an empty Chats instead of Welcome → review-host A.
- [ ] `accountsPhoneBrokenText` may state a cause nobody knows → rev_accounts.
- [ ] "AI provider" on the Meet step always adds an account even if there is one → contract-2.
- [ ] Joining drafts exists twice (chat/composer/draft_desk.dart, talk) → contract-2 / simplify.
- [ ] Advanced rows have a switch and an arrow (two targets); at 310 % single long words break in rows → look reviews.

## 16:50 — report rev_accounts (ad8a6e, done; `state/report.py ad8a6e`): accounts, services, channels. 290 tests (private copy).
- [x] context window of own servers on the account page. [x] privacy policy: docs/privacy.md, linked in Privacy (mine).
- [x→leftovers_runtime] connectOwn(id:) keeps the account when the address changes (then lib/features/accounts/move_server.dart can go); a real check of an account; ProviderView billing page/key hint/signed-in; paste the redirect address when the browser does not come back; a local server saved with an empty key field is verified without its stored key; tools per service; redactSecrets does not know `xai-`.
- [x→leftovers_gateway] codes for problems instead of English sentences (screens match text now); slackAppManifest; "Remove webhook" → "Take the bot over"; names of owners, people, groups.
- [ ] FakeChannels: the field of Telegram is called `token`. fc_design could export announceOnApple (lib/app/parts/announce.dart is a copy).
- [ ] No pictures yet of long German/Finnish/Japanese, bold text, high contrast, reduced motion, foldables, split screen, keyboard → review-interaction + look reviews.

## 17:00 — report rev_machines (a11030, done; `state/report.py a11030`): machines, this_phone, lending. 356 tests.
- [x] docs/connect.md corrected (names in Hermes Desktop, admin, HTTPS steps).
- [ ] test channels/pictures_test "telegram guide and a refusal, huge text": one ScrollController on two positions (seen once in the shared tree).
- [ ] test settings/pages_test "the privacy policy opens" (mine): row not found.
- [ ] fc_design: a banner button whose label needs two lines touches the lower edge of the banner → look.

## 17:05 — report leftovers_gateway (aa1672, done; `state/report.py aa1672`): all points. fc_channels 544, fc_gateway 592.
- [ ] lib: use `ChannelView.fault/faultDetails/names`, `ChannelField.isSwitch`, `slackAppManifest`; `Trouble` must carry `ChannelFault.of(refusal)` (troubleOf and lib/local/node/channels.dart drop refusal.data) → contract-2.
- [ ] security: (a) the browser tool could press "Allow" in a web messenger where the owner is signed in and allowed that site for good; (b) a gateway client in a browser on the same phone that may administer could change the approval settings → review-security.
- [ ] owner_texts: `onlyForApp` in question_texts.dart; NodesTool.describe sentences.

## 17:20 — report leftovers_runtime (abc3af, done; `state/report.py abc3af`): all points; fc_runtime 1451 ×3 seeds.
- [ ] lib: accounts (id for own servers, check, billingUrl, pasted address), data state full/damaged + copyTo, routines (unread, cancel, lastChange, allowInRoutine), "Choose an agent" for a messenger with agent '', tools of a service → briefs/wiring.md.
- [ ] fc_client Routine does not read unread_count, changed_by, changed_at; run can be cancelled → contract-2 / rev_routines.
- [ ] fc_channels test/core/approvals_test.dart expects an older sentence → owner_texts (live test already adapted).
- [ ] fc_client histories_test seed 471 → client:chat.
- [ ] billing addresses of Ollama Cloud, Bedrock, Anthropic from memory; not opened.
- [ ] after owner_texts: `dart run tool/reference.dart --write`.

## 17:30 — report boot (aa804c, done; `state/report.py aa804c`): the whole app works in one process in a test (welcome, account, chat, approval, kill and start, a real Hermes client). 650 tests in a private copy.
- [x] messages sent: phrases → owner_texts; "Answered on another device" → client:chat; manifests → native2; bare telegram → conf_hermes.
- [ ] fc_design chat/composer/round_button.dart:130: easeOutBack overshoots into Interval → clamp; `RenderOwnLayer` asserts if turned off before its first paint (me).
- [ ] fc_gateway auth/client_store.dart `importKey` instead of the SQL in lib/local/node/old_key.dart → review-host A.
- [ ] No page uses `Nearby` (machines found on the network) → contract-2 (Add a machine).
- [ ] PhoneBroken pages do not show how many MB are missing → wiring/review-host.
- [ ] This phone, added again as a machine on the network, is not recognized as itself for lending → contract-2.
- [ ] No setting for the allowed hosts of the home network for the agents' browser → contract-2/settings.
- [ ] The fleet has no way to rest idle machines when memory is low → app-performance.
- [ ] Usable again right after "erase everything"? → review-host A.

## 17:40 — report app:chat (a0b4ec, done; `state/report.py a0b4ec`): 366 + 200 tests.
- [ ] fc_client outbox_store.dart does not store Trouble.question: after a restart "Try again" agrees to a cost nobody sees → contract-2 (security relevant).
- [ ] talk.dart: a tap at TalkRest.notSent agrees to such a question unseen → rev_chat.
- [ ] drafts keep only the path of picked files, TemporaryFiles deletes after a day → contract-2 (copy as the outbox does).
- [ ] Listening says no reason when it ended without words (`obstacle`) → rev_host.
- [ ] ChatDetails has no origin, channel, last use, archived → contract-2.
- [ ] fc_gateway turn_errors.dart sends the provider id as provider_label → conf_hermes.
- [ ] Fakes: FakeMachine.openChat with unknown agent; AskItem ids in sample_chats differ from ask.id → contract-2.
- [ ] Location missing in the plus menu of the composer (Outside has nothing for it) → decide: leave out (README/design.md) or add.
- [ ] chat: question below its buttons (order for screen readers), repair forgotten when the chat closes, menu of a message is a flat target (44x4) for screen readers, at 200 % the button to the end covers text → rev_chat.

## 17:45 — report parity (a48c98, done; table audit/parity.md)
- [ ] 1 attachments text/* and PDF unreadable for most models → briefs/media.md (now).
- [ ] 2 voice notes of messengers no longer turned into text → briefs/media.md (now). Spoken answers → roadmap.
- [ ] 6 image_generate gone (still named in tool_round.dart:23, deeds.dart:198, legacy_tools.dart:20, runtime.md:218) → briefs/media.md (now).
- [ ] 7 "Replace key" keeps the old key as a reserve (security: a leaked key stays in use); several keys per account not shown → wiring.
- [ ] 8 MCP by command and old SSE transport gone → CHANGELOG. 9 Office files: reading → media.md; writing → roadmap. 5 live voice → roadmap. 10 agents by talking → roadmap/CHANGELOG.
- [ ] app lock (Face ID / fingerprint): `authenticate` in fc_native has no caller → decide: yes, after the cut-over (briefs/app-lock).
- [ ] README/CHANGELOG corrections of the report → me.

## 20:30, from rev_chats (chats, inbox, search; finished)
- [contract2] `ChatSummary.failedAt` (set when the last turn ended in a failure, null after a later message or success; ==/hashCode, store, Hermes/OpenClaw/gateway rows); then the inbox passes `ChatUpdate(chat, failedAt:)` from the first page of `fleet.chats` to `collectUpdates(chats:)` while it is shown (page part is ready and tested).
- [contract2] fc_client: keep the fate of a settled request on the machine (OpenClaw `_settled` has decision and resolvedBy), so that a chat never has to be opened for it.
- [contract2] archiving on OpenClaw is not optimistic: the row comes back for a moment after the swipe.
- [contract2] ChannelView.detail, RoutineRun.summary/error, Routine.lastError must be sentences for people on every machine; the inbox shows them as they are.
- [contract2] samples: AskItem id 'ask' vs ask.id; FakeFleet.chats never loads past the first page.
- [looks] "More" buttons in rows of accounts, agents, channels, this_phone are accent colored on iOS: `quiet: true`.
- [looks] LendCard has three buttons, unlike design.md. A UUID request code wraps in the middle of a group on the pairing card.
- [looks] `agentOf` of lib/app/look/agent_look and the nullable one of routines: merge.
- not checked: 310 % text, foldable, split screen, keyboard and pointer, long languages.
- delete: packages/fc_design/test/dbg2_test.dart, packages/fc_client/test/timeline/dbg*_test.dart (leftovers of others)

## 20:36, from native2 (finished)
- GitHub must confirm: LaunchScreenTest.kt, lint with the new icons, sizes of the APKs of the real app.
- PDF text: Android 8 to 11 only pictures of pages (agent says so); Android 12-14 needs extension 13.
- 20 languages are offered in locales_config.xml and in the iOS project; lib/words/arb has only English until l10n is done.
- build/app/outputs/flutter-apk holds four stand-in APKs (400 MB); a safety check refused their deletion to the agent: not to be done by another agent or by me; tell the user.
- cards_over_the_wire_test expected the old wording of "Always" (changed since); whole_app_test failed once with a cancelled socket under load, passed later: watch it on GitHub.

## 20:47, from media (finished): files, voice notes, pictures
- [voice] iPhone: write down voice notes on the phone (SFSpeechRecognizer), Ogg/Opus → CAF.
- [wiring] two rows on the page AI providers (stt.*, image_gen.*).
- Live view: words of a voice note appear only when the chat is read again (no event in the protocol).
- With real accounts only: each provider once for sound and pictures; xAI with several source pictures; recognition on an Android phone. xAI docs show api.grok.com now, we use api.x.ai.

## 20:50, from rev_routines (finished)
- [contract2b] A real kind "only when I start it" in fc_runtime and RoutineDraft instead of a paused routine with cron 59 23 29 2 *; repeat limit / end date in RoutineDraft; gateway cron_view.dart reports `missed` as failed/error → skipped; time zone of the machine (MachineInfo.timeZone, AppFacts); Hermes sends no waiting reason.
- [contract2b] `removeRule` announces only the tools of the catalog. The agents' AskingPage lists the rules of routines without saying that they belong to a routine → review of agents.
- [contract2b] Tools that are only private (location, activity) are not offered to the model in a routine → no refusal shows up: say it in the editor or offer them.
- sample "backup": 3:00 local vs. 3:00 Berlin. Two features have the same private `_open` for https links → lib/app/parts.
- cannot be said even with a formula: last day of the month, first Monday, 7:30 and 19:00 in one routine, start day for every 2 weeks, hours over midnight.
- An existing routine whose interval is changed shows no "Next". The lateness note is long on a small phone. At 310 % long words break inside in narrow rows.

## 21:15, from owner_texts (finished)
- fields of our own on the wire of Hermes (waiting_reason, waiting_kind, unread_count, changed_by, changed_at, unread): documented in hermes.md under "Routines/Ours": they stay; the rule in CLAUDE.md ("never invent a field") must say that additional fields which other clients ignore are listed there. [final docs]
- rules already allowed keep the language in which they were stored; Discord/Telegram menus change at the next connection; sign-in pages of the gateway use the phone's language, not the browser's (could use Accept-Language when that language exists).
- seen only in his copy: secrets_test "one that never answers…", erase_test "the app can be used again at once", first_words_test "files that were damaged can be shared, once", pages_test "damaged chats can be given to somebody": green on GitHub? check.
- first real iOS pictures: large titles look widely spaced (letterSpacing of the system font may be applied twice) [looks]

## 21:25, from rev_host (finished): struck out: migration a-d, way on after MigrationPostponed, importKey, ask.site, sender notice, Listening obstacle, usable after erase, killed in the middle of erase, decidePairing powers, port changes
- "Language you speak" lists voices; a real list of recognition languages needs fc_native (Android 13+ checkRecognitionSupport; iOS SFSpeechRecognizer.supportedLocales). [voice?]
- Restored backup with a damaged database inside replaces the good data: quick_check from fc_runtime before the exchange. [small, runtime]
- A share while no agent answers for 30 s is lost (low). Chat deleted elsewhere while awaited keeps the list open in background (low).
- Not examined: UI work > 4 ms (perf), disk full at every single write.
- (done) docs/device-checks.md: one ordered list of 54 steps, only what tests and emulators do not prove.
- The player's lock while loading, web views at PhoneOnDevice.close() [lib/device]

## 21:31, from security (finished; all written in docs/architecture/security.md)
- [to do, important] Data can leave inside a web address without a card: ask when private data AND text of strangers are in the turn and the address is new.
- [review-kotlin/review-swift] copied keys: mark as sensitive (Android 13+ ClipDescription.EXTRA_IS_SENSITIVE), iOS localOnly + expiration.
- [applock, sent] errands only for windows with a result; notice buttons behind the lock; owner again before a new key, a backup, delete everything.
- [later, documented] PRoot hardening (not dumpable), MCP readOnlyHint believed, machines without encryption known only by address, overlays on Android 8-11, sign-in over HTTP can ring 3 times in 5 min.
- people who may write (messengers) get the memory in the prompt, the workspace and the sandbox without a question: documented.

## 21:36, from contract2b (finished)
- struck out: all [contract2b] lines above except: AskingPage of the agents does not say which rules belong to a routine [review agents]; an existing routine whose interval is changed shows no "Next".
- "A phone added again as a network machine is not recognized as itself for lending": needs the address in Machine [contract2a].
- real Hermes: a by-hand routine is a paused job for 29 February; resuming it there switches that date on (documented).
- not verified: web.local_hosts from the setting to a page the browser opens [e2e].

## 21:50, mine
- [at the very end] Hermes main moved by 903 files within a day (03c5a0cd of 26 Dec → 334747f4 of 27 Dec); wire: only `hud_origin` (optional, announced in gateway.ready; clients drop it for gateways that do not announce it: we are fine). OpenClaw 3932cdab → 61da5b7b: new methods sessions.forceKill, usage.account. → move both labs to the newest commits, run conformance once more, set the new commits in docs/architecture/upstream.md (or wherever tool/upstream.dart reads them).

## 21:55 — all older points above were compared with the code (workflow wf_619c55d2-356; `python3 -I S/state/open_result.py <words of the part>` shows the results)
What is still open was given to: finish_core (briefs/finish-core.md, agent a3192471104ef45c4), finish_wire (briefs/finish-wire.md, agent a05b9419198996e72),
finish_settings (briefs/finish-settings.md, NOT LAUNCHED: after wiring ends), contract2a (three inbox points by message). Ideas for later, not done: end date of a routine, last day of month / first Monday / two times a day /
hours over midnight, Accept-Language of the sign-in page, Office files (README roadmap: add), 310 % text and long languages to look at (look reviewers).
Every section above this line can be ignored from now on, except the doubtful points in the results.

## 21:58, from wiring (finished): needs given to finish_settings (points 14, 15). Not verified: real Brave, Tavily, Slack, Discord; a really full disk; dictation permission on a phone.

## 28 Dec 00:56, voice finished. Points for reviewers of Swift/Kotlin: (done: Native.hearing.cancel gives up a recognition on both platforms, and the next recording begins); iOS error 1110 "No speech detected" undocumented; `languages()` of hearing is being added by finish_core, "works offline in this language" needed by finish_settings. Never proven: a signed IPA with check-ios-app.sh; speech recognition on iOS at all. flutter_inappwebview is pinned to 6.2.0-beta.3 (6.1.5 has no Swift package): say so in the final report/docs/release.md.

## 28 Dec 01:08, rev_chat finished. Open:
- lib/features/inbox/outside_parts.dart does not use AnswerGuard (double tap allows the next one) -> finish_settings or review-interaction
- fc_hermes SocketDialer._mintTicket: unhandled SocketException "Connection attempt cancelled" while the client closes (once, whole_app_test) -> finish_wire
- design.md: "location" in the plus menu, take the word out -> finish_settings
- Chat polish (new brief): voice messages as file rows without waveform/playing in place; copy button of long code scrolls away; target 34 at the outer side of the row under a message; title shows a chevron though it opens a page; WorkPause.detail not shown, short notices no markdown; composer.dart 430 lines

## 28 Dec 01:22. app:agents, client:chat, security finished.
### From app:agents (contract)
- lib/local/api/agents.dart: Memories.size counts 1 character between entries, the runtime 3; writeDocument without a base revision (pass the base, refuse with `changed`); TrashItem without agent id (undo by kind and name); lib/local/node/trouble_of.dart:129 "not text" and a real refusal are the same kind
- fc_runtime skill_scan.dart:30 findings not through say(); SkillInfo.unavailableReason without a key; skill_library.dart:97 hides dot files that the check warned about
- docs/architecture/design.md: rules for all agents; a text field in an English app does not turn right-to-left for Arabic; on Android a notice can cover the menu of the add button
### From client:chat -> review-client-chat (histories 39, 225, 395, 1147, 2269, 2403, 2457 id changes; 1539, 2689, 2761 twice; 957) + gateway: settled events do not say who answered; nothing tells that a note was read or stored after a stop; a turn stopped before any text leaves no row; tool rows lack is_error; compaction rows are plain hidden (row_kind compaction); agent.step only with the first output; fc_hermes withdraws requests not repeated after a reconnect without an event; pending_steer of the reference is read by nobody; settled requests disappear when a chat is opened again; FakeChat.answer(ask, null) shows answered; five files over 400 lines; docs/architecture (hermes.md) of the timeline
### Security gate done: what still gets through is written in security.md
## 28 Dec 01:32 (since-version-1 document)
- [ ] security agent (ac1baf8d337ac04a4) resumed: commands to the home network ask; tests for S-08, S-11, S-15.
- [ ] docs/architecture/hermes.md:101 and openclaw.md:68: conformance tables empty -> conf agents fill them at their end.
- [ ] fc_openclaw node_events.dart: node.presence.alive, notifications.changed and others are defined, nothing sends them -> finish_wire: send where the reference app does, or delete.
## 28 Dec 01:35 (translators)
- [ ] routinesOnMonthDays: a list "1 and 15" followed by a word for day reads badly in Japanese/Chinese/Korean: give each number its own key (routinesDayOfMonth) before joining. routinesEvery stands alone beside a unit; routinesEveryHoursAt ":05".
- [ ] After all languages: a second reader per language (long sentences, permission cards, consistency), old/missing texts, native strings.
- [ ] devices (when its points 1-3 are done): a chapter "moving in" with data of version 1 seeded into the app folder of the emulator (adb root on google_apis images).
## 28 Dec 01:46, applock finished (everything of the lock is in the tree)
- [ ] whole_app_test "from the first start…" expects the lobster face, gets null: repaired by me in fc_client agent_book.dart (a read asked for during a read) -> see it green.
- [ ] settingsLockNote changed at ~01:40 and noticeKept/noticeKeptText are new: languages finished before 01:45 (de has the first) must have them -> second readers.
- [ ] Siri and shortcuts start a routine while the app is locked, a button "Run now" in a notice would not (there is none): documented in security.md.
- [ ] A typed answer to a question behind the lock becomes a message in the composer, not the answer of the card (fine for now).
