# client-chat (timeline and Hermes chat of packages/fc_client)
READY 01:13 packages/fc_client/lib/src/timeline packages/fc_client/lib/src/hermes/chat packages/fc_client/test/timeline packages/fc_client/test/hermes/chat packages/fc_client/test/support packages/fc_client/test/e2e/support packages/fc_client/test/e2e/phone_chaos_test.dart packages/fc_client/benchmark/long_chat.dart
(new files since the line of 21:47: hermes/chat/{chat_view,end_reader,held_events,synced_chat}.dart, test/hermes/chat/older_server_test.dart, test/support/viewer.dart)

Done
- Timeline, Hermes chat, sender, open_chats.dart; both defects of the coordinator (answer from this phone, histories seed 471).
- Older Hermes servers: a message is shown once although they do not repeat its id; a reply goes on after a break.
- A note that nobody read before the turn was stopped: the last words stay the reply, and the next hidden turn is a turn of its own.

Open
- test/timeline/histories_test.dart leaves out three seeds (39, 225, 395) in which an id changes; 8 more fail in the seeds 600-2999: 957, 1147, 1539, 2269, 2403, 2457, 2689, 2761. In 1539, 2689 and 2761 something is shown twice until the rows are read again.
  1539: a note was placed one round too late, and a page that knows its place comes later. PageMerger._split stops at a note that is known; the steps before it would have to move.

Traps
- Behind a note only the agent goes on with a turn. A hidden prompt or a lost result there begins something new (RowReader.groupsOf, StretchList.isTurnOver, Stretch.goesOnIn say the same).
- The histories need admission ids in all events and the generation of a note, as both servers send them.
