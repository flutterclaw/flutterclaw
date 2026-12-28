# voice (read aloud without flutter_tts; iOS without CocoaPods; the phone's hearing on iOS)
- Done: pigeons/voice.dart -> Native.voice (NativeSpeaker/PlatformSpeaker/FakeSpeaker); Kotlin voice/{Speaker,VoiceMachine,SystemVoiceMachine,Pieces}.kt;
  Swift Voice/{Speaker,SpeechRate,VoiceApi}.swift; lib/device/speech/system_voice.dart over it; flutter_tts out of pubspec + lock.
- Dart tests of test/device/speech, test/features/settings, fc_native: 263 passed. Swift check PASS (5 and 6).
- Kotlin tests *.voice.*: 17 passed (second try).
- Ogg to CAF: 5 tests pass on Linux, and ffmpeg decodes the repacked files to the same samples (libopus). Playing them with Apple's decoder is RecordingTests.testSystemPlaysTheCopy, on GitHub.
- The iPhone half of Native.hearing is written, too (the extra point). It shares files with slice 1, so both go in ONE commit.
- Kotlin tests *.voice.*: 17 passed (second try).
- For `devices`: project.pbxproj has two new test files, SpeakerTests and RecordingTests. CocoaPods is still in; taking it out comes as a commit of its own.
- Slice 1 is in c069bad.
- For `devices`: from slice 2 on there is no Podfile and no Pods/. `flutter build ios` must not run `pod`. Nothing in ios-devices.sh has to change.
  For a build that is like the released one, set BYPASS_PERMISSION_LOCATION_ALWAYS=1.
READY 21:22 slice 2, iOS without CocoaPods:
  .github/workflows/ci.yml docs/release.md scripts/build-release.sh scripts/ci/check-ios-app.sh (new, executable)
  ios/.gitignore ios/Flutter/Debug.xcconfig ios/Flutter/Release.xcconfig ios/Runner.xcodeproj/project.pbxproj
  ios/Runner.xcworkspace/contents.xcworkspacedata
  deleted: ios/Podfile packages/fc_native/ios/fc_native.podspec packages/fc_design/ios/fc_design.podspec
  Watch in the iOS job: the step check-ios-app.sh, `import Flutter` in RunnerTests, SpeakerTests, RecordingTests.testSystemPlaysTheCopy.
- iOS job of a439ad3 (slice 1) green; the result bundle shows all 12 SpeakerTests/RecordingTests passed, also Apple's decoder on the repacked Ogg. Waiting for the job of 2e5b917 or later (slice 2).
- For `finish_core`: I have no open changes in fc_native. pigeons/hearing.dart, Hearing.g.*, hearing/*.kt and Hearing/*.swift are yours. The generator writes
  Dart, Kotlin and Swift. Swift lab: stubs/Speech has supportedLocales() and supportsOnDeviceRecognition; ONLY='^(fc_native|RunnerTests)$' check-repo.sh.
  supportedLocales() also lists languages that need Apple's servers; transcribe() returns nil for those (supportsOnDeviceRecognition is per recognizer).
- `finish_settings` wants "works offline in this language" for the page: told them to agree with `finish_core`, who adds languages() (installed on the device, not only recognizable).
