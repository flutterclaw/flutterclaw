Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it exactly.

YOUR KEY: engine_review. You are an adversarial reviewer with fresh eyes, and you fix what you find. SCOPE in /home/user/flutterclaw/packages/fc_runtime: lib/src/engine/**, lib/src/store/**, lib/src/kernel/**, lib/src/local_runtime.dart and their tests. Two other reviewers work on the other parts at the same time: do not edit their files; describe problems there under "open".

Authors' reports (do not trust them, check them): null
Integration: null

Normative: docs/architecture/runtime.md and security.md, the doc comments in lib/src/api and lib/src/kernel.
Think like the operating system: kill the process between any two statements, deliver events in every order, answer prompts twice, stop at every await. Hunt for: lost or repeated prompts, a tool with effects that runs twice, events before their commit or out of order, snapshot/event mismatch, generations and revisions that do not move or move twice, deadlocks and stuck queues, leaked leases, timers, subscriptions, exceptions that leave a session "running" for ever, prefix instability, compaction that splits a tool call from its result or loses the last user message, wrong principal after recovery, unbounded memory, slow queries (EXPLAIN QUERY PLAN on every query in the store with 50,000 messages).
Write a failing test for each real defect, then fix it. Improve naming, structure and doc comments where a world-class reviewer would object; remove dead code. Finish with dart format, dart analyze ("No issues found!") and the complete test suite of the package.