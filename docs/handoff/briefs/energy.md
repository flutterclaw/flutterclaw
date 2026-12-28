# Task: energy policy

Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first, then docs/architecture/{energy,runtime}.md completely. energy.md describes `EnergyPolicy`, which does not exist yet. You write it and connect it. The audit has the reasoning, limits with sources and a tested draft: /tmp/claude-0/s/995877524076/scratchpad/audit/energy-background.md (sections 3.3 and around line 634) and /home/user/lab/energy-background/app/lib/core/energy/energy_policy.dart. Where it and docs/architecture/energy.md differ, decide and say why.

- fc_runtime: `EnergyPolicy` (pure function from `DeviceStatus` and settings to an `EnergyLevel` with its limits: tools at a time, sessions at a time, whether maintenance and prefetching may run, longest wait between reconnects), with hysteresis so that a battery
  around a limit does not flap, a stream of changes, and no timer. Everything that costs energy asks it: engine (parallel tools, turns at a time, new turns of routines in *paused*), housekeeping, routines (what happens to a due routine: it waits and is not lost; its owner can see why), MCP reconnects,
  fc_channels (reconnect waits: it has `reconnect_policy.dart`), fc_gateway (batching interval of streams).
  Decide what a user who starts a turn by hand gets in *paused*: it runs, and says that the battery is low.
- Prove rule 1 (no timer while idle) with a test for the runtime, the gateway with one connected idle client, and the channels: a `Clock`/zone that records timers, idle for an hour of fake time; list what remains and why (a heartbeat a protocol demands is allowed and must be named). Fix what you find.
- Measure with a benchmark in tool/bench (exists? otherwise create it, plain Dart): start of the runtime with 0, 100 and 2,000 chats; first token overhead of a turn (time spent in our code before the request leaves and per delta); memory after 50 turns; size of what a client gets for a chat with 500 messages. Record the numbers of this machine in docs/architecture/performance.md with the command to repeat them, and fix what is out of proportion
  (profile first; `dart run --observe` is not needed, `--timeline` or a Stopwatch around phases is enough).
You own: fc_runtime/lib/src/energy/**, the places named above, their tests, docs/architecture/{energy,performance}.md, tool/bench/**. Nobody else edits fc_runtime meanwhile.
