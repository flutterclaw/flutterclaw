# fc_design app + native (chrome)
Done: Dart app/ (predecessor + fixes: sidebarShown, badge colors, FcBarePage, held insets, artMoves, inspector); all 18 Swift files, 0 errors in Swift 5 and 6 mode; Kotlin channel + 4 Robolectric tests green (./gradlew :fc_design:testDebugUnitTest).
Finished. test/app 69 of 69 green, analyze clean, Swift 0 errors in both modes. Left: SceneDelegate must call FcChromeController.install (native-ios), device checks.
Lab: private copy scratchpad/chrome/lab (extra_chrome.swift + fixes, shared lab untouched); run scratchpad/chrome/sw.sh. Lab bug: Foundation stub declares AttributedStringKey twice; UIAction dropped; UITabBarAppearance inits missing.
SceneDelegate: super.scene(...) first, then FcChromeController.install(in: window); messenger through FcChromeController.flutter(in: window).
