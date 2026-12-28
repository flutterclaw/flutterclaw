Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it exactly.

YOUR KEY: integrate. SCOPE: /home/user/flutterclaw/packages/fc_runtime (all files).

Three agents wrote the parts of fc_runtime in parallel. Their reports:
ENGINE: the developer was cut off during the last clean-up (all tests pass); see
  /tmp/claude-0/s/995877524076/scratchpad/progress/impl-engine.digest.md
TOOLS: /tmp/claude-0/s/995877524076/scratchpad/progress/report-tools.json
SERVICES: /tmp/claude-0/s/995877524076/scratchpad/progress/report-services.json
(The model layer, for LlmEnvironment and the backend: report-fc_llm.json in the same directory.)

TASK
1. Write `LocalRuntime implements ClawRuntime` in lib/src/local_runtime.dart, exported from lib/fc_runtime.dart: `static Future<LocalRuntime> open({required String home, required HostServices host, required LlmBackendFactory llm, required String version, http.Client? httpClient, Clock clock = const SystemClock(), Random? random})`. It opens the store, begins the epoch, builds the Kernel, creates the parts in a safe order, sets the late fields, adapts HostServices to LlmEnvironment, starts recovery, cron, deliveries, MCP, and runs housekeeping (StateStore.prune, spill and trash clean-up, media clean-up) once shortly after start and at most once a day when something wakes the runtime anyway, never by a periodic timer. close(grace) drains, stops, checkpoints and closes; it is idempotent. A second open of the same home in the same process is refused; a leftover from a dead process is not a problem.
2. Resolve the contract problems and gaps the three reports mention, and the seams between the parts (duplicate helpers, different ideas about the same setting, missing CatalogChanged events). Prefer changing the implementation; change a contract only when it is wrong, and update its doc comment and docs/architecture/runtime.md.
3. End-to-end tests in test/runtime/ with FakeLlm and FakeHost on a real directory: first start; a chat with tools (read_file, write_file, memory, tool_search -> tool_call); an approval by a second principal; a routine that delivers to a fake channel hub; a subagent; a skill as a command; model switch; branch, rewind, compaction, reset; restart in the middle of a turn, of a tool and of a delivery; two runtimes one after the other; an idle runtime leaves no timer behind (use a zone that records timers) and no open handle after close.
4. A benchmark in tool/bench.dart (not a test) printing: open time with 1,000 sessions and 50,000 messages, time to first event after submit, time to list, page and search. Run it once and report the numbers.
Finish with dart format, dart analyze ("No issues found!") and the complete test suite of the package, and of /home/user/flutterclaw/packages/fc_core.