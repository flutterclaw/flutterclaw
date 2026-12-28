# migration: done (2026-12-27 11:00 UTC)

State: code, 56 tests and docs/architecture/migration.md are finished. Analyzer clean with --fatal-infos.

Done after the restart
- Stall with a huge chat: conversation_replay.dart works in memory now, marks are written 500 rows at a time.
- Rewinds after a restart or a summary of version 1: only what version 1 really removed is gone.
- Odd numbers in damaged entries cost only the entry. A lost write no longer counts as saved.
- Space check in space_check.dart: text needs 3 times its size, lines with files once.

Files: packages/fc_runtime/lib/src/migration, packages/fc_runtime/test/migration,
one export in lib/fc_runtime.dart, docs/architecture/migration.md.

Tools to repeat the checks, in scratchpad/migration
- bench2.dart <dir> <rounds> <plain|probe>, data: many/ (genlived.py makes the 200 MB ones)
- v1/app/bin/write3.dart <dir> <first seed> <homes> [mode]: writes homes with the real classes of version 1
- v1/compare3.dart <dir>: migrates them and compares
- Run them with --packages=cfg/.dart_tool/package_config.json (writers: v1/package_config.json)

Open for others: see the report (app has to pass readOldSecret, gateway token, owners of channels).
