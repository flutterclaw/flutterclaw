# native2
Order: 6, 2, 1, 3, 4 (+ wishes of rev_device), 5, 7. Nothing committed. All written; Swift check PASS (Swift 5 and 6).
- 6: orbColors (Kotlin Icons.agent, Swift OrbPicture), lastExit -> row "Agents were stopped", chatOpened -> dismissThread,
  stopCommandsIn on deleted agent; gone: regions, exact alarms, web sign-in, terminals. PostedListener only in `full`.
  WakeAlarm: two alarms (10 min window + while idle). docs energy/release/routines, check-apk.sh limits by build type.
- 2: NoticePressed.receipt + notices.confirm; kept on disk, given 3 times at most (Kotlin NoticeEvents, Swift EventJournal, AnswerDesk).
- 1: pigeons/papers.dart, Papers.kt/PaperDocument.kt, PaperShelf.swift, NativePaperReader connected in phone_on_device.dart.
- 3: Runs.kt gives the first run to ServiceNotice.show(work); quiet line back at the end; public version = quiet line.
- 4: clipboardFiles, volume, vibrate, settings pages, isMemoryLow/lowMemoryLimit/isDozing (NativeResources), expectedPackage,
  latestPhotos(maxSize), DevicePermission.limited, reminder(id), openApp without control bar (opensAlone = true),
  composer `background`, ProtectedApps.kt = protected_apps.dart (test/device/screen/protected_apps_test.dart).
  Alarm/Pause/Resume are already in ios/Strings/Localizable.xcstrings: nothing to do.
- 5: abilities.dart offers apps only with info.hasScreenControl (tested).
- 7: browser: own profiles exist (ProfileKeeper); real touches: no. docs/device-checks.md 23-32. docs/tools.md regenerated.
- Kotlin: fc_native 136 tests 0 failed 2 skipped (sandbox, need a real run); app full 32, 0 failed. iOS logic on Linux: 34, 0 failed.
- Lint: app play and full 0 errors; fc_native had VIBRATE missing in its manifest: added. Sandbox conformance 33 tests, 0 failed.
- Dart: test/device + packages/fc_native 275 passed. play debug 188/280 MB, full debug 109/175 MB, checks OK. Swift check PASS.
- Added on request: KeepAliveService (exported), NSAllowsArbitraryLoadsInWebContent, oc-pair scheme on both + test/boot/link_schemes_test.dart.
- Launch screen: Android 8 to 11 cut the wings of the new icon; launch_icon alias + inset, LaunchScreenTest.kt (NOT run here, for GitHub). iOS icons fine.
- All points done. No Gradle or APK runs of mine any more. Finished with ios/ and packages/fc_native/ios: key devices may edit them.
READY 20:11 android/ (styles.xml, locales_config.xml, values/launch.xml, values-v31/launch.xml, drawable/launch_icon_inset.xml, testFull/.../LaunchScreenTest.kt); everything else of mine is committed already
