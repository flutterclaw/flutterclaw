# FlutterClaw: dependency modernisation plan (verified 2026-12-26)

Toolchain: Flutter 3.50.4 stable (2026-12-21, latest per https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json), Dart 3.14.4.

## 0. Bottom line

1. The proposed pubspec (section 6) resolves with **no `dependency_overrides`**. In a lab copy, after the edits in section 4, `flutter analyze` shows **0 errors** and all **6 tests pass**. No app build, device run or Gradle/Xcode build was done.
2. **The Android build as committed should be rejected by Flutter 3.50.4** (from source, not run). `packages/flutter_tools/gradle/src/main/kotlin/DependencyVersionChecker.kt` throws below Gradle 9.3.1, AGP 9.1.1 and KGP 2.4.10. The repo has Gradle 8.14 (`android/gradle/wrapper/gradle-wrapper.properties`), AGP 8.11.1 and Kotlin 2.2.20 (`android/settings.gradle.kts`). This is P0.
3. Discontinued package: `flutter_markdown` 0.7.7+1 (pub.dev `isDiscontinued`, replacedBy `flutter_markdown_plus`). Recommended replacement is **`gpt_markdown`**, not the official successor (section 3).
4. Flutter 3.50 deprecates `package:flutter/material.dart` and `cupertino.dart` in favour of `material_ui` / `cupertino_ui` (https://flutter.dev/blog/whats-new-in-flutter-3-50). Their types are **not interchangeable** with the SDK ones.
5. CocoaPods trunk became read-only 2026-12-02 (https://blog.cocoapods.org/CocoaPods-Specs-Repo/), and Flutter plans to remove the fallback. With the proposed set, only `flutter_tts` lacks SwiftPM.

Lab artefacts (kept, outside the repo):
- `/home/user/lab/deps/app`: migrated, analyzer-clean copy.
- `/home/user/lab/deps/migration.patch`: diff of `lib/` + pubspec against the original (excludes `wa_proto.pb.dart`; see 4.1).
- `/home/user/lab/deps/pubspec.final.yaml`

Note: `/home/user/flutterclaw` already had uncommitted changes in `pubspec.lock`, `analysis_options.yaml` and `lib/generated/app_localizations.dart` (mtime before this task; not made by me). "Current" below is the committed `HEAD:pubspec.lock`.

## 1. Every dependency

Latest version and publish date: `https://pub.dev/api/packages/<name>`; health: `/score` and `/publisher`. SPM and AGP columns were read from the plugin sources in the pub cache for the **proposed** versions. "KGP-free" means it does not force the Kotlin Gradle Plugin on AGP 9 (conditional or built-in Kotlin). "-" means pure Dart. 16 KB: see 5.3.

| Package | Current | Latest (date) | Publisher / health | iOS SPM | AGP9 | Uses | Verdict |
|---|---|---|---|---|---|---|---|
| firebase_core | 4.5.0 | 5.3.0 (12-14) | firebase.google.com, good | yes | KGP-free | main.dart | UPGRADE; better REMOVE (2.2) |
| firebase_analytics | 12.1.3 | 13.2.0 (12-14) | firebase, good | yes | KGP-free | app.dart, analytics_service.dart | UPGRADE; better REMOVE |
| intl | 0.20.2 | 0.20.3 (06-25) | dart.dev | - | - | l10n | UPGRADE, pin `^0.20.3` (not `any`) |
| cupertino_icons | 1.0.8 | 2.0.0 (09-29) | flutter.dev | - | - | font only | UPGRADE (keep: Cupertino widgets need the font) |
| dio | 5.9.2 | 5.11.1 (09-04) | flutter.cn, good | - | - | 22 files | UPGRADE |
| http | 1.6.0 | 1.7.0 (12-10) | dart.dev | - | - | oauth_service, 4 whatsapp files | UPGRADE; optionally fold into dio |
| web_socket_channel | 3.0.3 | 3.0.3 (2025-04) | tools.dart.dev | - | - | gateway, channels | KEEP |
| shelf | 1.4.2 | 1.4.3 (10-16) | tools.dart.dev | - | - | gateway_server | UPGRADE |
| shelf_web_socket | 3.0.0 | 3.0.0 (2025-01) | tools.dart.dev | - | - | gateway_server | KEEP |
| path | 1.9.1 | 1.9.1 | dart.dev | - | - | 7 files | KEEP |
| path_provider | 2.1.5 | 2.1.7 (12-17) | flutter.dev | yes (FFI) | ok (jni) | 9 files | UPGRADE |
| html | 0.15.6 | 0.15.8 | tools.dart.dev | - | - | web_tools | UPGRADE |
| flutter_local_notifications | 21.0.0 | 23.2.0 (12-15) | dexterx.dev, good | yes | built-in Kotlin, **compileSdk 37** | 2 files | UPGRADE |
| flutter_secure_storage | 10.0.0 | 11.2.0 (09-16) | steenbakker.dev | yes | KGP-free | 3 files | UPGRADE (read 2.1) |
| uuid | 4.5.3 | 4.7.0 | yuli.dev | - | - | 16 files | UPGRADE |
| crypto | 3.0.7 | 3.0.8 | dart.dev | - | - | 6 files | UPGRADE |
| collection | 1.19.1 | 1.19.1 | dart.dev | - | - | **no imports** | REMOVE |
| json_annotation | 4.11.0 | 4.12.0 | google.dev | - | - | **none** | REMOVE |
| freezed_annotation | 3.1.0 | 3.1.0 | dash-overflow | - | - | **none** | REMOVE |
| riverpod | 3.2.1 | 3.5.0 (11-06) | dash-overflow | - | - | **none** (flutter_riverpod only) | REMOVE direct |
| flutter_riverpod | 3.3.1 | 3.5.0 (11-06) | dash-overflow | - | - | 29 files | UPGRADE (no code changes) |
| logging | 1.3.0 | 1.3.0 | dart.dev | - | - | 70 files | KEEP |
| flutter_foreground_task | 9.2.1 | 11.0.3 (09-07) | pravera.me, ok | yes | built-in Kotlin | background_service, main | UPGRADE (no compile errors) |
| live_activities | 2.4.7 | 2.6.1 (11-22) | dimitridessus.fr, small | yes | KGP-free | live_activity_service only | UPGRADE now, REPLACE later (2.3) |
| smooth_page_indicator | 1.2.1 | 3.0.0 (08-21) | codeness.ly | - | - | onboarding_screen.dart:230 | UPGRADE; REMOVE in redesign (~40 lines) |
| url_launcher | 6.3.2 | 6.3.3 | flutter.dev | yes | ok | 6 files | UPGRADE |
| package_info_plus | 9.0.0 | 10.2.2 (10-01) | fluttercommunity | yes | KGP-free | 1 | UPGRADE |
| flutter_markdown | 0.7.7+1 | discontinued | flutter.dev | - | - | message_bubble, copyable_code_block | **REPLACE** with gpt_markdown |
| markdown | 7.3.0 | 7.4.0 | tools.dart.dev | - | - | only the removed code-block builder | REMOVE direct |
| image_picker | 1.2.1 | 1.2.4 | flutter.dev | yes | ok | 4 | UPGRADE |
| file_picker | 8.3.7 | 13.6.3 (12-13) | victorcarreras.dev, active | yes | conditional | chat_screen, workspace_pick_tools | UPGRADE (breaking) |
| audio_session | 0.1.25 | 0.2.4 (06-29) | ryanheise.com | yes | KGP-free | 2 | UPGRADE (see 2.1) |
| just_audio | 0.9.46 | 0.10.6 (06-29) | ryanheise.com | yes | KGP-free | 4 | UPGRADE |
| audio_service | 0.18.18 | 0.18.19 | ryanheise.com | yes | KGP-free | audio_player_service, media_tools | KEEP; re-evaluate (2.4) |
| record | 6.2.0 | 7.2.0 (11-11) | llfbandit, good | yes | built-in | 2 | UPGRADE (see 2.1) |
| speech_to_text | 7.3.0 | 7.5.0 (09-14; 7.6 beta) | csdcorp | yes | built-in | 3 | UPGRADE |
| flutter_tts | 4.2.5 | 4.2.5 (2026-01) | eyedeadevelopment, slow | **no** | **applies KGP + `kotlinOptions`** | text_to_speech_service | **REPLACE** (2.5) |
| share_plus | 10.1.4 | 13.3.1 (10-01) | fluttercommunity | yes | conditional | 2 | UPGRADE |
| geolocator | 14.0.2 | 14.2.0 (12-07) | baseflow.com | yes | ok | 2 | UPGRADE |
| device_calendar | 4.3.3 | 4.3.3 (**2024-09**) | builttoroam, stale; needs timezone ^0.9 | no | legacy | calendar_tools | **REPLACE** with device_calendar_plus 0.12.0 (bullet.to, 10-20, SPM, AGP9). Alternative `eventide` 3.0.0 needs Flutter >=3.47 |
| flutter_contacts | 2.0.0 | 2.6.4 (12-06) | quis.co, active | yes | built-in | contacts_tools | UPGRADE |
| health | 13.3.1 | 14.0.0 (11-20) | carp.dk | yes | conditional, **compileSdk 37** | health_tools | UPGRADE |
| timezone | 0.11.0 | 0.11.2 | tools.dart.dev | - | - | 3 | UPGRADE; **delete the override** |
| shared_preferences | 2.5.4 | 2.5.6 | flutter.dev | yes | ok | **no imports** | REMOVE direct |
| flutter_inappwebview | 6.1.5 | 6.1.5 stable (**2024-10**); 6.2.0-beta.3 (2026-02) | pichillilorenzo, weak | stable no / beta yes | stable **breaks AGP 9** / beta ok | browser_overlay, oauth_service, headless_browser_tool | UPGRADE to **exact `6.2.0-beta.3`** (2.6) |
| protobuf | 2.1.0 | 6.1.0 (09-11) | google.dev | - | - | wa_proto.pb*.dart | UPGRADE (4.1) |
| fixnum | 1.1.1 | 1.1.1 | dart.dev | - | - | whatsapp | KEEP |
| cryptography | 2.9.0 | 2.9.0 (2025-11) | dint.dev | - | - | 9 whatsapp files | KEEP |
| pointycastle | 3.9.1 | 4.0.0 (2025-02) | bouncycastle.org | - | - | 4 | UPGRADE (no code changes) |
| qr_flutter | 4.1.0 | 4.1.0 (**2023-05**) | theyakka, stale but works | - | - | whatsapp_pairing_status_card | KEEP; swap to pretty_qr_code 3.6.0 in redesign |
| flutter_curve25519 | 0.1.2 | 0.1.2 (**2023-03**) | unverified, pure Dart, MIT | - | - | noise_crypto.dart:109,131 | KEEP (vendor ~1.5k lines). `cryptography` has no XEdDSA sign/verify, so it is **not** a drop-in |
| xterm | 4.0.0 | 4.0.0 (**2024-02**) | terminal.studio, stale | - | - | terminal_output.dart | KEEP; watch |
| flutter_svg | 2.2.4 | 2.6.0 (12-11) | flutter.dev | - | - | 2 | UPGRADE |
| pdfx | 2.9.2 | 2.11.1 (11-27) | serge.software | yes | conditional | pdf_service | UPGRADE (`pdfrx` 3.9.1 is the more active alternative; not needed) |
| connectivity_plus | 7.0.0 | 7.3.2 | fluttercommunity | yes | ok | 1 | UPGRADE to 7.3.1 (7.3.2 vs geolocator 14.2.0 clash on Linux-only `dbus`) |
| battery_plus | 7.0.0 | 7.1.2 | fluttercommunity | yes | conditional | 1 | UPGRADE |
| mailer | 6.6.0 | 7.4.0 (12-23) | unverified, active | - | - | email_service | UPGRADE (no code changes) |
| mobile_scanner | 7.2.0 | 7.5.1 (12-11; 8.0 beta) | steenbakker.dev | yes | conditional | qr_tools | UPGRADE |
| csv | 6.0.0 | 9.0.0 (12-24) | unverified, active | - | - | spreadsheet_tools:84,233 | UPGRADE (breaking) |
| flutter_animate | 4.5.2 | 4.5.2 (**2024-11**) | gskinner.com | - | - | 6 files | KEEP; prefer framework animations in redesign |
| firebase_core_platform_interface (dev) | 6.0.2 | 8.2.0 | firebase | - | - | widget_test | UPGRADE (goes away with Firebase) |
| flutter_lints (dev) | 6.0.0 | 6.0.0 | flutter.dev | - | - | | KEEP |
| flutter_launcher_icons (dev) | 0.14.4 | 0.14.4 (2025-06) | fluttercommunity | - | - | tool | REMOVE: its `cli_util ^0.4` blocks flutter_svg 2.6. Use `dart pub global activate` |

New: `material_ui` 1.14.0, `cupertino_ui` 1.1.8 (flutter.dev), `gpt_markdown` 1.4.2 (useval.ai), `device_calendar_plus`, `dynamic_color` 2.1.0 (material.io; Android Material You).

## 2. Behaviour changes the analyzer will not catch

### 2.1 Per package
- **flutter_secure_storage 11**: legacy ciphers and `encryptedSharedPreferences` removed; data must have been migrated by v10. The repo's pubspec history only shows `^10.0.0` (added 2026-03-24), so risk is low. Test an upgrade-in-place from 1.0.19 on a real Android device before release; this holds API keys. minSdk 24, compileSdk 37.
- **record 7**: the built-in background recording service is **removed** (https://github.com/llfbandit/record/blob/main/doc/bg_recording.md). Android live voice in the background needs a foreground service with type `microphone` (manifest only declares `dataSync|remoteMessaging`). `manageAudioSession(false)` in pcm_audio_stream_service.dart:40 still compiles.
- **audio_session 0.2**: `AUDIO_SESSION_MICROPHONE` defaults to 0 on iOS. The app does not call its record-permission API, so no action; set it to 1 if that changes.
- **permission_handler_apple** (transitive via live_activities): its SPM manifest derives permission macros from Info.plist / env vars. Verify the generated set in the first iOS build (`PERMISSION_HANDLER_VERBOSE=1`).
- **flutter_local_notifications 22/23**: compileSdk 37, AGP 9.1.1 minimum, explicit background-activity-launch denial. Retest notification taps (home_screen.dart).
- **just_audio 0.10**: `ConcatenatingAudioSource` deprecated; live_voice_overlay.dart:58,230 should use `AudioPlayer.setAudioSources` / `addAudioSource`.
- **health 14**: `getHealthAggregateDataFromTypes` throws (not used). Android read behaviour with write-only permission changed.
- **csv 9**: `dynamicTyping` keeps lossy numbers as strings.
- **flutter_contacts / foreground_task**: compile unchanged; follow foreground_task's migration doc for 11.0.
- **Deprecations left (info only)**: `Share.share` -> `SharePlus.instance.share(ShareParams(text:, subject:))` (chat_commands.dart:406, device_tools.dart:357); speech_to_text `localeId/listenFor/pauseFor` move into `SpeechListenOptions` (speech_to_text_service.dart:71-73).

### 2.2 Firebase (REMOVE recommended; product decision)
Used only for analytics (main.dart, app.dart, analytics_service.dart, firebase_options.dart). `android/app/google-services.json` and `ios/Runner/GoogleService-Info.plist` are not in the repo, yet `com.google.gms.google-services` is applied, so a clean Android build needs that file. Removing it drops two SDKs, the Gradle plugin, the `.env` requirement and startup work, and suits a local-first agent.

### 2.3 live_activities
Its Android side pulls `com.google.firebase:firebase-messaging:24.0.0`, and it brings `permission_handler` and `image` as Dart dependencies. The app calls only init/create/update/end (live_activity_service.dart:18-129). A ~100-line ActivityKit method channel in Runner replaces all of it; the widget extension already exists (`ios/FlutterClawWidgets`).

### 2.4 Audio keep-alive (energy and App Review)
`lib/services/ios_background_audio_service.dart:61` loops `assets/audio/silence.mp3` to keep the gateway alive on iOS, and `background_service.dart:281` runs a 5 s repeat event with `allowWakeLock: true`. Silent audio is a likely App Review 2.5.4 rejection and drains battery. Remove it, then check whether just_audio + audio_service are still justified (they are for TTS/lock-screen playback). Separately, Android 15+ caps `dataSync` foreground services at 6 h per 24 h; the architecture owner should pick another type.

### 2.5 Replace flutter_tts
The only plugin left with no SwiftPM and unconditional `apply plugin: 'kotlin-android'` + Groovy `kotlinOptions` (`flutter_tts-4.2.5/android/build.gradle:31,54`). It forces `android.builtInKotlin=false`, which disappears in AGP 10. The app uses speak/synthesize-to-file, voice list, rate/pitch and iOS audio category: a Swift `AVSpeechSynthesizer` + Kotlin `TextToSpeech` channel of roughly 200 lines total. `flutter_tts_plus` 1.0.0 (SPM) exists but is unverified with almost no users; not recommended.

### 2.6 flutter_inappwebview
Stable 6.1.5's Android package 1.1.3 calls `getDefaultProguardFile('proguard-android.txt')`, which AGP 9 rejects (https://github.com/pichillilorenzo/flutter_inappwebview/issues/2852). 6.2.0-beta.3 uses `-optimize` and ships SPM; it resolved and analyzed with no code changes. Pin exactly. If beta is unacceptable, the fallback is `webview_flutter` 4.14.1, but headless_browser_tool (HeadlessInAppWebView, CookieManager) would need a rewrite (L/XL), so take the beta and test the browser tool.

## 3. Streaming markdown choice

| Candidate | Version / date / adoption | material_ui | Streaming | LaTeX / code hl / tables | Verdict |
|---|---|---|---|---|---|
| **gpt_markdown** | 1.4.2, 12-11, verified publisher, 243k dl/30d | **native** (31 files) | yes: re-renders only the unsettled part (`lib/streaming/stream_split.dart`), built-in reveal animations | yes / yes (`codeBuilder`) / yes | **choose** |
| flutter_markdown_plus | 1.1.0, 12-10, 1.13M dl/30d | SDK material only | none, re-parses whole document | ext / custom / yes | reject: `MarkdownStyleSheet.fromTheme(theme)` fails to type-check against material_ui `ThemeData` (reproduced, message_bubble.dart:642) and its internal `Theme.of` cannot see a material_ui theme |
| flutter_smooth_markdown | 0.12.6, 12-16, unverified, 4.9k dl | SDK material (39 files) | best on paper (incremental parser, slivers) | yes | reject: maturity, and pulls super_clipboard (native Rust), cached_network_image, build hooks |
| markdown_widget | 2.3.2+8, **2025-04** | SDK material | none | highlight 0.7.0 (2021) | reject |
| streaming_markdown | 0.0.7, 173 dl | - | - | - | reject |
| custom on package:markdown | - | - | build it | build it | not justified |

Performance statements are from reading source, **not benchmarked**. Risks of gpt_markdown: fast release cadence and young `val_*` 1.0.0 dependencies (published 12-07), so commit the lockfile and add golden tests for chat bubbles.

Implementation notes (`GptMarkdown`, `lib/gpt_markdown.dart`):
- Streaming is data, not a `Stream`: rebuild with longer text and set `isStreaming`. **Remove `key: ValueKey(text.length)`** (message_bubble.dart:353), which rebuilt everything per token, and delete `_sanitizeStreamingMarkdown` (message_bubble.dart:~1188).
- `animation:` defaults to none; in that mode test whether per-token cost is acceptable. If an animation is enabled, the incremental view is used (not with custom `components`). Respect reduced motion.
- Selection: wrap in `SelectionArea`. Links: `onLinkTap(url, title)`. Images: `imageBuilder(context, url, width, height)`; port the error placeholder from message_bubble.dart:365-395 (the lab patch does not).
- `$...$` math needs `useDollarSignsForLatex: true` (off by default; leaving it off avoids mangling shell variables and prices).
- The lab patch passes a base `style:` only; map headings etc. via `styleSheet: GptMarkdownStyleSheet(...)`.

```dart
GptMarkdown(
  text,
  style: TextStyle(color: colors.onSurface, fontSize: 15, height: 1.4),
  isStreaming: widget.message.isStreaming,
  codeBuilder: (context, name, code, closed) => CopyableCodeBlock(code: code),
  onLinkTap: (url, title) { final u = Uri.tryParse(url); if (u != null) launchUrl(u); },
)
```

## 4. Migration work (compile errors, classified)

First analyze with the new set: 518 errors = protobuf 498, markdown ~9, device_calendar 6, curve25519 3 (only because I had first dropped it; kept now), csv 2, file_picker 2 (+2 follow-on).

Recommended order:

### 4.1 protobuf 6 (498 errors, one command)
All are the generated `createRepeated()` helpers, unused elsewhere:
```bash
sed -i -E '/static \$pb\.PbList<([A-Za-z0-9_]+)> createRepeated\(\) => \$pb\.PbList<\1>\(\);/d' lib/whatsapp/proto/wa_proto.pb.dart
```
No `.proto` file is in the repo, so regeneration is not possible from what is committed. Analyzer-clean is not a wire test: add a round-trip test for WhatsApp messages (or drop the in-app WhatsApp stack if the Hermes plan makes it redundant).

### 4.2 Material/Cupertino decoupling
```bash
dart fix --apply --code=migrate_design_widgets   # touched 59 files
```
- **Caveat:** `dart fix` also applies `missing_dependency` and re-added `flutter_markdown`, `device_calendar` and `flutter_curve25519` as `any` to pubspec.yaml. Check `git diff pubspec.yaml` afterwards.
- Then fix the one ambiguity in `lib/app.dart`:
```dart
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
```
- `flutter gen-l10n` (3.50.4) already emits the material_ui import for `lib/generated`.
- Delete the 22 tracked `lib/l10n/*.dart` files: `l10n.yaml` outputs to `lib/generated`, so they are stale duplicates and raise deprecations.
- Third-party widgets that still import SDK material (xterm, inappwebview, qr_flutter, speech_to_text, foreground_task, pdfx, photo_view) compile, but they read the **SDK** `Theme`, not yours. Pass explicit colours and visually check them in dark mode.

### 4.3 Package API changes (all applied in the lab patch)
| File | Before | After |
|---|---|---|
| spreadsheet_tools.dart:84 | `CsvToListConverter(fieldDelimiter:, shouldParseNumbers: true, allowInvalid: true).convert(s)` | `Csv(fieldDelimiter: d, autoDetect: false, dynamicTyping: true).decode(s)` |
| spreadsheet_tools.dart:233 | `const ListToCsvConverter().convert(rows)` | `Csv().encode(rows)` (check `lineDelimiter` on append) |
| chat_screen.dart:383 | `FilePicker.platform.pickFiles(..., withData: true)`; `file.bytes` | `FilePicker.pickFile(type:, allowedExtensions:)` returns `PlatformFile?`; `await file.readAsBytes()` |
| workspace_pick_tools.dart:125 | `FilePicker.platform.pickFiles()`; `pick.files.first` | `FilePicker.pickFile()`; use the result directly (`.path`, `.name`) |
| calendar_tools.dart | `DeviceCalendarPlugin()`, result wrappers | `DeviceCalendar.instance` (below) |
| copyable_code_block.dart | `MarkdownElementBuilder` | plain `CopyableCodeBlock(code:)` widget |
| message_bubble.dart:352, 639 | `MarkdownBody` / `MarkdownStyleSheet` | `GptMarkdown` (section 3) |

Calendar:
```dart
final _cal = DeviceCalendar.instance;
if (await _cal.requestPermissions() != CalendarPermissionStatus.granted) { /* error */ }
final names = {for (final c in await _cal.listCalendars()) c.id: c.name};   // readOnly, not isReadOnly
final events = await _cal.listEvents(start, end, calendarIds: id == null ? null : [id]);
// e.eventId, e.calendarId, e.title, e.startDate, e.endDate, e.isAllDay, e.location, e.description
final newId = await _cal.createEvent(
  calendarId: id, title: t, startDate: s, endDate: e,       // null id = default calendar
  location: loc, description: desc,
  reminders: min == null ? null : [Duration(minutes: min)],
);
```
Check the new iOS/Android permission declarations in the plugin README, and test all-day and timezone behaviour on devices.

### 4.4 Other new-set warnings
5 `unawaited_return_in_try_block` (mcp_transport.dart:132, qr_tools.dart:50,52, web_tools.dart:310, signal_store.dart:318): these are real error-handling bugs (the `catch` never sees the async error). Add `await`.

## 5. Native layer

### 5.1 Android build files
| Item | Before | After |
|---|---|---|
| Gradle wrapper | 8.14 | **9.5.0** (Flutter template; 9.9.4 exists but exceeds Flutter's max known) |
| AGP | 8.11.1 | **9.3.1** (9.5.3 exists; Flutter max known 9.4) |
| Kotlin | 2.2.20 | **2.4.20** (error below 2.4.10) |
| google-services | 4.3.15 | 4.6.0 on Google Maven (unverified with AGP 9), or delete with Firebase |
| desugar_jdk_libs | 2.1.4 | 2.1.5 |
| compileSdk | `flutter.compileSdkVersion` (36) | **37** (flutter_local_notifications, secure_storage, health, permission_handler) |
| targetSdk | 36 | 36 (Play requirement since 2026-08-31, https://developer.android.com/google/play/requirements/target-sdk) |
| minSdk | 26 | 26 |
| Java | 17 | 17 (JDK 21 runs Gradle fine) |

Template versions: `flutter_tools/lib/src/android/gradle_utils.dart:34-47`.

`android/app/build.gradle.kts`:
```kotlin
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
android {
    compileSdk = 37
    // delete kotlinOptions { jvmTarget = ... }  (error in Kotlin 2.4 Kotlin DSL)
    packaging { jniLibs { useLegacyPackaging = true } }  // PRoot must be extracted to be exec'd
}
kotlin { compilerOptions { jvmTarget.set(JvmTarget.JVM_17) } }
```
Remove `android:extractNativeLibs="true"` from the manifest in favour of the DSL above. Keep `android.builtInKotlin=false` and `android.newDsl=false` in gradle.properties until flutter_tts is gone (Flutter requires all plugins on built-in Kotlin before opting into the new DSL).

`flutter_tts` under KGP 2.4.20 is the most likely first build failure; nothing here was Gradle-built.

### 5.2 iOS
- Plugins without SPM: with the proposed set only `flutter_tts` (path_provider_foundation has no native build). Remaining CocoaPods: flutter_tts plus the local `WAMR` and `C2WNet` pods.
- Local pods keep working with trunk frozen, but Flutter will drop the fallback. Move both xcframeworks to a local Swift package with `.binaryTarget`, replace the Podfile `post_install` `-DWAMR_AVAILABLE`/`-DC2WNET_AVAILABLE` injection with `#if canImport(...)` or `swiftSettings`. The xcframeworks are built by `scripts/build-*-ios.sh`, not committed.
- Deployment target: firebase_core/analytics, health and image_picker_ios declare iOS 15.0. The project mixes 15.5 (3 configs) and 16.2 (3 configs) with Podfile 15.5 and CLAUDE.md "15.0". Unify (>= 15.5; the design owner may raise it).
- UIScene is already adopted (Info.plist:29, SceneDelegate.swift).
- Ensure SwiftPM is not disabled (3.50 warns on every CLI command).

### 5.3 16 KB page size
- Committed PRoot binaries: arm64-v8a and x86_64 LOAD alignment `0x4000` (compliant); armeabi-v7a `0x1000` (not required for 32-bit). Checked with NDK `llvm-readelf -lW`.
- `ptyhelper` and the transitive `jni` library build with NDK 28.2, which aligns to 16 KB by default.
- Plugin native code comes from ML Kit barcode 17.3.0 and CameraX 1.6.1 (mobile_scanner). pdfx uses the platform PdfRenderer. I did not inspect the AARs: run `check_elf_alignment.sh` or `zipalign -c -P 16 -v 4` on the first release APK.

### 5.4 Performance/energy extras (optional)
`native_dio_adapter` 1.8.0 (flutter.cn) routes dio through Cronet/NSURLSession (HTTP/2 and 3, connection reuse, system proxy). Validate SSE streaming before adopting.

## 6. Final resolving pubspec.yaml

`connectivity_plus` is `^7.3.1` (resolves 7.3.1). `flutter_tts`, `live_activities` and Firebase stay until replaced or removed.

```yaml
name: flutterclaw
description: "Standalone AI assistant for iOS and Android. Runs an agent and a Hermes/OpenClaw compatible gateway on your phone."
publish_to: 'none'
version: 1.0.19+20

environment:
  sdk: ^3.14.0
  flutter: ">=3.50.0"

dependencies:
  flutter:
    sdk: flutter
  flutter_localizations:
    sdk: flutter

  # Design libraries (decoupled from the SDK since Flutter 3.47; SDK copies deprecated in 3.50)
  material_ui: ^1.14.0
  cupertino_ui: ^1.1.8
  cupertino_icons: ^2.0.0
  dynamic_color: ^2.1.0
  flutter_svg: ^2.6.0
  flutter_animate: ^4.5.2
  smooth_page_indicator: ^3.0.0
  flutter_curve25519: ^0.1.2
  qr_flutter: ^4.1.0

  # Chat rendering
  gpt_markdown: ^1.4.2

  # State
  flutter_riverpod: ^3.5.0

  # Networking
  dio: ^5.11.1
  http: ^1.7.0
  web_socket_channel: ^3.0.3
  shelf: ^1.4.3
  shelf_web_socket: ^3.0.0
  mailer: ^7.4.0

  # Data / utility
  path: ^1.9.1
  path_provider: ^2.1.7
  html: ^0.15.8
  uuid: ^4.7.0
  logging: ^1.3.0
  intl: ^0.20.3
  timezone: ^0.11.2
  csv: ^9.0.0
  protobuf: ^6.1.0
  fixnum: ^1.1.1

  # Crypto
  crypto: ^3.0.8
  cryptography: ^2.9.0
  pointycastle: ^4.0.0

  # Storage / platform
  flutter_secure_storage: ^11.2.0
  package_info_plus: ^10.2.2
  url_launcher: ^6.3.3
  share_plus: ^13.3.1
  file_picker: ^13.6.3
  image_picker: ^1.2.4
  connectivity_plus: ^7.3.1
  battery_plus: ^7.1.2
  flutter_local_notifications: ^23.2.0
  flutter_foreground_task: ^11.0.3
  live_activities: ^2.6.1
  firebase_core: ^5.3.0
  firebase_analytics: ^13.2.0

  # Device capabilities
  geolocator: ^14.2.0
  device_calendar_plus: ^0.12.0
  flutter_contacts: ^2.6.4
  health: ^14.0.0
  mobile_scanner: ^7.5.1
  pdfx: ^2.11.1
  flutter_inappwebview: 6.2.0-beta.3
  xterm: ^4.0.0

  # Audio / voice
  audio_session: ^0.2.4
  just_audio: ^0.10.6
  audio_service: ^0.18.19
  record: ^7.2.0
  speech_to_text: ^7.5.0
  flutter_tts: ^4.2.5

dev_dependencies:
  flutter_test:
    sdk: flutter
  firebase_core_platform_interface: ^8.2.0
  flutter_lints: ^6.0.0

flutter:
  generate: true

  # The following line ensures that the Material Icons font is
  # included with your application, so that you can use the icons in
  # the material Icons class.
  uses-material-design: true

  assets:
    - assets/providers/
    - assets/channels/
    - assets/skills/web-search/SKILL.md
    - assets/skills/memory-manager/SKILL.md
    - assets/skills/file-manager/SKILL.md
    - assets/skills/health-analyst/SKILL.md
    - assets/audio/silence.mp3
    - assets/shortcuts/

# Not a dev dependency any more: run via `dart pub global run flutter_launcher_icons`.
flutter_launcher_icons:
  android: true
  ios: true
  image_path: assets/icons/app_icon.png
  min_sdk_android: 21
  remove_alpha_ios: true
  adaptive_icon_background: "#1a0a2e"
  adaptive_icon_foreground: assets/icons/app_icon.png
```

## 7. Acceptance checklist
1. `flutter pub get` with no overrides; commit the lockfile.
2. `flutter analyze` 0 errors (exclude or regenerate `*.pb.dart` for lint noise: 537 issues remain in the lab, mostly generated protobuf).
3. `flutter test` passes; add tests for protobuf round-trip, CSV read/write, calendar tool arguments, chat markdown goldens.
4. `flutter build appbundle` and `flutter build ios` (not done here).
5. Device tests: secure-storage upgrade from 1.0.19, browser tool/OAuth webview, live voice (record 7 + just_audio 0.10), notifications, Live Activity, contacts, calendar, health.
