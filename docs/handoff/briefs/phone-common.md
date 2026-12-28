Read /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md first and follow it. The machine is very busy: run only your own test files, with
"timeout -s KILL 120 dart test <your files>", and "dart analyze" on your own directories while others are writing.

# fc_phone: what agents can do with this phone
Package: /home/user/flutterclaw/packages/fc_phone (pure Dart, no Flutter). It has two sides:
- The app implements `Phone` (lib/src/phone/**) with Flutter plugins and our own native plugin. That comes later and is somebody else's work.
- This package turns a `Phone` into (a) tools for the agents that live on this phone and (b) something agents on Hermes and OpenClaw machines can borrow, as far as the user allows.
The contract is written and compiles: read all of lib/src/phone/** and lib/src/consent/**; the doc comments are normative. You may make small additive changes when something is missing or wrong (say so in your report and keep the others compiling); ask yourself
first whether an app developer can implement it with what the systems and plugins offer (look into packages/fc_native/pigeons/*.dart, and ~/.pub-cache/hosted/pub.dev for device_calendar_plus-0.12.0, flutter_contacts-2.6.4, health-14.0.0, geolocator-14.2.0, mobile_scanner-7.5.1, flutter_inappwebview-6.2.0-beta.3).

| Key | Files | Work |
|---|---|---|
| phone-tools | lib/src/tools/** except web, screen, paper; lib/testing.dart and lib/src/testing/** | Tools about the phone for the agents that live on it; the fake phone everybody tests with |
| phone-web | lib/src/tools/{web,screen,paper}/** | The browser, the screen and PDF files as tools |
| phone-lending | lib/src/consent/** (implementations), lib/src/lending/** | Rules and history on disk, the gate every request passes, the loans for Hermes and OpenClaw |
Export public classes from lib/fc_phone.dart (append only your lines). Nobody edits the files of somebody else. phone-tools writes the fake phone (lib/testing.dart, class FakePhone) in its first fifteen minutes; until then use a stub of your own.

Rules:
- Models read the texts: short, plain English, exact. A tool description says when to use it and what comes back, in as few tokens as possible. Every error says what the agent or the user can do about it.
- Whatever strangers may have written (events, contacts, notifications, web pages, documents, codes, the clipboard) is untrusted: descriptors say so (`hasUntrustedOutput`), and texts from there never appear in a place where they could be taken for ours.
- Times: a model gives and gets local times with offset (ISO 8601); accept a time without offset as local time and a date alone where that makes sense. Test with summer time changes, other time zones, 24:00, leap days.
- Everything from a model or another machine is checked and limited: lengths, counts, ranges, paths. Files only inside the workspace of the call, symbolic links included (use what fc_runtime offers for that; if it is not public, report it and write a small helper).
- Cancelling works, also while the user is looking at a sheet. Nothing leaks: temporary files are moved or deleted, subscriptions closed.
- Nothing polls and no timer runs without a reason.
- Tests with FakePhone; every tool and operation with its success, each obstacle, cancellation and nonsense as input.
Do not run any git command that writes. Awaiting StreamController.close() without a listener never completes: use unawaited.
