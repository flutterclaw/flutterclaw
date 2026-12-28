# rev_swift (review of all Swift)
READY 01:50 for commit together with rev_kotlin's half (pigeons): packages/fc_native/ios/** (new: Shared/FileKind, System/CopiedText, Hearing/Turns, Notices/NoticeQueue), packages/fc_design/ios/fc_design/Sources/fc_design/Dialogs/SystemDialogs.swift, ios/Runner/AppDelegate.swift, ios/FlutterClawShare/ShareItems.swift, ios/Runner.xcodeproj/project.pbxproj (FileKind.swift in the share extension), ios/RunnerTests/{Event,Lock,Notice,PastedFiles,Recording,RunState,Work}Tests.swift
Typecheck: PASS in Swift 5 and Swift 6 for all targets. Project check (rev_swift/verify.py) passed.
Next: logic tests on Linux, docs (energy, runtime, device-checks), Swift 6 mode.
READY 02:00 ios/Runner.xcodeproj/project.pbxproj (both extensions in Swift 6 mode; if the real SDK objects, set those six lines back to 5.0), packages/fc_native/ios (format of 4 files), docs/architecture/energy.md (section about the iPhone), docs/device-checks.md (7, 8, 31, new section 66-76)
Logic tests on Linux (rev_swift/run.sh) wait for a heavy slot.
