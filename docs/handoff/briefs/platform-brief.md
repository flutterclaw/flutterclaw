# Addendum to agent-brief.md for the platform packages (fc_design, fc_native, android/, ios/)

Read `/tmp/claude-0/s/995877524076/scratchpad/agent-brief.md` first; everything there applies unless this file says otherwise.

## Extra reading
- /home/user/flutterclaw/docs/architecture/design.md (normative for look, words, behavior)
- /tmp/claude-0/s/995877524076/scratchpad/design/contract.md (normative public API of fc_design)
- /home/user/flutterclaw/packages/fc_design/lib/src/foundation/*.dart and lib/testing.dart (exists, committed)

## Running things
- Commands that use much CPU or memory (flutter test, Gradle, typechecking many Swift files) go through the shared limiter:
  `/home/user/lab/bin/heavy timeout -s KILL 170 flutter test test/<your part>`. It waits for one of two slots.
- fc_design and fc_native are Flutter packages: `flutter test`, not `dart test`. `dart analyze` for analysis.
- `flutter pub get` rewrites the shared pubspec.lock. Run it only after you changed a pubspec.yaml you own.
- Python 3 with Pillow is available for contact sheets of screenshots.

## Seeing what you build (design agents and reviewers)
`packages/fc_design/lib/testing.dart` renders widgets with real fonts:
```dart
testWidgets('button', (tester) async {
  for (final look in FcLook.basics) {
    await tester.pumpFc(const MyGallery(), look: look);
    await tester.shoot('controls/button_${look.name}');   // build/shots/controls/button_material_dark.png, 2x
  }
});
```
Inter stands in for San Francisco. Open the PNG files with the Read tool and look at them like a design director: rhythm,
alignment, optical balance, hierarchy, contrast, density, touch targets, edge cases (long German words, Arabic, 200 % text,
empty, one item, many items). Put several looks side by side in one picture to save effort. Iterate until you would ship it.
Do not commit pictures (build/ is ignored). Write assertions for what a picture cannot prove (sizes, semantics, callbacks,
colors taken from roles, no pending frames when idle).

## The bar
The person who ordered this wants an app that is "aesthetically beautiful" with "spectacular" UI/UX, world class, following every
design pattern of each platform: the Human Interface Guidelines with Liquid Glass on iOS, the latest Material (Material 3
Expressive) on Android, with performance and battery first. Not a cross-platform compromise: an iPhone user must believe the app was
written in SwiftUI by Apple's design team, an Android user must believe it came from Google's.

## Checking Swift without a Mac
`/home/user/lab/swift-ios/bin` has a real Swift 6.4.4 compiler that typechecks for an iOS target on this Linux machine, including
`#available` checks:
- `check.sh <module> <files or dirs…>` typechecks sources and prints errors and warnings.
- `appledoc.py uikit/uitabbarcontroller --full [filter]` prints real declarations with availability from Apple's documentation.
- Stand-ins for Apple's frameworks are in `stubs/<Module>/*.swift`, compiled into `mods/` by `build-stubs.sh [Module…]`. The agent
  `swift-lab` builds them; `stubs/STATUS.md` says which are ready. If a declaration you need is missing, add it to
  `stubs/<Module>/extra_<your key>.swift`, copied from appledoc.py, never from memory, and rebuild that module.
A clean check proves names, types and availability. It proves nothing about behavior: say so in your report.
