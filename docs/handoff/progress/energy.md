# energy (note of 15:07 UTC)
Done, analyzed and tested:
- fc_runtime: api/energy.dart, energy/*, engine/unattended.dart, scheduler, tool_round, housekeeping, cron (waitingFor, hourly look), mcp, testing/fake_time.dart. phone_state.dart, test/runtime/support/timer_log.dart removed.
- Speed: MessageStore.history reuses rows while StateDb.revision is unchanged; Compactor reads turn.frozen first. "Request leaves, 2000 messages" 30 -> 16 ms median (AOT, 4 alternating runs).
- fc_core: KeepAlive (kernel TCP keepalive), ReconnectBackoff.cap can change. fc_channels, fc_gateway wired. waiting_reason in Hermes cron view.
- Idle-hour tests: runtime lifecycle_test, fc_gateway/test/idle_test.dart (4), fc_channels/test/idle_test.dart (5). Left: OpenClaw tick 60/h, Discord heartbeat 87/h, Telegram poll 72/h, Signal poll 120/h only in "normal" mode.
- tool/bench_turns.dart in fc_runtime (dart build cli).
Running: full fc_runtime suite with seeds 2000-2399.
Docs written: energy.md, performance.md (new), runtime.md, README.md. fc_gateway/tool/bench.dart done. fc_runtime suite 1768 passed with seeds 2000-2399.
All suites green (core 33, channels 524, gateway 581, daemon 40, runtime 1768). Only the final report is left.
Scratch: energy/env.sh, energy/base (HEAD copy), aot_before/aot_after, cmp.py, a.txt/b.txt (runs).
