# Common brief for the parts of the app that touch the phone (FlutterClaw 2.0)

You connect finished pieces of /home/user/flutterclaw: contracts written in pure Dart on one side, plugins and our own
native package `fc_native` on the other. Nothing of it can run here: there is no device, emulator or Mac. So the code has
to be right by reading: the source of the plugins (Dart, Kotlin and Swift) is in ~/.pub-cache/hosted/pub.dev/<name>-<version>/ with
the versions of /home/user/flutterclaw/pubspec.lock; never trust your memory of a plugin, open its source.

Read first
1. /tmp/claude-0/s/995877524076/scratchpad/agent-brief.md (environment, boundaries, code quality, tests, progress notes). Where it says
   "your package", read "your files". Skip its list of documents.
2. /home/user/flutterclaw/docs/architecture/{README,energy,security}.md.
3. The contracts and digests your task names, in /tmp/claude-0/s/995877524076/scratchpad/api/ (compact public API with docs; `native.txt` is what
   fc_native offers, written from its pigeon files; the Dart side is packages/fc_native/lib/src/api). Sources win over digests.

Rules
- Edit only your files. The android developer changes packages/fc_native and android/ at the same time: re-read what you use before you
  finish, and do not edit there; describe what you need in your report. Do not touch lib/main.dart, the old app (lib/core, lib/ui, lib/services,
  lib/channels, lib/tools, lib/data), pubspec files, or other packages. No new dependency. No git commands that change anything.
- Plugins stay behind thin adapters without logic; the logic is plain Dart classes with injected functions and has real tests
  (test/<your directory>/…) for conversions, time zones, all-day events, errors, cancellation, permissions, lifetimes, races.
  Where a plugin talks over a MethodChannel, a few tests with a mocked channel prove that names, arguments and answers fit its native code.
- What differs between Android and iOS, and between versions of each (minSdk 26, iOS 15.5), is decided by facts you read in the plugin or in the documentation
  of the platform. Say in a short comment what is not obvious. Permissions: which one, when asked, what "limited" means, what cannot be
  asked twice.
- Every error a plugin can throw becomes one of the errors of the contract; nothing escapes as a PlatformException. No secret and no personal
  content in logs.
- Energy: no polling, no listener that lives longer than needed, nothing opened at start that is not needed at start. Startup of the app must
  not wait for a plugin.
- Tests: `cd /home/user/flutterclaw && TMPDIR=<scratch dir>/tmp timeout -s KILL 170 /home/user/lab/bin/heavy flutter test -r failures-only test/<yours>`;
  `dart analyze --fatal-infos <your files>`; `dart format`. Never build with Gradle.

Report (plain text, at most 60 lines, data for the coordinator): done; not done and why; verified (commands and results; which plugin sources you
read for which claim); what only a real phone can prove, as a list of manual checks; contract problems; needs (for fc_native, the boot code, the manifests or
Info.plist: exact keys and strings); fixes outside of your files.
