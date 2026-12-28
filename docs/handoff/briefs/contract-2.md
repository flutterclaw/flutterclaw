Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it. Your key: contract2.

# Task: what the screens still miss below them
The screens of the app are written (lib/features). Their developers and reviewers named what the client and the shared parts cannot say or do. You close these gaps: first in the contract (packages/fc_client/lib/src/api, docs included), then in the Hermes and the OpenClaw implementation, the fakes (packages/fc_client/lib/src/testing), then in the screens, with tests at each level. Everybody else who works on fc_client has ended. Make additive changes; do not rename what exists.

1. `MachineInfo.address` (shown on the page of a machine; never with a key in it), `MachineInfo.timeZone` (schedules of other machines are said in the user's time: today the page computes them without it), the ways of signing in that a machine offers (`examine` and a known machine), so that "Sign in again" does not have to try the browser and fall back.
2. `Fleet.move` (order of the machines, kept) and `Fleet.readdress` (a machine got another address: the chats, drafts and rights stay; it must prove that it is the same machine before the key goes there). Machines page: reorder; the offer "Use http://studio.local:9120" changes the address instead of opening "Add a machine".
3. `RoutineBook`: deleting can be undone (restore, or delete after the notice has gone), for this phone, Hermes and OpenClaw as far as their protocols allow; then the page deletes at once with Undo instead of asking.
4. Fakes: `FakeRoutineBook` can fail and be held (`nextTrouble`, gate) like the others; `FakeStorage.usage` honors `since`; the order of samples and `isPrivateNetwork` of 192.168.1.34 (false) unless a reviewer has done it. Remove the wrapper test/features/routines/flaky.dart if it is not needed any more.
5. One cron parser: `lib/features/routines/schedule` has its own next to `CronExpression` of fc_runtime. Keep the better one in one place that both use (fc_core, or an export of fc_runtime), with the tests of both. The words for people stay in the app.
6. Lending lets the user choose which fields of contacts an agent may see (fc_phone exports `HealthMetric`, `ContactField`).
7. Routines: the gateway of the phone sends `unread_count`, `changed_by`, `changed_at`, a run can be cancelled (runtime: `CronService.markRead`, `cancel`, `CronJob.lastChange`; report `report.py abc3af`), real Hermes has `inbox.list`/`inbox.read`: `Routine` and `RoutineBook` carry it for all machines as far as each can, the pages of routines and of the inbox show unread results and stop a run.
8. What the energy policy decided must be visible: a routine that waits says why (`CronService.waitingFor(job)` on this phone, `waiting_reason` in the Hermes job view), the page of this phone says when it saves or pauses and why (`ClawRuntime.energy`). And the app obeys it: from the level `saver` down no haptics while text streams and no blur (docs/architecture/energy.md); one switch in the app layer that fc_design reads.
9. `ChatSummary` says when the last turn of a chat failed (kind of the trouble and time; Hermes and OpenClaw as far as their lists tell, otherwise from events while connected), so that the page Updates of the inbox can show what went wrong in a chat that nobody looks at. Fakes: `openChat` with an unknown agent keeps the agent that was asked for instead of making a double; `FakeFleet.chats` loads more than the first page; the sample request `AskItem(id: 'ask')` has the id of its ask. `OpenClawFeed.loadMore` goes on by itself until something fits its filter.
10. Go through /tmp/claude-0/s/995877524076/scratchpad/state/open-issues.md and the reports of the screen reviewers (`python3 -I /tmp/claude-0/s/995877524076/scratchpad/state/report.py <id>`; the coordinator names the ids in your task message) for further gaps of the contract, and close them.

Finish: format, analysis of packages/fc_client, lib and test; all tests of fc_client; the tests of the features you touched; `dart run tool/words.dart --check`. Report: new public names, what each protocol cannot do, exact results.

## Added later (17:40), from the reports of the start of the app and of the chat screens
- The outbox (packages/fc_client/lib/src/outbox/outbox_store.dart) does not keep `Trouble.question`: after a restart a message that waits for "This will cost about …, go on?" shows only "The machine refused." with "Try again", and that tap agrees to a cost nobody has seen. Store it, and never let a repeated send agree by itself.
- Drafts keep only the path of picked files; the temporary folder is emptied after a day and the picture vanishes without a word. Copy them as the outbox does.
- `ChatDetails` lacks where the chat comes from, its messenger, its last use and whether it is archived; the details page opens two feeds for that.
- Fakes: `FakeMachine.openChat` with an unknown agent adds a second chat with the same ref; the ids of `AskItem` in test/support/samples/sample_chats.dart differ from `ask.id`.
- Machines that are found on the network (`Nearby`) appear in "Add a machine"; today no page uses it. This phone found or typed as an address is recognized as this phone (also for lending).
- The hosts of the home network that the agents' browser and downloads may reach need a setting that a person understands (`WebAddresses(allowedHosts:)` in lib/boot has nothing to read).


## Added at 20:30, from the review of chats, inbox and search
- `ChatSummary.failedAt` (point 9): set when the last turn ended in a failure, null after a later message or a success, also in ==/hashCode, the store and the rows of Hermes, OpenClaw and the gateway. The page is ready: the inbox passes `ChatUpdate(chat, failedAt:)` from the first page of `fleet.chats` to `collectUpdates(chats:)` while it is shown.
- The fate of a settled request stays known on the machine (OpenClaw's `_settled` has the decision and who made it), so that no chat has to be opened to say it, not even for answers given elsewhere.
- Archiving on OpenClaw is optimistic like everything else: today the row comes back for a moment after the swipe.
- `ChannelView.detail`, `RoutineRun.summary`, `RoutineRun.error` and `Routine.lastError` are sentences for people on every machine: the inbox shows them as they are. Check what each server really sends.

## Added at 20:52, from the review of the routines (for B)
- "Only when I start it" is a paused routine with an impossible date today, because there is no real kind: give fc_runtime and `RoutineDraft` a real one (other clients then see what the protocol of Hermes can say: check `schedule_display`, `next_run_at` null, state), move existing ones over.
- `RoutineDraft` gets the limit of runs that the runtime has ("ends after N times"), if the page can say it simply.
- The gateway's cron_view.dart reports `missed` as failed/error; check what the reference does for a run that was skipped.
- `removeRule` tells only about the tools of the catalog. Tools that are only private (location, activity) are not offered to the model in a routine, so the page "May do without asking" never learns that they are wanted: decide what is right and say it where the user looks for it.
- The sample routine "backup" says 3:00 local time, its schedule says 3:00 in Berlin.
