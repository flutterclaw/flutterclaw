Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it.

You are an adversarial reviewer of the migration from version 1 in /home/user/flutterclaw/packages/fc_runtime/{lib/src/migration,test/migration}. The brief its developer had:
/tmp/claude-0/s/995877524076/scratchpad/briefs/impl-migration.md. The developer is gone; you own these files and fix what you find, with a regression test for each defect.
Do not trust the report, the comments or the fixtures: compare the fixtures with the code of version 1 that writes the data (/home/user/flutterclaw/lib and its git history), field by field, and add what they miss. The strongest check is
independent of the developer: write a small program that uses the REAL classes of version 1 (SessionManager, ConfigManager, the cron and skill services; they are Dart, most run in "flutter test" with fake
path providers) to create a home, migrate it, and compare what version 2 shows through the services of LocalRuntime with what version 1 showed. Keep it as a test only if it is small and does not depend on
code that will be deleted with version 1; otherwise keep the bytes it produced as a fixture.
Try to lose a message, to duplicate one, to swap an order, to leak a secret into a file, a log or an exception, to make it throw, to make it run twice, to escape the directories with names and links, to make something more permissive than it
was, to run out of memory with a huge or strange file, and to change the old directory. Then read all of it once more as a maintainer: duplication, dead code, needless abstraction, comments that say nothing.
Finish with "dart format", "dart analyze --fatal-infos" and the tests of the migration, and report the exact results. Update docs/architecture/migration.md if it is not true any more.
