Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it. The machine is very busy: run only your own test files, with
"timeout -s KILL 120 dart test <your files>", and "dart analyze" on your own directories while others are writing.

## What this is
People have version 1 of the app on their phones. After the update, their chats, agents, keys, channels, routines, skills and memory must be there, and if
anything goes wrong nothing may be lost. You write the migration.

Design, normative: /home/user/flutterclaw/docs/architecture/migration.md. If you find a better answer for a detail, change the document too and say so.
Where the target formats are described: docs/architecture/runtime.md, and the code of /home/user/flutterclaw/packages/fc_runtime/lib/src (store/, services/, kernel/).
Formats of version 1: /tmp/claude-0/s/995877524076/scratchpad/audit/fc-core.md section 3 and the code that wrote them, which is still in
/home/user/flutterclaw/lib (data/models/config.dart, core/agent/session_manager.dart, services/**, tools/**). The code is the truth, including what older
versions of it wrote: look at "git log --follow -p" of the files that write data for formats that changed (read-only git commands are allowed).

Files, all yours: /home/user/flutterclaw/packages/fc_runtime/lib/src/migration/**, /home/user/flutterclaw/packages/fc_runtime/test/migration/** (fixtures included), one
export line in lib/fc_runtime.dart. Do not edit other files of the package: reviewers are at work in them. If you need a small seam elsewhere, use what
is there (the package's own internal classes may be imported) or say in the report exactly which line you would change.

## Interface
```dart
/// Everything the migration needs from outside.
final class LegacySource {
  final String directory;                                  // <documents>/flutterclaw, never written to
  final Future<String?> Function(String key) readSecret;   // the keychain of version 1, by its literal key, e.g. secret_<name>
}

/// Null when there is nothing to do: the new home exists, or there is no old data.
Future<MigrationReport?> migrateFromVersion1({
  required LegacySource from,
  required String home,
  required SecretStore secrets,                            // of fc_runtime, new names
  void Function(MigrationProgress progress)? onProgress,   // step and fraction, at most about 10 per second
  Clock clock,
});
```
MigrationReport is immutable, has a JSON form, is stored in the new home, and can be read later (readMigrationReport(home)). It holds counts of what was brought over and a list
of typed notices (enum plus values, never finished sentences: the app translates them): messages over a limit, unsupported MCP server, routine paused because..., channel that is now
"ask me", secret that was missing, file that could not be read, chats that were damaged and how much of them was saved. No secret, no message text and no key ever appears in it, in a log or in an exception.

## Requirements
- Restartable: kill the process between any two steps, or in the middle of a write, and start again: the result is the same, exactly once. Leftovers of an interrupted attempt are removed. Secrets written by an
  interrupted attempt are simply overwritten. Test this by failing at every file operation or step boundary (a seam or a fault-injecting IOOverrides), then migrating again and comparing.
- Total: no input can make it throw. A damaged line, file, config or index loses that piece only, and the report says so. The only error it may throw is one that means "try again later, nothing happened" (disk full, no
  permission, keychain locked); it carries a reason the app can show, and the temporary directory is gone.
- Before it starts it checks the free space it needs, if the platform tells; a transcript of 200 MB must not need 200 MB of memory: read lines as a stream, write in transactions of bounded size.
- Fast: 500 chats with 50,000 messages in under 10 s on this machine, on a single isolate that yields to the event loop at least every 100 ms (it runs next to the user interface's progress bar).
- What the user sees afterwards must be right: order, times, titles, roles, tool calls paired with their results, attachments, the point of a rewind, summaries, pinned or archived state if version 1 had it, the model of an agent, unread state (all
  read), and the full-text search finds old messages. Opening the result with LocalRuntime works, the first new message in an old chat has the old conversation as context, and a routine does not fire for the times it missed.
- Names: ids are safe path segments and unique; two agents with the same name both survive.
- Nothing that version 1 enabled becomes more permissive in version 2. If a setting has no safe equivalent, choose the safe one and add a notice.
- The old directory is opened read-only: test that not a byte, name or time of it changed. Links inside it are not followed out of it.

## Tests
Build fixtures by writing the exact bytes version 1 writes (take them from its code, not from your own idea of them), one realistic home with everything, and small nasty ones. Write a generator for the large one, do not commit it. Verify through the
public services of LocalRuntime (package:fc_runtime/testing.dart has FakeHost and TestRuntime; a runtime can be opened on an existing directory with LocalRuntime.open), not by looking into the database.
