# Flutter 3.50.4 / Dart 3.14.4 platform guide for FlutterClaw (verified 2026-12-26)

Companion: `deps.md` (same folder) owns package versions and API changes. This file owns SDK, engine, language, native toolchain, design-library status, repo layout and CI.

Notation: `SDK/` = `/home/user/sdk/flutter/`. `[T]` = I ran it in a lab copy. `[S]` = read in source. `[D]` = official docs. `[C]` = third-party claim, not checked.

## 0. Decisions first

1. **The Android app does not build today.** Flutter 3.50 rejects Gradle 8.14, AGP 8.11.1 and KGP 2.2.20. "It analyzes and tests pass" is a Dart-only baseline. Section 2 has the config that gets Gradle through configuration `[T]`; compilation is still untested.
2. **Move from `package:flutter/material.dart` to `package:material_ui` first, before the redesign.** The SDK library is frozen and deprecated; M3 Expressive only lands in `material_ui`. `dart fix` migrates 58 files; two sites need manual work `[T]`.
3. **Official Liquid Glass is not shipped.** `cupertino_ui` 1.1.8 exports nothing for it. Put glass behind our own widgets so the implementation can be swapped later (section 6).
4. **M3 Expressive is partial**: buttons, FAB, shapes, springs, type and loading indicator exist. Button groups, split button, FAB menu, toolbars, expressive navigation bar, wavy progress do not (section 5).
5. **Stay on `targetSdk 36`; use `compileSdk 37`.** Target 37 puts all LAN traffic, *including accepted incoming TCP*, behind a runtime permission. That is this app's core function (section 3.4).
6. **Use a pub workspace with the app at the repository root.** Proven to work with codegen, l10n, analyze and tests `[T]` (section 10).
7. **Pin exactly 3.50.4.** 3.50.0 dropped dot-prefixed assets such as `.env` from APKs, and gen-l10n was fixed in 3.50.2.
8. **iOS work left: SwiftPM for the two local xcframeworks, and one SceneDelegate bug.** UIScene is already adopted.

## 1. Version matrix

| Item | Project today | 3.50.4 floor | Use | Source |
|---|---|---|---|---|
| Flutter / Dart constraint | sdk `^3.11.0` | - | `sdk: ^3.14.0`, `flutter: ^3.50.4` | `SDK/bin/cache/flutter.version.json` |
| Gradle | 8.14 | error < 9.3.1, warn < 9.5.0 | **9.5.0** | `SDK/packages/flutter_tools/gradle/src/main/kotlin/DependencyVersionChecker.kt:88-113` |
| AGP | 8.11.1 | error < 9.1.1, warn < 9.3.1; 10+ rejected | **9.3.1** | same |
| KGP | 2.2.20 | error < 2.4.10, warn < 2.4.20 | **2.4.20** | same |
| Java | 17 | 17 | 17 bytecode; JDK 17 or 21 to run | same |
| NDK | flutter default | - | 28.2.13676358 (default) | `FlutterExtension.kt` |
| Android minSdk | 26 | error < 23, warn < 24 | keep 26 | same |
| compileSdk / targetSdk | 36 / 36 | default 36 / 36 | **37 / 36** | `deps.md` 5.1 for plugins needing 37 |
| iOS deployment target | 15.5 app, 16.2 widget | **15.0** (since 3.47) | >= 15.5; no reason to go lower | release notes 3.47 |
| Xcode | "15+" in CLAUDE.md | 15 required, 16 recommended by the tool | **27** for the iOS 27 SDK | `SDK/packages/flutter_tools/lib/src/macos/xcode.dart:24-28` |

Releases since the project's assumptions: 3.41 (Feb), 3.44 (May), 3.47 (Aug), 3.50 (Nov 2026).
On by default on stable: native assets, record-use, SwiftPM, UIScene migration, LLDB debugging. Off on stable: HCPP. Master only: data assets, windowing. `[S] SDK/packages/flutter_tools/lib/src/features.dart`

## 2. Android toolchain: exact change set

Tested in `/home/user/lab/flutter-platform/app` with `flutter build apk --config-only` and `./gradlew :app:tasks`.

`android/gradle/wrapper/gradle-wrapper.properties`
```properties
distributionUrl=https\://services.gradle.org/distributions/gradle-9.5.0-all.zip
```
`android/settings.gradle.kts`
```kotlin
id("com.android.application") version "9.3.1" apply false
id("com.google.gms.google-services") version "4.5.0" apply false   // delete if Firebase goes
id("org.jetbrains.kotlin.android") version "2.4.20" apply false
```
(4.5.0 is what I tested; 4.6.0 is the newest on Google Maven.)

`android/app/build.gradle.kts`: delete `id("kotlin-android")` now (Flutter's Gradle plugin applies it when `builtInKotlin=false`: `FlutterPluginUtils.kt:591`). Delete the `kotlinOptions {}` block and add:
```kotlin
android {
    compileSdk = 37
    packaging { jniLibs { useLegacyPackaging = true } }   // replaces manifest extractNativeLibs
}
kotlin {
    compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 }
}
```
`useLegacyPackaging` matters: `SandboxHandler.kt:59-60` executes `libproot.so` and `libproot-loader.so` from `nativeLibraryDir`, so they must be extracted at install. After the first build, check that `lib/arm64/libproot.so` exists on a device. I did not test this DSL line; the manifest attribute is the current mechanism.

`android/gradle.properties`: lower `-Xmx8G` to about `-Xmx4G` (8 GB fails on standard CI runners).

### 2.1 Failures you will hit, in order `[T]`
| # | Error | Fix |
|---|---|---|
| 1 | `Your project's Gradle version (8.14.0) is lower than Flutter's minimum supported version of 9.3.1` | versions above |
| 2 | `:flutter_contacts` ... `/opt/homebrew/Caskroom/flutter/3.32.4/flutter/bin/cache/engine.stamp (No such file or directory)` | 2.0.0 ships a hard-coded path from its author's machine. Upgrade to **2.6.4** (inside `^2.0.0`; the lock file holds it back) |
| 3 | `:flutter_inappwebview_android` ... `getDefaultProguardFile('proguard-android.txt') is no longer supported` | `flutter_inappwebview: 6.2.0-beta.3` (`deps.md` 2.6). Stopgap that worked: `android.r8.proguardAndroidTxt.disallowed=false` in `gradle.properties` |
| 4 | none: configuration of all projects finishes, exit 0 | - |

Test 4 used the old plugin set plus `flutter_contacts` 2.6.4 and the stopgap, with `compileSdk` still 36. Kotlin/Java compilation, R8 and packaging were not run.

### 2.2 Built-in Kotlin and the new DSL
Keep in `gradle.properties` for now:
```properties
android.builtInKotlin=false
android.newDsl=false
```
Both flags are deprecated and disappear in AGP 10. Switching to `builtInKotlin=true` requires every plugin to be ready. Latest versions still not tagged ready on pub.dev: `flutter_tts` 4.2.5, `device_calendar` 4.3.3, `pdfx` 2.11.1. Replace those, then flip the flags and remove the `org.jetbrains.kotlin.android` line in `settings.gradle.kts`. Until then Gradle prints a deprecation warning for `:app` even though the app no longer applies the plugin itself. [D] https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin

### 2.3 Engine flags in the manifest
Release builds accept only a fixed list of `io.flutter.embedding.android.*` metadata: `EnableImpeller`, `ImpellerBackend`, `EnableHcpp`, `EnableFlutterGPU`, `ImpellerLazyShaderInitialization`, `OldGenHeapSize`, `MergedPlatformUIThread` and a few tracing flags. `[S] SDK/engine/src/flutter/shell/platform/android/io/flutter/embedding/engine/flags/FlutterEngineFlags.java:96-245`
Release builds also **ignore engine flags and route/entrypoint values passed as Intent extras**. Deep links must use intent-filters or a method channel, not a `route` extra. [D] https://docs.flutter.dev/release/breaking-changes/restrict-android-engine-flags-release-mode

## 3. Android platform behaviour

### 3.1 Edge-to-edge
Mandatory at target 36, with no opt-out (`SDK/packages/flutter/lib/src/services/system_chrome.dart:601-608`). Rules: every scrollable gets bottom padding from `MediaQuery.viewPaddingOf`; the composer uses `viewInsetsOf`; do not set status or navigation bar colours; set icon brightness with `AnnotatedRegion<SystemUiOverlayStyle>`.

### 3.2 Predictive back
Add `android:enableOnBackInvokedCallback="true"` to `<application>` (absent now). Without it, Android 13+ system gestures do not reach the opt-in path. [D] https://docs.flutter.dev/platform-integration/android/predictive-back
`material_ui` already defaults to `PredictiveBackPageTransitionsBuilder` on Android. For guarded screens use `PopScope(canPop:, onPopInvokedWithResult:)`; `showModalBottomSheet` respects it since `material_ui` 1.13. Do not do async work to decide `canPop`: it must be known before the gesture.

### 3.3 Large screens
Orientation and resizability locks are ignored at >= 600 dp when targeting 37. No `setPreferredOrientations` in the code today, so the work is adaptive layouts, not removal.

### 3.4 Local network permission: architecture constraint
Android 17, target 37: `ACCESS_LOCAL_NETWORK` (runtime, NEARBY_DEVICES group) is needed for outgoing TCP, **accepting incoming TCP**, all UDP, and `.local` resolution. Target 36 keeps implicit access through `INTERNET`, and Google says **not** to declare or request the permission there. [D] https://developer.android.com/privacy-and-security/local-network-permission
- Affected: LAN-exposed gateway, mDNS discovery, Hermes/OpenClaw hosts on Wi-Fi, local Ollama. Loopback is not a LAN address; the page does not mention it explicitly, so test it.
- Permission-free alternative for discovery: `NsdManager` with `DiscoveryRequest.FLAG_SHOW_PICKER`. Addresses obtained that way can be connected to without the permission.
- Do now: route every LAN operation through one `LocalNetworkAccess` service (state: notRequired / granted / denied) with UI for "denied". Moving to target 37 is then a small change. iOS already needs the same state for its local-network prompt.
- Play requires target 36 since 2026-08-31; no 37 deadline found. https://developer.android.com/google/play/requirements/target-sdk

### 3.5 16 KB pages
`readelf` on committed PRoot binaries: arm64-v8a and x86_64 are 0x4000 aligned (good); armeabi-v7a is 0x1000 (32-bit, exempt). `scripts/build-proot.sh` does not set the page size explicitly (lines 197 and 241), so the result depends on the NDK used. Add `-Wl,-z,max-page-size=16384` for the 64-bit ABIs and check with `readelf -lW`.

### 3.6 Sensitive screens
`SensitiveContent(sensitivity: ContentSensitivity.sensitive, child: ...)` hides content during screen sharing (`SDK/packages/flutter/lib/src/widgets/sensitive_content.dart:337`). Android 15+ only, and one frame can leak. Use on API key fields, tokens and pairing QR/code screens. It does not block screenshots: `FLAG_SECURE` does. The app's own `ui_automation` capture can see those screens too, so exclude them there.

## 4. iOS

### 4.1 Status
- **UIScene**: required by the iOS 27 SDK. Done in Info.plist, `AppDelegate` (`FlutterImplicitEngineDelegate`) and `SceneDelegate`.
- **Bug, P1**: `ios/Runner/SceneDelegate.swift` overrides `scene(_:openURLContexts:)` without calling `super`, so plugins never see URLs opened while running (OAuth return, `url_launcher`-style callbacks). It also handles only the first URL. Fix:
```swift
override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    for ctx in URLContexts { _forwardURL(ctx.url, scene: scene) }
}
```
- On cold launch `_forwardURL` invokes the channel right after `super`, before Dart has necessarily registered a handler. Prefer storing the URL and letting Dart fetch it (`getInitialLink`), as is usual for deep links. (By reading; not reproduced.)
- In `AppDelegate`, replace `engineBridge.pluginRegistry.registrar(forPlugin:)?.messenger()` with `engineBridge.applicationRegistrar.messenger()`. [D] https://docs.flutter.dev/release/breaking-changes/uiscenedelegate
- `AppDelegate` activates an audio session with `.playback` at launch. That interrupts the user's music and costs energy; activate only when voice or keep-alive starts.
- Merged platform/UI thread cannot be disabled on iOS any more (`FlutterDartProject.mm:230-236`). **Synchronous work in method-channel handlers on the main thread now drops frames directly.** Sandbox, HealthKit and Contacts handlers must dispatch to a background queue.

### 4.2 SwiftPM
Default since 3.44. CocoaPods is in maintenance mode and the trunk is read-only since 2026-12-02. [D] https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-app-developers
`FlutterGeneratedPluginSwiftPackage` is already in `project.pbxproj`. Pods still needed for `flutter_tts`, `device_calendar`, `flutter_inappwebview` 6.1.5 and local `WAMR` / `C2WNet`.

Replace the local pods with `ios/SandboxRuntime/Package.swift`:
```swift
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
  name: "SandboxRuntime",
  platforms: [.iOS(.v15)],
  products: [.library(name: "SandboxRuntime", targets: ["WAMR", "C2WNet"])],
  targets: [
    .binaryTarget(name: "WAMR", path: "WAMR/wamr.xcframework"),
    .binaryTarget(name: "C2WNet", path: "C2WNet/C2WNet.xcframework"),
  ]
)
```
Then replace `#if WAMR_AVAILABLE` / `C2WNET_AVAILABLE` with `#if canImport(<module>)`. The Podfile `post_install` that injects those flags disappears with the Podfile. Pitfalls: the xcframeworks are build outputs, and a missing `binaryTarget` path fails package resolution, so CI must build or download them first; `canImport` needs each framework to contain a module map. Not tested (no macOS here).
Final removal: `pod deintegrate`, delete `Podfile`, `Podfile.lock`, `Pods/`, and Pods `#include` lines in `ios/Flutter/*.xcconfig`.

## 5. Material: `material_ui` and M3 Expressive

### 5.1 Migration (rehearsed `[T]`)
Versions: `material_ui` 1.14.0 (2026-12-14), `cupertino_ui` 1.1.8 (2026-12-07). Weekly releases; Flutter >= 3.47.

1. `dart fix --apply --code=migrate_design_widgets`: 58 imports changed. It writes `material_ui: any`; change to `^1.14.0` and add `cupertino_ui: ^1.1.8`.
2. `lib/app.dart:3,41-45`: remove the `flutter_localizations` import and the delegate and locale lists:
```dart
localizationsDelegates: AppLocalizations.localizationsDelegates,
supportedLocales: AppLocalizations.supportedLocales,
```
gen-l10n (>= 3.50.2) emits the `material_ui` delegates once the dependency exists.
3. `lib/ui/widgets/chat/message_bubble.dart:642`: `MarkdownStyleSheet.fromTheme(theme)` no longer type-checks, because `flutter_markdown` wants the SDK `ThemeData`. Replace the discontinued package with `gpt_markdown` 1.4.2, which already uses `material_ui`.

Result: only those two sites produced errors; after changing them, 6/6 tests pass. (Site 3 used a temporary stub.)

**Pitfall: two unrelated type systems.** `Theme.of` from the SDK and from `material_ui` do not see each other. Packages still on the SDK library (`xterm`, `pdfx`, `flutter_inappwebview`, `qr_flutter`, `speech_to_text`, `flutter_foreground_task`) read a default light theme and may throw "No Material widget found". Options:
- `MaterialUiCompatibilityBridge` in `MaterialApp.builder` copies theme and localizations, but not `Material`, `Scaffold` or `ScaffoldMessenger` ancestors.
- Better: pass explicit colours, or wrap that one widget in the legacy `Material(type: MaterialType.transparency)`.
- Add a CI grep that fails on new `package:flutter/material.dart` or `cupertino.dart` imports.

[D] https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui

### 5.2 M3 Expressive status in `material_ui` 1.14.0 `[S]`
| Available | Not available |
|---|---|
| `StyleVariant.material3Expressive` on Icon, Elevated, Filled/tonal, Outlined, Text buttons and FAB | Button group, split button, FAB menu |
| `Springs` (standard/expressive, spatial/effects, 3 speeds) | Docked/floating toolbar |
| `MaterialShapes`, `RoundedPolygon`, `MaterialShapeBorder` (morphing) | Expressive navigation bar/rail |
| `LoadingIndicator` and theme | Wavy progress, expressive slider and lists |
| `Typography.material2025`, emphasized text styles | A single `ThemeData` switch |

`StyleVariant` is documented as under development, so visuals may change between minors: golden tests on our own components are the safety net.

Compiles and tested:
```dart
ThemeData expressiveTheme(ColorScheme scheme) => ThemeData(
  colorScheme: scheme,
  typography: .material2025(platform: TargetPlatform.android),
  iconButtonTheme: const .new(variant: .material3Expressive),
  filledButtonTheme: const .new(variant: .material3Expressive),
  outlinedButtonTheme: const .new(variant: .material3Expressive),
  elevatedButtonTheme: const .new(variant: .material3Expressive),
  textButtonTheme: const .new(variant: .material3Expressive),
  floatingActionButtonTheme: const .new(variant: .material3Expressive),
);
```
Springs: `controller.animateWith(SpringSimulation(Springs.expressiveDefaultSpatial, from, to, velocity))`. Spatial springs for position/size/shape; effects springs for colour/opacity.
Missing components: build toolbar, button group and navigation bar in our UI package from `Springs` and `MaterialShapes`. Third-party kits (`m3e_core`, `material_3_expressive`) exist, but each adds a third visual authority; use as reference. Dynamic colour: `dynamic_color` 2.1.0 supports `material_ui`.

### 5.3 Framework changes to know
- `ListTile` inside a coloured non-Material widget errors in debug (3.44). Wrap in `Material(color:)`, not `ColoredBox`/`Container(color:)`. The project uses many `ListTile`s: click through every settings screen in debug.
- Snackbars with an action no longer auto-dismiss (3.38): set `persist: false` or a deliberate dismiss.
- `FontWeight` now drives the `wght` axis of variable fonts (3.41); do not also set `FontVariation('wght')`.
- `WidgetSpan` order in RTL changed; Arabic is supported, so check chat bubbles.
- Already clean by grep: `WillPopScope`, `withOpacity`, `onReorder`, `cacheExtent`, `MaterialState*`.
- Useful additions: `MediaQueryData.displayCornerRadii`, `highContrast` on Android, `RoundedSuperellipseBorder` / `ClipRSuperellipse` (Apple corner shape), `RawMenuAnchor`, `CupertinoMenuAnchor`, `CupertinoSheetRoute`, `RepeatingAnimationBuilder`.
- `fontFamily: 'monospace'` appears 17 times. iOS has no family of that name, so it falls back to a proportional font. Bundle one variable mono font and expose it as a token.

## 6. Liquid Glass

### 6.1 Status `[S]`
- No export in `cupertino_ui` 1.1.8, and the engine has no `UIGlassEffect` integration.
- Official work: `flutter/packages`, branch `liquid_glass`, has a full Glass* suite. The port to `main` started in December 2026 with shaders and progressive blur, plus internal style variants; not exported as of 2026-12-26. Tracking: https://github.com/flutter/flutter/issues/170310, Reduce Transparency: https://github.com/flutter/flutter/issues/196170, plan: https://flutter.dev/blog/decoupling-material-cupertino
- No public date found. Do not plan a release around it.

### 6.2 Options today
| Option | For | Against |
|---|---|---|
| `liquid_glass_widgets` 1.33.0 (MIT, 2026-12-24) | Code lineage vendored by the official branch; iOS 26/27 styles; quality levels; no other dependencies | Imports SDK `cupertino` (needs `CupertinoUiCompatibilityBridge`); ~2 ms raster on iPhone 16 Pro is a README claim `[C]` |
| `cupertino_native_better` 2.26.1 | Real UIKit glass, exact system behaviour | Platform views: compositing cost, no Flutter content blended inside, weak test support |
| `liquid_glass_renderer` 1.0.0-dev | - | Prerelease; needs Flutter GPU. Avoid |
| Own `BackdropFilter` blur | Cheap, stable | Looks like iOS 15 material, not glass |

**Recommendation**: `liquid_glass_widgets` behind our own API, for floating chrome only. First check on one mid-range iPhone (e.g. iPhone 12 class) in profile mode; if chat scrolling misses its frame budget, drop to the package's lower quality level.

```dart
/// claw_ui: the only file allowed to import a glass package.
class ClawGlass({
  super.key,
  required final Widget child,
  final ShapeBorder shape = const RoundedSuperellipseBorder(
    borderRadius: BorderRadius.all(Radius.circular(24))),
}) extends StatelessWidget {
  // solid surface when: not iOS, highContrast, Reduce Transparency, low-power mode
}
```
(Shape of the API only; not compiled.) Flutter does not expose Reduce Transparency yet (issue above), so read `UIAccessibility.isReduceTransparencyEnabled` and its change notification through a channel.

HIG rules to encode: glass only on the navigation layer (tab bar, toolbars, composer, sheets); never on messages, lists or cards; never glass on glass; one tinted primary action per screen. Android gets M3 surfaces, not glass.

## 7. Rendering, performance and energy

### 7.1 Impeller `[S]`
- iOS: only renderer. Android: API >= 29 and not a Vivante GPU (`SDK/engine/src/flutter/shell/platform/android/flutter_main.cc:34,295`), Vulkan with OpenGL ES fallback. **API 26-28 devices (our minSdk range) still run Skia**, so test blur and shaders there, or raise minSdk to 29 as a product decision.
- `EnableImpeller=false` still works on Android. Do not ship it; use it only to isolate a bug.
- No SkSL warm-up. Remove any such step.

### 7.2 Blur rules
- Many blurs in one screen: wrap in `BackdropGroup` and use `BackdropFilter.grouped`, so the backdrop is captured once (`SDK/packages/flutter/lib/src/widgets/basic.dart:477,688`).
- Overlapping filters must not share a group.
- `ImageFilterConfig.blur(bounded: true)` avoids edge bleed, but each region then blurs separately: only the capture is shared.
- Never animate sigma; cross-fade opacity instead. Always clip.

### 7.3 HCPP platform views
Opt in with `<meta-data android:name="io.flutter.embedding.android.EnableHcpp" android:value="true"/>`. Needs API 34+ and Vulkan. **No `BackdropFilter`, image filter or overscroll stretch over a platform view** (`SDK/docs/platforms/android/Android-Platform-Views.md`). Keep off initially; the in-app browser is the only candidate, and it must have no translucent bar above it.

### 7.4 Energy worklist from the code
Perpetual `..repeat()` animations keep the display pipeline at full rate:
`typing_indicator.dart:21`, `terminal_output.dart:415`, `live_voice_overlay.dart:140,147,155`, `session_switcher_chip.dart:420`, `empty_state.dart:113`, `status_dot.dart:53`.
- `empty_state`, `status_dot`, `session_switcher_chip`: make finite, or run only on state change.
- The rest: wrap in `RepaintBoundary`, stop when not visible, on `AppLifecycleState != resumed`, and when `MediaQuery.disableAnimationsOf(context)`.
- Streaming tokens: coalesce UI updates to at most one per frame, and parse Markdown only for the last block. See `deps.md` section 3.
- `CADisableMinimumFrameDurationOnPhone=true` is right for 120 Hz scrolling, which makes idle animations more expensive.

Measure with `flutter run --profile` and DevTools. Suggested budgets (mine): p99 UI + raster < 8.3 ms while streaming on a 120 Hz device; zero frames in 10 s on an idle chat.

## 8. Native code: hooks and FFI

`hook/build.dart` (packages `hooks` 2.2.0, `code_assets` 2.2.0, `native_toolchain_c` 0.19.7) is on by default on stable and also runs in `flutter test`.

| Candidate | Verdict |
|---|---|
| `pty_helper.cpp` (CMake, JNI) | Good candidate as a hook + `dart:ffi` package, which removes CMake. Low urgency |
| Crypto / Ed25519 hot paths | Possible; first measure whether pure Dart is really a bottleneck |
| PRoot executables | Possible: Android copies a bundled dynamic asset unchanged to `jniLibs/lib/<abi>/` with its filename (`SDK/packages/flutter_tools/lib/src/isolated/native_assets/android/native_assets.dart:21-47`). But it is an executable posing as a library; **keep `src/main/jniLibs`**, no gain |
| WAMR / C2WNet static xcframeworks | **No**: Flutter throws on `StaticLinking()`. Keep SwiftPM `binaryTarget` |
| Alpine rootfs image | **No**: data assets are master only. Keep as Flutter asset or download |

For new platform calls, `ffigen` 23 (Objective-C) and `jnigen` 1.1.1 are stable. Existing method channels are fine; do not rewrite them for style.

## 9. Dart 3.12-3.14

### 9.1 Language `[T]`
Available: primary constructors (3.13), private named parameters (3.12), dot shorthands (3.10), null-aware elements (3.8), workspace globs (3.11). **Not available**: macros, augmentations (`augment` fails to parse), static extensions, anonymous methods.

Good fit for protocol models, compiled and tested in the lab:
```dart
enum FrameKind { req, res, event }
sealed class const Frame(final FrameKind kind);
final class const RequestFrame({
  required final String id,
  required final String method,
  final Map<String, Object?>? params,
}) extends Frame {
  this : super(.req);
  Map<String, Object?> toJson() =>
      {'type': kind.name, 'id': id, 'method': method, 'params': ?params};
}
extension type const SessionKey(String value);
```
Hand-written sealed classes like these make `freezed` and `json_serializable` unnecessary for wire frames; neither is used today.
Breaking in 3.13: `final`/`var` on ordinary parameters is an error.
Libraries: `Future.pause(d)`; `NetworkInterface.addresses` entries expose `prefixLength` and `broadcast` (subnet detection for LAN discovery); `rangeEquals` on typed data.
Source: https://raw.githubusercontent.com/dart-lang/sdk/3.14.4/CHANGELOG.md

### 9.2 Migration order
1. `dart migrate --dry-run --target-sdk=3.14.0`, then `--apply`. **Run before creating the workspace**: it rejects workspace roots.
2. Raise the constraint and run `dart format .` as one isolated commit. Formatting style follows the language version and changes for >= 3.13, so nearly every file moves. Add the hash to `.git-blame-ignore-revs`. Do this before parallel branches start.

### 9.3 Analysis options
Baseline: 571 issues, of which 496 come from generated protobuf. Proposed root file:
```yaml
include: package:flutter_lints/flutter.yaml
analyzer:
  exclude: [build/**, android/**, ios/**, lib/generated/**, "**/*.pb.dart"]
  language:
    strict-inference: true
  errors:
    unawaited_futures: warning
linter:
  rules:
    - unawaited_futures
    - discarded_futures
    - cancel_subscriptions
    - close_sinks
    - no_raw_types
    - no_dynamic_casts
```
`no_raw_types` and `no_dynamic_casts` replace `strict-raw-types` and `strict-casts`. Enable strict rules in new packages at once; in the app as a ratchet. I did not run this exact file against the app; expect a large first count.
Analyzer plugins now use a top-level `plugins:` key, not `analyzer: plugins:`. `riverpod_lint` 3.2.0 uses the new form.

## 10. Structure: pub workspace

App stays at the root, so `android/`, `ios/`, `scripts/` and the l10n paths do not move.
```
pubspec.yaml                  app + workspace root
packages/hermes_protocol/     pure Dart: Hermes frames, codecs, client state machine
packages/openclaw_protocol/   pure Dart: OpenClaw gateway/node frames, handshake
packages/claw_core/           pure Dart: agent loop, providers, sessions, tool contracts
packages/claw_ui/             Flutter: tokens, themes, ClawGlass, expressive components
```
Root:
```yaml
environment:
  sdk: ^3.14.0
  flutter: ^3.50.4
workspace:
  - packages/*
dependencies:
  hermes_protocol: any
  claw_ui: any
```
Member:
```yaml
name: hermes_protocol
publish_to: none
environment:
  sdk: ^3.14.0
resolution: workspace
dev_dependencies:
  test: any
  lints: ^6.1.0
```
Verified in `/home/user/lab/flutter-platform/ws` `[T]`:
- One root `pubspec.lock` and one resolution. `flutter analyze` at the root covers all members.
- `dart test packages/hermes_protocol` runs without Flutter.
- `flutter test` at the root runs **only the root's tests**. `flutter test packages/claw_ui` works from the root.
- `gen-l10n` at the root is unaffected.

Rules and pitfalls:
- Pure packages must not import `flutter`, `dart:ui`, Riverpod or path_provider. Pass in directories, clock, sockets and secure storage. Payoff: protocol conformance tests run with plain `dart test` against real Hermes/OpenClaw processes in CI.
- One version of each dependency for the entire workspace; a member cannot hold back an upgrade.
- `dependency_overrides` go in the root only.
- Keep all ARB files in the app; `claw_ui` takes strings as parameters.
- Skip melos: `dart pub workspace list --json` plus a shell loop is enough for four packages.
- Extract protocols first (new code). Move the existing agent core only after its Flutter imports are cut.

### 10.1 l10n cleanup
- Delete `lib/l10n/app_localizations*.dart` (21 files): stale duplicates of `lib/generated/`, imported by nothing.
- Use generated delegates and locales (5.1).
- CI: run `flutter gen-l10n` and `git diff --exit-code lib/generated`.

## 11. Riverpod

Current stable: `flutter_riverpod` 3.5.0 (already on `material_ui`). `riverpod_generator` 4.0.10 works with `build_runner`.
**Recommendation: no codegen.** Riverpod's page answers "should I use it" with "Only if you already use code-generation for other things" (https://riverpod.dev/docs/concepts/about_code_generation). The project uses none, macros are not coming, and it has only about 65 providers: 54 `Provider`, 6 `FutureProvider`, 4 `StreamProvider`, 1 `NotifierProvider`.

The real problem is shape: one 3,651-line file, and **1 `.select(` against 70 `ref.watch(`** in `lib/`. Actions:
1. Split `app_providers.dart` by feature.
2. Replace mutable services in `Provider` with `Notifier`/`AsyncNotifier` holding immutable state.
3. Use `.select` for streaming text, connection status and unread counts; keep the streaming message in its own provider, so only one bubble rebuilds.
4. `autoDispose` for per-screen state. Riverpod pauses a widget's subscriptions when its `TickerMode` is off (`flutter_riverpod-3.5.0/lib/src/core/consumer.dart:402-410`), so **sockets and the agent loop must be owned by services, not by what a widget watches**.
5. Failed providers retry automatically up to 10 times, 200 ms to 6.4 s apart (`riverpod-3.5.0/lib/src/core/provider_container.dart:1057`; `Error` subclasses are excluded). Set `ProviderScope(retry: (_, _) => null)` and opt in where wanted, so a provider that calls a paid API or a gateway with its own reconnect logic does not repeat requests.

## 12. Tests, previews, CI

- Widget Previewer is stable since 3.47: `@Preview(name:, group:)` from `package:flutter/widget_previews.dart`; `flutter widget-preview start`. It runs in a browser: code that *calls* `dart:io`/FFI fails, another reason for `claw_ui` to be pure UI. Add `.widget_preview/` to `.gitignore`.
- Goldens: run on one OS only. For `claw_ui`: light/dark, 1.0/2.0 text scale, RTL. Widget tests do not run real glass shaders with device fidelity; check glass on devices.
- `flutter test` has `--total-shards`, `--shard-index`, `--coverage`.
- Accessibility: `expect(tester, meetsGuideline(androidTapTargetGuideline))`, `textContrastGuideline`.

No analyze/test CI exists today (only `l10n.yml` and `build-ios-sandbox.yml`). Add:
```yaml
name: ci
on: [push, pull_request]
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with: { distribution: temurin, java-version: "17" }
      - run: |
          git clone --depth 1 -b 3.50.4 https://github.com/flutter/flutter "$RUNNER_TEMP/flutter"
          echo "$RUNNER_TEMP/flutter/bin" >> "$GITHUB_PATH"
      - run: flutter pub get --enforce-lockfile
      - run: dart format --set-exit-if-changed lib test packages
      - run: flutter gen-l10n && git diff --exit-code lib/generated
      - run: flutter analyze
      - run: "! grep -rnE \"package:flutter/(material|cupertino).dart\" lib packages"
      - run: flutter test
      - run: |
          for p in packages/*/; do
            if grep -q 'sdk: flutter' "$p/pubspec.yaml"; then flutter test "$p"; else dart test "$p"; fi
          done
      - run: flutter build apk --debug --target-platform android-arm64
```
Not executed. Generated files must be formatted or excluded, or the format step fails. If `.env` stays a declared asset, CI must create a dummy one. Add a macOS job with `flutter build ios --no-codesign`.

## 13. Order of work

1. Section 2 toolchain, `flutter_contacts` and `flutter_inappwebview`. **Gate: debug and release APK build; PRoot starts on a device.**
2. `dart migrate`, constraint bump, single format commit.
3. `material_ui` migration and Markdown replacement. Gate: 0 analyzer errors.
4. Remaining upgrades (`deps.md`), protobuf regeneration, l10n cleanup, CI.
5. Workspace and protocol packages.
6. iOS: SceneDelegate fix now; SwiftPM runtime package needs a Mac.
7. `claw_ui` tokens and components, then redesign.
8. HCPP, built-in Kotlin, target 37: later, separately.

Steps 1-4 touch almost every file. Finish them before parallel feature work.

## 14. Not verified
- No APK or iOS build completed, no device or emulator, no performance or energy measurement.
- Swift, SwiftPM, CI YAML, `useLegacyPackaging` and `ClawGlass` snippets were not run.
- Liquid Glass cost figures are from the package README.
- Lab copies: `/home/user/lab/flutter-platform/app` (migrated app), `.../ws` (workspace), `.../tmpl` (clean 3.50.4 template). Logs: `gradle2.log`, `gradle3.log`, `gradle4.log` there.
