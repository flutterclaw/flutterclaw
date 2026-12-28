# android (fc_native Android, android/): finished, 15:58. Nothing is running, no Gradle daemon.

State: everything of briefs/impl-android.md is written. Last results (stand-in entry point, 15:15 to 15:50):
- fc_native 124 unit tests, 0 failed, 2 skipped (they need the sandbox script); sandbox script 26 + 8, 0 skipped, 0 failed.
- app (full) 30 unit tests, 0 failed. Lint without errors: app full, app play, fc_native.
- debug APK play 223,241,569 / full 140,077,268 bytes; release APK play 66,019,564 / full 35,341,496; bundle 64,006,108.
- Dart: 32 files formatted, no issues, 12 tests.
- Not run: any phone or emulator; a build with lib/main.dart (analysis of its 514 files is clean since boot); build-proot.sh on a Mac.

For whoever comes next (tools in /tmp/claude-0/s/995877524076/scratchpad/android)
- g.sh <log> <gradle args>: Gradle through heavy. ut.sh <module> <task>: unit tests with a short result in ut.out.
- bgrun.sh <name> <cmd>: background run, <name>.out and <name>.done (delete the old .done first).
- apk.sh <name> apk|appbundle --debug|--release [--flavor f]; probe/main.dart is the stand-in entry point.
- lintshow.py <xml>; keep/{play,full}-debug-final.xml are the merged manifests.
- Sandbox tests for real: FC_SANDBOX_CACHE=<dir> scripts/ci/sandbox-conformance.sh through heavy.

Open, with the place
- Pictures of agents: the app sends avatarPng null everywhere (iOS may not paint in the background), so on Android all
  agents share one symbol in notifications, share sheet and icon menu. Add `orbColors` (nullable) to NoticeAgent and
  NativeShortcut; Kotlin draws with surfaces/Orb.kt + Icons.adaptive in Conversations.face and Shortcuts.set; Dart
  passes face.orb in agent_faces.dart and surface_maker.dart.
- Notification access: native and docs have it in both editions, lib/device/permissions/abilities.dart only in full. Decide.
- SCHEDULE_EXACT_ALARM has no use: the runtime always asks for inexact wakes (fc_runtime cron_alarm.dart:45). Use or drop it.
- No caller yet: watchRegions (so ACCESS_BACKGROUND_LOCATION in full has no use), authenticate, recentExits,
  dismissThread, stopBackgroundJobs, terminal calls.
- PRoot runs as the same user as the app: a determined program can write into its memory and reach files of the app.
- 32-bit ARM on kernel 7.x: PRoot does not work (no Android phone has it today).
- check-apk.sh budgets (160/170 MB) are far above the present sizes; set them after the first real release build.
