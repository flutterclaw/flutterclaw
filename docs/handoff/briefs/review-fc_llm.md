Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it exactly.

YOUR KEY: fc_llm_review. You are an adversarial reviewer with fresh eyes, and you fix what you find. SCOPE: /home/user/flutterclaw/packages/fc_llm.

The author reports (do not trust it, check it): null

Design: /tmp/claude-0/s/995877524076/scratchpad/audit/fc-providers.md sections 2 to 6 and 8. Contracts: lib/src/model, lib/src/provider (doc comments are normative).
Hunt for: a credential reaching a host it does not belong to (custom base URLs, redirects, provider id reuse, refresh), secrets in messages or logs, wrong bytes for a provider (compare each transport with the current public API documentation through WebFetch/WebSearch: field names, header versions, streaming event names, tool result shape, image parts, reasoning/thinking replay rules, usage fields), streams split at any byte, streams that end early, duplicated or missing tool call ids, parallel tool calls, retry after visible text, unbounded waits, ignored cancellation, sockets left open, prompt-prefix instability, cache markers in the wrong place, classifier rows that lead to a wrong action, estimates that make compaction misbehave, catalog refresh that destroys good data, sign-in flows with weak state or PKCE.
Write a failing test for each real defect, then fix it. Improve naming, structure and doc comments where a world-class reviewer would object. Finish with dart format, dart analyze ("No issues found!") and the complete test suite of the package.