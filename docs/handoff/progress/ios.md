# ios (fc_native/ios, ios/**, iOS job of ci.yml)
Done
- All seven build items written. Project file made by scratchpad/ios/project.rb, proved by verify.py (1056 checks).
- Typecheck: 0 errors in Swift 5 and 6 for fc_native, Runner, Widgets, Share, RunnerTests, RunnerUITests
  (scratchpad/ios/tc2.sh; SwiftUI, AppIntents, WidgetKit from my overlay scratchpad/ios/ov, the rest from the lab).
- Logic tests on Linux: 33 of 33 (scratchpad/ios/run.sh).
Fixed at the end
- "%d" with milliseconds wrapped at 32 bits: share drafts deleted while being filled, events in reverse order.
- Text(Int, format: .byteCount) does not compile: Int64.
- Widget bundle: one bundle per iOS generation, chosen by WidgetsLauncher; no version checks in the builder.
Decisions
- One explicit FlutterEngine owned by AppDelegate; SceneDelegate shows it, then FcChromeController.install(in:).
- Extension.xcconfig + ignored Signing.xcconfig hold the team; Podfile stays because of flutter_tts.
Next: only what needs a Mac or an iPhone (real build, tests, signing, Siri, activities, AlarmKit, background).
Traps
- After adding a Swift file: project.rb, then verify.py.
- The shared lab's own SwiftUI/AppIntents stubs were still incomplete; use the overlay.
