# Common brief for implementation agents (FlutterClaw 2.0)

FlutterClaw: a Flutter app that runs an AI agent on the phone and embeds a gateway that existing Hermes Agent
and OpenClaw clients connect to. We are rebuilding it. You implement one package or one part of a package.

## Read first (all of it, it is short)
- /home/user/flutterclaw/docs/architecture/README.md, runtime.md, security.md, energy.md, migration.md, hermes.md, openclaw.md
- the contracts named in your task (doc comments are normative)
- /home/user/flutterclaw/packages/fc_core/lib (every file: CancelToken, Clock, json readers, sockets, JSON-RPC, SSE,
  Backoff, Mutex, RingBuffer, Coalescer). Use it; do not write a second version of anything there.

## Environment
- In every shell command: `export PATH=/home/user/sdk/flutter/bin:$PATH ANDROID_HOME=/home/user/sdk/android` and use
  absolute `cd` paths. Flutter 3.50.4 / Dart 3.14.4 (private named initializing formals `required this._x`, null-aware
  elements `?x`, dot shorthands and extension types are available). `flutter`/`dart` print a harmless root warning.
- Shared machine: 4 cores, 15 GB RAM, up to 9 agents at once. Run only what you need: `dart analyze` and `dart test` in
  YOUR package. Always `timeout -s KILL 120 dart test ...` (a leaked timer otherwise hangs for ever). No `flutter build`,
  no Gradle unless your task says so.
- Outbound network goes through a proxy (HTTPS_PROXY is set). Unit tests must not use the internet: use
  HttpServer.bind(loopback, 0).
- Scratch files: /tmp/claude-0/s/995877524076/scratchpad/<your key>/ (create it). Never write elsewhere outside your package.
- Reference sources, read-only: /home/user/nousresearch/hermes-agent (Hermes, MIT), /home/user/openclaw/openclaw (MIT).
- Audit reports: /tmp/claude-0/s/995877524076/scratchpad/audit/*.md (long; grep the headings, read the ranges you need in
  pieces of at most 150 lines, output is truncated otherwise).

## Boundaries
- Edit only the files your task gives you. NEVER run git commands that change anything (no add, commit, stash, checkout,
  restore, clean). Other agents work in the same tree at the same time.
- If a contract is wrong or lacks something, do not work around it silently. Small, additive, clearly right changes to a
  contract file you were told you may touch: do them and list them in your report. Anything else: implement the best you
  can and describe the problem precisely under `contractIssues`.
- Dependencies: only those already in your package's pubspec.yaml, unless your task allows more.
- Stop only processes you started, by their pid. Never use pkill/killall by name.
- Never print, store or commit real secrets. Never put personal data anywhere.

## Code quality bar: world class, and it will be reviewed by adversarial readers
- Lints: `dart analyze` must print "No issues found!" (strict-casts, strict-inference, strict-raw-types, single quotes, no
  local type annotations, constructors first, unawaited_futures…). Format with `dart format`.
- Small files with one responsibility (aim for less than 400 lines), `final class`/`sealed`/`abstract interface class`,
  immutable values, no `dynamic`, no global mutable state, time only through `Clock`, randomness injectable.
- Doc comments in plain American English, short, saying what the reader cannot see from the signature: why, units,
  ownership, failure. No filler, no "This class is…", no change history, no mention of audits, agents, AI models or this
  brief. No em dashes in code comments or docs. No commented-out code. No TODO without a reason and a consequence.
- Never swallow an error silently: handle it, log it with `package:logging` (no secrets, no user text), or let it go.
- No busy loops, no periodic timers while idle, every Timer/StreamSubscription/socket is cancelled in close().
- Cancellation is prompt: a CancelToken that fires must end the operation within a few milliseconds.

## Tests
- Write tests that would catch real mistakes: behaviour, edge cases, failure paths, ordering, crash points. Not getters.
- Deterministic: `ManualClock` or injected delays; no sleeps longer than 50 ms; no fixed ports; the whole suite of a
  package should finish in well under a minute.
- Turn the defects found in the audit reports that concern your part into regression tests.

## Progress notes: you can be cut off at any moment
The machine or the service can stop you without warning, and somebody else then continues from your files. So:
- Work in slices that compile and pass their tests; never leave the tree broken for longer than a few minutes.
- After every finished slice write /tmp/claude-0/s/995877524076/scratchpad/progress/<your key>.md: what is done, what is
  next, decisions and traps, in at most 40 lines (overwrite it, do not append).
- If that file, or a `<your key>.digest.md` or `impl-<your key>.digest.md` next to it, exists when you start, a predecessor was cut off.
  Read it, then the code they left, and continue. Do not start over, and do not trust that the last file they touched is finished.
- Be economical: read what you need, not everything; keep command output short; do not re-read files you just wrote.

## Report (your final message is data for the coordinator, not for a person)
Return the structured object asked for. Be exact and honest: what is done, what is not, what you verified and how (with the
command and its result), what you did not verify, contract problems, and anything the next developer must know. Never claim
something you did not run.
