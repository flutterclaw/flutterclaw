Read /tmp/claude-0/s/995877524076/scratchpad/briefs/client-common.md first; it says what this is about. Your key is "client-chat".

You write the heart of the app: an open chat on a Hermes server, HermesChat implements ChatHandle, and the machinery that turns the protocol into a Timeline.

## Timeline (lib/src/timeline/**, without any dependency on a connection)
A pure, incremental reducer: rows of a transcript page, a snapshot, and events go in; List<TimelineItem> comes out.
- Rows between two messages of the user form one turn: Work (tool calls paired with their results by id, thoughts, interim texts, helpers), then the AgentReply. Everything that is not the last text of a turn is interim. Pictures and files a tool made
  or the reply mentions (MEDIA: tags, markdown images of the machine, attachment references) become ChatFiles that load through the machine's REST interface. Hidden rows stay hidden. A page can begin in the middle of a turn: loading
  the older page completes the same Work item, it does not add a second one.
- A turn that is finished must look exactly like the same turn loaded again: same items, same ids, same order. Write a property test: for many generated and recorded turns, the items after the live events equal those built from the rows the
  server stored (allow only what the server does not store, and list it).
- Live text: SegmentAssembler of fc_hermes solves order and holes; a segment that turns out to be interim moves into the Work item without the screen blinking. Reasoning goes to Thought.live.
- Events the reducer does not know are ignored. Events of a turn that is already over change nothing. A reconnection in the middle of a turn continues the same items.
- Ids: from the submission id for messages written here, from row ids or message uids otherwise, and from the turn and call ids for work. Think hard about the moment a live item gets its row id: the item keeps the id it had, and
  the same row loaded later finds that id again (also after a restart, through what the memory keeps).
- A chat with 5,000 rows, loaded page by page: every operation costs in proportion to what changed. Benchmark: 2,000 events of a streamed turn at the end of such a chat in under 50 ms in total.

## HermesChat (lib/src/hermes/chat/**)
- Shows the remembered page at once (ClientMemory.page), then opens the session and becomes current without moving anything that did not change. Remembers the last page when the chat is left or a turn ends, not for every event.
- Several handles of one chat share one object, reference counted. isVisible sets HermesConnection.focusedSession and isAttentive and marks the chat as read.
- Sending goes through the Outbox (ports/outbox.dart); you write the ChatSender for Hermes (create with request_id, upload, submit with submission_id, queue) in lib/src/hermes/chat/hermes_sender.dart. Outgoing messages of the outbox appear at the end of the
  timeline; when the server's row or event with the same submission id arrives, the item becomes Sent and is the same item. While the agent works, SendMode.now steers (session.steer; if the server says that the turn has just ended, it becomes a normal prompt, never both), afterThis queues.
- stop, goOn (resume a held queue; continue after a step limit), takeBack, sendNow, edit (rewind to the row, then submit), regenerate, branch, decide, answer, setModel (some changes need a confirmation: see confirmToken; explain them as a Trouble or a CommandReply the app can
  show, and say in the report what the app must do), setEffort, compact, commands, run (every outcome of command.dispatch), suggestions.
- Failures: ChatFailure from the error surface of the server, with the kind that has the right remedy. canRetry is only true when the server says that nothing had an effect, or the user decides (Uncertain).
- Approvals and questions appear in the timeline where they came up and stay with their outcome, also when somebody else answered them. The same request can reach you as an event, in a snapshot and as a server request: it is one item.
- secret and sudo requests are questions with isSecret.
Give client-hermes what it needs to build chats: a constructor of HermesChat that takes the HermesGateway, the HermesApi, the connection, the memory, the outbox and the agent. Publish its signature in your first slice (progress file).
