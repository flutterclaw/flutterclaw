# contract2a (machines, chats, outbox, inbox, search, accounts, channels)
Tools: scratchpad/contract2a/env.sh (PATH, TMPDIR, cd fc_client).
READY 21:34 first slice (outbox question, drafts keep files, failedAt), taken in already.
READY 01:54 packages/fc_client/{lib,test} without lib/src/timeline and test/timeline (fates of requests, row_patch, OpenClaw optimism, readdress/move, schema v3 of client.db, MachineInfo.address/signInWays, TroubleKind.thisPhone/otherMachine, ownPorts, ChatDetails.summary, fakes)
READY 01:54 lib/features/{inbox,machines}, test/features/{inbox,machines,search}, test/support, docs/architecture/{security,design,openclaw}.md, lib/words/parts/{machines,trouble,inbox}.arb + es, lib/words/trouble_words.dart
READY 01:54 lib/features/chat/{chat_page,chat_details_page,views/read_only_bar}.dart (chat_facts.dart deleted), test/features/chat/chat_page_test.dart
READY 01:54 small edits elsewhere, all needed by the lines above: lib/app/{pages.dart,navigation/cover.dart,services/app_services.dart,services/nearby_machines.dart}, lib/boot/{core/app_core,core/app_works,network/nearby,launch/link_reader}.dart, test/boot/network_test.dart
Not mine: fc_client/test/timeline/{histories_test,hunt}.dart fail while the timeline reviewer writes them.
Last Flutter run (inbox, machines, search, lending, boot after the change of the loopback check) waits for a slot: contract2a/tmp/f6.txt
