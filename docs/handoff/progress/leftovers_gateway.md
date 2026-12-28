# leftovers_gateway (fc_channels, fc_gateway)
env: `. scratchpad/lg_env/e.sh` (paths, t = dart test)
DONE
- 9: telegram_receiver keeps fetched updates in the memo `updates.<bot>` and asks for more at once; tests in telegram_receive_test, telegram_end_to_end_test.
- 21: ForwardedMessage + MessageReceived.forwarded/shownText (Telegram, Discord, Slack); wrapped in promptFacts; test/core/text_of_others_test.dart.
- 5: exists (SenderDesk notice, NoticeKind.sender, inbox card).
- 15: exports slackAppManifest/slackBotScopes; ChannelField.toggle/isSwitch, ChannelSetup.isOn; fc_llm dev dependency instead of ignores.
- 19: ChannelView.names (id -> name) in fc_runtime catalog.dart, ChannelNames; empty secret keeps the stored one, null removes.
NEXT: gateway 18, 3, 4, 13, 16, then 17.
For leftovers_runtime: nothing needed. (config_schema groups.allow_from: missing = everybody, [] = nobody but the owner.)

## Screen control and approvals (security, done)
- fc_runtime: `screenToolset`, `ApprovalPrompt.isOnlyForApp`, `Principal.isOnThisPhone`, `PromptGate.screenTaken/screenReturned`; rule in LocalInteractions.approve. fc_channels: only "Deny" + words. fc_gateway: `Peer.isOnThisPhone`, `ClientRecord.principal()` is a method now.
- Screens may want: nothing (the app itself can always allow).

## Done since: 18 (renames, pin leaves no diff), 3 (/mcp offers what the platform supplies), 4 (test/sending_for_good_test.dart). NEXT: 13, 16, 17

## Done: 13 (Hermes: inbox.*, wake.status, shared_metrics.*, /api/messaging/platforms, limit 500; OpenClaw: 5 empty lists). NEXT: 16, 17
- 16 done: gateway token_store, admitted_client, reply_writer, sessions_start/session_calls; channels channel_environment. NEXT: 17 (seeds), finish, report.

## Now: problem codes of channels (request of the messengers screens), then finish
- Faults of channels: ChannelFault (fc_runtime/api/channel_fault.dart), ChannelView.fault/faultDetails, ChannelFault.of(refusal). For owner_texts: NodesTool.describe in fc_gateway has the new parameter (unused); its sentences are yours. NEXT: last suites, report.
- ALL DONE, report is being sent.
