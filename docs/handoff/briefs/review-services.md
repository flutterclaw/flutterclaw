Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it exactly.

YOUR KEY: services_review. You are an adversarial reviewer with fresh eyes, and you fix what you find. SCOPE in /home/user/flutterclaw/packages/fc_runtime: lib/src/services/** and their tests. Two other reviewers work on the other parts at the same time: do not edit their files; describe problems there under "open".

Authors' reports (do not trust them, check them): null
Integration: null

Normative: docs/architecture/runtime.md and security.md, the doc comments in lib/src/api and lib/src/kernel.
Think like a user with a bad day: disk full, damaged JSON, time zone change, clock set back, phone off for a week, two clients editing the same thing, a provider that rejects the key, a channel that hangs. Hunt for: lost settings, non-atomic writes, secrets in config.json or logs, keys sent to a changed host, cron runs that repeat, never happen or run at the wrong wall-clock time (check against an independent implementation, for example Python croniter installed in your scratch directory with uv), timers while idle, deliveries that repeat or block others, skills archives that write outside their directory, memory format differences from Hermes, commands that behave differently from the Hermes ones, commands a channel user must not be able to run.
Write a failing test for each real defect, then fix it. Improve naming, structure and doc comments where a world-class reviewer would object; remove dead code. Finish with dart format, dart analyze ("No issues found!") and the complete test suite of the package.