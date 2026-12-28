Read /tmp/claude-0/s/995877524076/scratchpad/briefs/client-common.md first; it says what this is about.

You are an adversarial reviewer. The developers are gone; you own packages/fc_client/lib/src/{timeline,hermes/chat,openclaw}/**, lib/src/api/{timeline,live_text,chat_handle,files}.dart and their tests, and you fix what you find, with a regression test for each defect.
Do not trust reports or comments: prove. The briefs were /tmp/claude-0/s/995877524076/scratchpad/briefs/impl-client-{chat,openclaw}.md.
Try to make the chat show something wrong: a message twice or not at all, a reply in the wrong place, words lost or doubled at a reconnection, an item whose id changes (record all ids over a long random life of a chat: live, reconnect at any byte, snapshot, page older, close, reopen from memory, restart), a tool step that runs for ever, a request that
cannot be answered or is shown after it was settled, an approval sent twice or after the connection was lost, a steer that also becomes a prompt, an edit that destroys more than it should, a stopped turn that goes on. Generate such histories at random (seeded) with a model of the server and compare the timeline with what the server's transcript says; run many thousands.
If the gateway of this app (packages/fc_gateway, Hermes module, with TestRuntime of fc_runtime) works by now, run the same against it end to end; if the labs in /home/user/lab are free (ask nobody: check the progress files in /tmp/claude-0/s/995877524076/scratchpad/progress of the reviewers fc_hermes and fc_openclaw; use other ports and homes if in doubt), run one long chat against the real servers.
Measure: time per event at the end of a long chat, objects that change per event, memory after an hour of streaming. Look for work on the user interface isolate that takes more than 4 ms.
Then read all of it as a maintainer: duplication between Hermes and OpenClaw, dead code, needless abstraction, comments that say nothing.
Finish with "dart format", "dart analyze --fatal-infos" and "dart test" of the whole package and report the exact results.

News from the review of fc_openclaw (11:10), to be done or checked by you:
- `openclaw_asks.dart`, `_onEvent`: also take `openclaw.approval.resolved`; otherwise a request about the gateway's settings that was answered elsewhere ends as `AskOver` instead of `AskAnswered`. (`ApprovalKind.systemAgent` is new.)
- A `/btw` message and its answer never appear in the transcript, so a pending entry must not wait for them there. The answer is the text of the run (`RunState.sideQuestion` holds the question, event `ChatSideResult`).
- Tool calls of runs begun elsewhere now arrive too; after `/new` or a reset elsewhere `ChatLoaded` comes again.
- Texts of machines are shown to people: strip Markdown marks from the preview of a chat in the list (`**`, `#`, backticks, link syntax) where the machine sends them, for Hermes and OpenClaw alike, with a pure tested function.


News from the review of the fleet part (11:42); they concern files you own:
- `OpenClawMachine._running` stays set when the end of a turn is missed during a lost connection, so the machine never rests in the background. Hermes had the same defect; its fix is `lib/src/hermes/awaited_turns.dart`: consider one shared part.
- Deleting or renaming an OpenClaw chat by its temporary id after it was created does nothing (Hermes was fixed the same way: resolve the id first).
- OpenClaw chats deleted elsewhere while this phone was offline are never forgotten.
- `examineGateway` says "offline" also for a loopback address.
- `ListenedValue` exists twice: hermes/listened.dart, openclaw/openclaw_listened.dart. One is enough.
- `lib/src/testing/fake_chat.dart` (619 lines) accepts more in `takeBack` than the real one: a fake that says yes where the real one refuses hides bugs of the screens. Make them agree and split the file.
- A `NotSent` message tells with `mayHaveArrived` whether the server may have it already.
- For the rate of saving streamed text: `chat_drafts` and the timeline must not write to disk for every piece of text.
- Size on the network, from the energy report: a chat of 500 messages with large tool results costs 184 KB for the last 100 messages because `lib/src/hermes/chat/transcript.dart` asks for 16,384 characters per tool result. The chat shows a tool result folded: ask for little, and for the whole text when somebody opens it (what does the contract offer? `session.transcript`, `tool` texts by id); measure before and after.
- fc_core: `openWebSocket(keepAlive:)` replaces ping timers; `ReconnectBackoff.cap` can change.

# State of 28 December, 01:25 UTC (newer than everything above)
Your key: rev_client_chat. Read /tmp/claude-0/s/995877524076/scratchpad/briefs/finish-common.md as well: its rules about git, tests and the shared computer replace older ones. The points of "News from the review of the fleet part" are done (finish_client, notes in progress/finish_client.md), except the last three (rate of saving, size of tool results, check them). The developer's notes: progress/client-chat.md, and what they left open:
- **Histories that still show something wrong** (test/timeline/histories_test.dart, seeds of the phone's histories): an id changes: 39, 225, 395, 1147, 2269, 2403, 2457 (39, 225 and 395 are left out of the standard test by name); something is shown twice: 1539, 2689, 2761 (in 1539 a note was placed one round too late, `PageMerger._split`); 957 (a crash, a hidden turn, an unread note and a restart together). Find the causes, not the seeds; run at least 20,000 histories afterwards; no seed stays excluded.
- What the phone's own gateway does not tell, although our own client needs it (packages/fc_gateway/lib/src/hermes, packages/fc_runtime; look first what the reference sends in /home/user/nousresearch/hermes-agent and at our own fields in docs/architecture/hermes.md, "Ours"): settled requests do not say who answered; nothing tells that a note was read, or that it was stored after a stop; a turn that was stopped before any text leaves no row; tool rows lack `is_error`; rows of a compaction are plainly hidden instead of a notice; settled requests disappear when a chat is opened again; `pending_steer` of the reference is read by nobody. Repair in the gateway what the reference also tells, or where a field of ours helps without disturbing others; conf_hermes (ac3a139e91cc31584) works in the same gateway: tell them before you edit.
- packages/fc_hermes withdraws requests that were not repeated after a reconnect without an event. `FakeChat.answer(ask, null)` shows "answered" instead of "skipped". Five files are slightly over 400 lines.
- docs/architecture/hermes.md says nothing yet about how our client puts live events and stored pages together: half a page for the next developer (ids, segments, notes, what counts as the same).
Whole packages are tested on GitHub after each of the leader's pushes; run your own test files.
