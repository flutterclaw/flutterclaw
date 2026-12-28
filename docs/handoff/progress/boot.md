boot progress
- host (mine now): service with microphone during a talk, honest text (reachableText), refusal told (noticeUnreachable), isServed/isBusy/system Live, NoticeCenter.tell/expectReply, notifiesAbout per machine, agent id detour removed, notice_words.dart -> lib/words/parts/notice.arb. test/host, test/local, test/device all green 15:10.
- local (mine now): OldVersion object, old_key.dart, migration log forwarded, bringBack restarts by itself, erase can remove Linux, "Free up N MB".
- device (mine now): PhoneOnDevice.create takes files/sheet/pickers of the app, infoOf(), SoundDesk.isInTalk.
- app: FlutterClawApp(container:), AppNavigator.state, usualAgentOf(), words/boot.arb.
- boot (code written, analyzer clean): app_paths, core/{surroundings,app_core,app_works,phone_start,phone_parts,own_machine,late_loans,lending_rounds,deleted_agents,old_keychain}, life/*, launch/*, surfaces/*, network/*, errors/*, window/*, running_app, start_app, main.dart.
Next: tests test/boot/{launch,requests,surfaces,network,errors,reachability,lending,running_app,whole_app}_test.dart; lend_card settings page; default model; gateway.port restart; removal of leftovers.
Helpers: scratchpad/boot/bin/{an,ft}
15:36 test/boot/{support,running_app_test}.dart: 6 of 7 green; the Siri one waits for the Hermes chat of fc_client (open_chats.dart is still a stub, client-chat colleague). whole_app_test needs the same.
15:40 tests launch, requests, surfaces, network, errors green (32).
15:42 running_app_test 7/7 green (Hermes chat has arrived). Next: whole_app_test, windows/lending/deleted agents tests.
15:45 writing test/boot/whole_app_test.dart + model_server.dart (Live binding, real pages).
15:55 Found for the report: packages/fc_design/lib/src/chat/composer/round_button.dart _Symbol: easeOutBack overshoots into Interval, asserts in debug each time the send button changes its symbol (release: Interval clamps, harmless). packages/fc_design/lib/src/**/own_layer: assertion in debug if turned off before its first paint (only in tests with frames that are not drawn).
16:00 lending, window, old_version tests written, not run (tree of others is broken; private copy with boot/bin/snap.py, pt)
16:22 whole app (private copy boot/tree, bin/pt): welcome, account, first chat, half answer on screen work; tool, kill, remote client next.
16:30 Coordinator's extra points: (1) NodeMedia (lib/local/node/node_media.dart) + PhoneTools(media:), test in test/boot/wiring_test.dart; (2) one WebAddresses for deviceTools and browserTools (no setting for hosts of the home network exists yet); DeletedAgents keeps notes and tries again (test deleted_agents_test.dart); PhoneWebViews.close() + closer. To run.
16:48 test/boot/user.dart (Live binding helpers), first_words_test.dart, whole_app_test: reaches the approval card in the chat. Finding for client-chat: a card answered through machine.decide (AskCard, also inbox) shows "Answered on another device" in the open chat: AskBook must tell ChatAsks the choice.
17:05 wiring_test green (token of version 1 needs a $ref in config). whole_app_test: remote client connects, now reads listLive (open chats are not in listStored). running_app _greet waits for the navigator.
17:12 whole_app_test + first_words_test green (+3, private tree). Main tree does not analyze: HostServices.phrases (owner_texts, theirs to connect in lib/host/phone_host.dart). Final run in the private tree.
17:20 final run private tree: +641 -3; causes: probe in running_app_test (OSError, fixed), 2 in test/device only because the copy had old tests of native2. Next: rerun, report.
17:40 final run on a copy of the main tree at 17:25 (only PhoneHost.phrases added there): test/boot host local device app features/lending +650 all passed; analyze clean there, main tree 1 error (phrases). Only the report is left.
