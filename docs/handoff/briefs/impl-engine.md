Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it exactly.

YOUR KEY: engine. YOUR FILES: /home/user/flutterclaw/packages/fc_runtime/lib/src/engine/** and /home/user/flutterclaw/packages/fc_runtime/test/engine/**. You may make additive changes to lib/src/store/** (it exists and is tested: read it fully first) and add tests there.

TASK: implement the turn engine of fc_runtime against the contracts in /home/user/flutterclaw/packages/fc_runtime/lib/src/api, /home/user/flutterclaw/packages/fc_runtime/lib/src/kernel (Kernel, EventBus, ports) and /home/user/flutterclaw/packages/fc_runtime/lib/src/store. Read every one of those files first, and docs/architecture/runtime.md, which is normative.

CLASSES (each takes the Kernel as its only constructor argument, stores it, and must not touch other parts in the constructor):
- `LocalSessions` implements SessionService (lib/src/engine/sessions.dart)
- `LocalPrompts` implements PromptService (lib/src/engine/prompts.dart): admission, scheduling (3 sessions at once, 2 on low power mode), the queue, stop/steer/redirect, resolveUnknown. Has `void start()` (recovery, then run what is queued) and `Future<void> stop(Duration grace)`.
- `LocalInteractions` implements InteractionService and PromptGate (lib/src/engine/interactions.dart)
- `LocalSubagents` implements SubagentRunner (lib/src/engine/subagents.dart)
- the turn state machine itself, context building, compaction, titles, recovery, notifications in files of their own.
Another agent writes the tools (ToolBox) and another one the services (agents, config, models, memory, skills, PromptSources, deliveries, usage...) at the same time. Program against the interfaces only, and write small fakes for them in test/engine/ (FakeTool, FakeHost and FakeLlm exist in /home/user/flutterclaw/packages/fc_runtime/lib/testing.dart and /home/user/flutterclaw/packages/fc_llm/lib/testing.dart). LocalRuntime (the composition) is written afterwards by an integrator: do not create it.

BEHAVIOUR: /tmp/claude-0/s/995877524076/scratchpad/audit/hermes-arch.md sections 4, 5, 8, 9.3, 10.6, 11.4 with the texts in appendices A (system prompt blocks), C (nudges) and D (compaction). Reuse the wording of those texts (MIT licensed), adapted to a phone: replace Hermes by the agent's own identity from PromptSources.identityOf, drop guidance for tools that do not exist here. Defects of version 1 that must not come back: /tmp/claude-0/s/995877524076/scratchpad/audit/fc-core.md section 4.

DECISIONS beyond runtime.md
- Text deltas are not written to disk one by one. A finished model call is stored in one transaction with its usage; on Stop the partial text is stored with finish 'interrupted'.
- When the connection breaks after text was shown (LlmException with partialText and a transient failure), store the fragment and continue with the length-continuation nudge, at most four times. When a WorkLease expires (the OS suspends us), stop the call, keep the fragment, and continue the same way once the app is in the foreground or the lease can be taken again; never fail the turn for that.
- SessionSnapshot and the events must fit together: a client that takes a snapshot at cursor N and applies events > N sees the same as one that was there from the start, including the live text of the running segment. Test this property with random interleavings.
- Emit events only after the commit, never inside a transaction. The order is documented in lib/src/api/event.dart and in the "Real turn order" of /tmp/claude-0/s/995877524076/scratchpad/audit/hermes-lab.md; make it exact.
- Replies to a DeliveryTarget: store reply and delivery in one transaction (DeliveryLedger.enqueueNow), then flush(). An answer that is exactly [SILENT] (trimmed) is not delivered and marks the turn silent.
- Approvals: canAsk decides whether to wait at all; a notice goes to host.notifier when the app is not in the foreground or the request comes from a channel or routine; the deadline comes from the setting approvals.timeout; answers are idempotent; generation and session are checked by the gateway layer through the prompt itself.
- Titles: after the first exchange of a session without a title, purpose title, one short request, languages follow the conversation; on failure use the first words. Not for channel sessions with a contact name, cron or subagents. The user's own title always wins.
- Compaction is in place (MessageStore.compact). Summaries update the previous summary. A cheap deterministic summary replaces a failed one. Old tool results are shortened first (setModelText); only then summarise. After it, unfreeze the system prompt.
- Frozen prompt and tools: SessionStore.freeze/unfreeze/frame. The bytes of consecutive requests must be prefix-stable: test it with FakeLlm.requests.
- Principal and surface of a turn must reach ToolContext unchanged, also after a crash (store what is needed with the admission; add columns to the schema if necessary, the schema is not released yet).
- A turn never runs without a WorkLease(turn); it is always released.

TESTS (test/engine): every row of the table in runtime.md, interrupt at every await point, two sessions in parallel, the crash matrix (rebuild the store from the same file after abandoning the engine at each step and check what runs again), duplicate submissions, queue holding, priorities, steer races, approvals answered twice/late/by nobody, compaction with tool pairs and media, 200-message histories, prefix stability, snapshot+events property.