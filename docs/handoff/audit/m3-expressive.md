# Material 3 Expressive on Android from Flutter 3.50.4

Checked on 2026-12-26. Scope: tokens, component plan, code, Android 16/17 surfaces, performance and accessibility rules for the FlutterClaw redesign.

How to read the evidence:

- **[T]** = compiled, analyzed and widget-tested in the lab package `/home/user/lab/m3-expressive/kit` (Flutter 3.50.4, material_ui 1.14.0; 19 tests pass; `dart analyze` is clean). Full source in Appendix A.
- **[S]** = read in source code. **[D]** = read in official docs. **[W]** = web search summary only; the page body could not be read (m3.material.io renders with JavaScript).
- **Nothing here ran on a phone or emulator.** Frame times, battery, haptics, dynamic colour and Live Updates still need a device check.

Path shorthand:

- `MUI` = `/root/.pub-cache/hosted/pub.dev/material_ui-1.14.0/lib/src`
- `CM3` = `/home/user/lab/m3-expressive/m3-150/commonMain/androidx/compose/material3` (Compose material3 1.5.0 sources, from dl.google.com/dl/android/maven2)
- `FL` = `/home/user/sdk/flutter`

## 1. Decisions

1. **Move the whole app from `package:flutter/material.dart` to `package:material_ui/material_ui.dart` before any redesign work.** The SDK library is deprecated (`FL/packages/flutter/lib/material.dart:17-19`) and has no Expressive components. All official Expressive work ships in `material_ui`, published by flutter.dev (1.14.0, 2026-12-14, https://pub.dev/packages/material_ui).
2. **Use the official Expressive variants where they exist**: Filled, Tonal, Elevated, Outlined, Text and Icon buttons, FAB, LoadingIndicator, `Typography.material2025`, `MaterialShapes`, `Springs`. They are opt-in per component theme (section 4).
3. **Build the missing components in-repo**, about 2,100 lines, on `Springs` and official widgets. Working versions are in Appendix A. Do not add `m3e_core`, `material_3_expressive`, `motor` or the `*_m3e` family.
4. **Read system colours with one in-repo MethodChannel** instead of `dynamic_color`. The package builds its scheme from a palette after the first frame, so the app flashes the fallback theme, and it does not refresh on resume.
5. **Raise `flutter_local_notifications` from ^21 to ^23.2** for Live Updates. It needs compileSdk 37 and AGP 9.1.1 or later.
6. **Keep targetSdk 36 for the first release; compile against 37.** Target 37 brings the `ACCESS_LOCAL_NETWORK` permission, the read-only native library rule and forced resizability. Prepare all three now (section 7.5).
7. **Express emphasis sparingly.** One expressive moment per screen: the primary action, a running state, or a completed state. Everything else is quiet surfaces. OpenClaw's own Android guide says the same (`/home/user/openclaw/openclaw/apps/android/style.md`).

### Where FlutterClaw is today

| Fact | Source |
|---|---|
| One seed theme `0xFF6750A4`, no typography, component, colour or transition theming | `/home/user/flutterclaw/lib/app.dart:14-23` |
| 58 Dart files import `package:flutter/material.dart` | grep |
| 87 `BorderRadius.circular(` and 63 `fontSize:` literals in `lib/ui`; 151 lines with raw colours | grep |
| 80 `Card(`, 55 `ListTile`, 28 `AlertDialog`, 17 modal sheets, 35 progress indicators, 23 `AppBar(`, 0 `SliverAppBar`, 0 `SearchBar`, 0 `PopScope` | grep |
| `IndexedStack` with a 4-tab bar, no rail or window classes | `/home/user/flutterclaw/lib/ui/screens/home_screen.dart:133-173` |
| `minSdk 26`; compile and target follow Flutter defaults (36) | `FL/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt:23-34` |
| No share targets, shortcuts, tile, widget, promoted notification or predictive back flag | `/home/user/flutterclaw/android/app/src/main/AndroidManifest.xml` |

`Card` inside a scrolling list is the largest visual debt. Replace settings and list cards with segmented lists.

## 2. What the platform libraries offer

### 2.1 material_ui 1.14.0 [S]

| Version | Expressive work |
|---|---|
| 1.4.0 | Minimum Flutter 3.47 |
| 1.5.0 | IconButton M3E, contrast levels |
| 1.8.0 | `RoundedPolygon`, `MaterialShapes` (35), `MaterialShapeBorder`, cheaper route transitions through snapshots |
| 1.11.0 | `Springs`, ElevatedButton M3E, `isSelected` toggles |
| 1.13.0 | FilledButton, tonal, OutlinedButton M3E; sheets respect `PopScope` |
| 1.14.0 | `Typography.material2025`, `LoadingIndicator`, FAB and TextButton M3E |

**Missing in 1.14.0:** button groups, split button, FAB menu, floating and docked toolbars, flexible app bars, short navigation bar (still 80 dp, `MUI/generated/navigation_bar_defaults_m3.g.dart:13`), wide navigation rail, wavy progress, segmented lists, expressive menus and an inherited motion scheme.

Limits to know:

- The buttons use the right corner tokens but animate them with `Curves.fastOutSlowIn` over 200 ms (`MUI/material.dart:544-545`), not a spring. `M3eSpringShape` fixes this [T].
- `ButtonStyleButton` changes its `WidgetStatesController` **during build** (`MUI/button_style_button.dart:390`). A plain `ValueListenableBuilder` on that controller throws "setState() called during build" when a toggle changes. I hit this in the lab. Use `StatesBuilder` (Appendix A).
- The `StyleVariant` docs say support is under development and visuals may change. Pin the version and keep golden tests.

### 2.2 Compose Material3 1.5.0, the reference [S]

Button groups, split button, FAB menu, floating toolbar, wavy progress, short nav bar, wide rail, toggle buttons, list items and `MotionScheme` are stable in 1.5.0. Loading indicator, material shapes and new menus still carry `ExperimentalMaterial3ExpressiveApi`. Search bars carry `ExperimentalMaterial3Api`.

Google announced Compose-first development for Material Android, and expressive chips, text fields and time pickers in "Material 2026 Wrapped" (https://m3.material.io/blog/2026-wrapped) [W]. Those three are not in the 1.5.0 tokens below, so treat them as a later iteration.

### 2.3 Packages (pub.dev, 2026-12-26)

| Package | State | Decision |
|---|---|---|
| material_ui 1.14.0 | flutter.dev, 7.0M downloads in 30 days | **Use** |
| flutter_local_notifications 23.2.0 | Live Update API present | **Use** |
| home_widget 0.11.0 | 2026-12-14, 480k downloads, works with Glance | **Use** for the widget |
| material_symbols_icons 4.2960.0 | healthy | Optional: variable fill and weight |
| dynamic_color 2.1.0 | material.io, 2026-08-20, healthy | Skip; section 5 covers it with exact system roles |
| motor 2.0.0 | 2026-12-10, many breaking changes | Skip; `SpringValue` is 40 lines |
| material_3_expressive 1.2.5 | unverified publisher, 164k lines, breaking changes in patch releases | Reference only |
| m3e_core 1.1.6 | 56k lines, needs motor 1.x | Reference only |
| m3e_collection family | 0.x, last release late 2025 | Avoid |
| material_new_shapes, androidx_graphics_shapes, expressive_loading_indicator | replaced by material_ui | Avoid |
| flutter_m3shapes | GPL-3.0 | Avoid |
| flutter_adaptive_scaffold | discontinued | Avoid |
| quick_settings 1.0.1 | last release 2023 | Avoid; write the tile in Kotlin |

## 3. Token tables (Compose material3 1.5.0) [S]

### 3.1 Motion

Mass is 1. Damping coefficient `c = 2 * ratio * sqrt(stiffness)`.

| Role | Use | Expressive k / ratio / c | Standard k / ratio / c |
|---|---|---|---|
| fastSpatial | press, corner morph, small moves | 800 / 0.6 / 33.94 | 1400 / 0.9 / 67.35 |
| defaultSpatial | nav indicator, partial-screen moves | 380 / 0.8 / 31.19 | 700 / 0.9 / 47.62 |
| slowSpatial | full-screen moves, search expansion | 200 / 0.8 / 22.63 | 300 / 0.9 / 31.18 |
| fastEffects | small colour or alpha changes | 3800 / 1.0 / 123.29 | same |
| defaultEffects | colour, scrim | 1600 / 1.0 / 80 | same |
| slowEffects | large fades, stagger | 800 / 1.0 / 56.57 | same |

These equal `Springs.*` in material_ui. Measured overshoot for fastSpatial from 0 to 1 is 9.4 % [T]. Never drive opacity or colour with a spatial spring.

Easing fallbacks: `Easing.standard`, `Easing.emphasizedDecelerate`, `Easing.emphasizedAccelerate`, and `Durations.*` for route-level work.

### 3.2 Shape (dp)

| none | XS | S | M | L | L-inc | XL | XL-inc | XXL | full |
|---|---|---|---|---|---|---|---|---|---|
| 0 | 4 | 8 | 12 | 16 | 20 | 28 | 32 | 48 | height / 2 |

Replace `AppTokens` radii 8/12/16/20 with this scale. Use L-increased (20) for large cards only.

### 3.3 Type

Size / line height / tracking / weight, then the emphasized weight and tracking when different.

| Role | Baseline | Emphasized | Use in FlutterClaw |
|---|---|---|---|
| displayLarge | 57/64/-0.2/400 | 500, 0 | not used on phones |
| displayMedium | 45/52/0/400 | 500 | onboarding hero |
| displaySmall | 36/44/0/400 | 500 | large app bar title |
| headlineLarge | 32/40/0/400 | 500 | empty-state title on tablets |
| headlineMedium | 28/36/0/400 | 500 | medium app bar title, greeting |
| headlineSmall | 24/32/0/400 | 500 | dialog title |
| titleLarge | 22/28/0/400 | 500 | collapsed app bar |
| titleMedium | 16/24/0.2/500 | 700, 0.15 | FAB menu, sheet title |
| titleSmall | 14/20/0.1/500 | 700 | section header |
| bodyLarge | 16/24/0.5/400 | 500, 0.15 | chat message, list title |
| bodyMedium | 14/20/0.2/400 | 500, 0.25 | supporting text |
| bodySmall | 12/16/0.4/400 | 500 | timestamp |
| labelLarge | 14/20/0.1/500 | 700 | buttons |
| labelMedium | 12/16/0.5/500 | 700 | nav labels |
| labelSmall | 11/16/0.5/500 | 700 | metadata |

`textTheme.titleMediumEmphasized` and the others are filled only when `ThemeData.typography` is `Typography.material2025(...)`. Use emphasized styles for unread items, selected items and the active run. Delete the 63 raw `fontSize:` values.

### 3.4 Buttons

| Size | Height | Icon | Lead/trail | Gap | Square corner | Pressed corner | Outline | Text |
|---|---|---|---|---|---|---|---|---|
| XS | 32 | 20 | 12 | 4 | 12 | 8 | 1 | labelLarge |
| S (default) | 40 | 20 | 16 | 8 | 12 | 8 | 1 | labelLarge |
| M | 56 | 24 | 24 | 8 | 16 | 12 | 1 | titleMedium |
| L | 96 | 32 | 48 | 12 | 28 | 16 | 2 | headlineSmall |
| XL | 136 | 40 | 64 | 16 | 28 | 16 | 3 | headlineLarge |

The XS token file says 16 and 8. Compose overrides it with 12 and 4 and marks the token as wrong (`CM3/Button.kt:959-967`, `:1108`); material_ui also uses 12 and 4.

| Style | Container / content | Toggle off | Toggle on |
|---|---|---|---|
| Filled | primary / onPrimary | surfaceContainer / onSurfaceVariant | primary / onPrimary |
| Tonal | secondaryContainer / onSecondaryContainer | same | secondary / onSecondary |
| Outlined | outlineVariant line / onSurfaceVariant | same | inverseSurface / onInverseSurface |
| Elevated | surfaceContainerLow / primary, level 1 | same | primary / onPrimary |
| Text | none / onSurfaceVariant | - | - |

Disabled: onSurface at 10 % container, 38 % content. State layers: hover 8 %, focus 10 %, press 10 %, drag 16 %. Elevation levels: 0, 1, 3, 6, 8, 12.

**Icon buttons** (height / icon / side space narrow, default, wide): XS 32/20/4,6,10. S 40/24/4,8,14. M 56/24/12,16,24. L 96/32/16,32,48. XL 136/40/32,48,72. Pressed corner 8, 8, 12, 16, 16. A selected round button becomes square (12, 12, 16, 28, 28).

### 3.5 Groups, split button, FAB and toolbars

| Component | Values |
|---|---|
| Standard button group | gap 12 (S); pressed item grows 15 % of its width, split over both neighbours; each neighbour loses at most its own end padding; fastSpatial |
| Connected group | gap 2, height 40, outer corner full, inner 8, pressed 4, selected 50 % |
| Split button S | 40 high, gap 2, inner corner 4, pressed 12, lead 16/12, trailing icon 22 with 13 padding; open trailing half = full |
| Split button M | 56 high, inner 4, pressed 12, lead 24/24, trailing icon 26 with 15 padding |
| FAB | small 40 r12; standard 56 r16 icon 24; medium 80 r20 icon 28; large 96 r28 icon 36; primaryContainer / onPrimaryContainer, level 3 |
| Extended FAB | S 56 r16 pad 16 gap 8; M 80 r20 pad 26 gap 16; L 96 r28 pad 28 gap 20 |
| FAB menu | items 56 high, full, pad 24, icon 24, icon gap 8, 4 between; titleMedium; primaryContainer. Close button 56 full, icon 20, primary / onPrimary, 8 below the items. Screen padding 16 |
| Floating toolbar | height 64, full, padding 8, gap 4, 16 from the edge, 8 to a FAB; standard surfaceContainer; vibrant primaryContainer / onPrimaryContainer; elevation 0, 1 with FAB; 40 dp scroll threshold |
| Docked toolbar | height 64, surfaceContainer, lead/trail 16, gap 4 to 32, corner none |

### 3.6 Navigation and app bars

| Component | Values |
|---|---|
| Short navigation bar | height 64, surfaceContainer, labelMedium. Icon above label: indicator 56x32, 6 above and below, 4 to label. Icon beside label (medium windows): indicator 40 high, side 16, gap 4, centred: 3 items use 60 % of width, 4 use 70 %, 5 use 80 %, 6 use 90 % |
| Navigation colours | active icon onSecondaryContainer, active label secondary, inactive onSurfaceVariant, indicator secondaryContainer |
| Wide rail | collapsed 96 (narrow 80), expanded 220 to 360, 44 top space, 4 between items, surface; modal: surfaceContainer, level 2, corner 16. Expanded item 56 high, lead 16, gap 8, labelLarge |
| App bars | small 64; medium flexible 112 (136 with subtitle), headlineMedium + labelLarge; large flexible 120 (152), displaySmall + titleMedium. Collapsed: titleLarge + labelMedium. surface, surfaceContainer when scrolled. Title inset 16, icon 24, side 4 |
| Search bar | 56, full, surfaceContainerHigh, avatar 30, bodyLarge; docked view corner 28; full-screen header 72 |

**Suite rule** (`NavigationSuiteScaffold.kt:1167-1180`): width under 600 -> bar with icon above label. Tabletop posture or height under 480 -> bar with icon beside label. Otherwise -> collapsed rail. Width classes: 600, 840, 1200, 1600.

### 3.7 Progress, lists and containers

| Component | Values |
|---|---|
| Loading indicator | 48 container, 38 active; primary; contained: onPrimaryContainer on primaryContainer; 650 ms per shape, spring 200 / 0.6 |
| Linear wavy | stroke 4, height 10, amplitude 3, wavelength 40 (20 indeterminate), gap 4, stop 4, one wavelength per second; flat at or under 10 % and at or over 95 % |
| Circular wavy | 48, stroke 4, amplitude 1.6, wavelength 15, gap 4 |
| Progress colours | primary, track secondaryContainer, stop primary |
| Segmented list item | gap 2; inner corner 4, hovered 12, pressed, focused or selected 16; outer corners 16; surface; selected secondaryContainer; pad 16 x 10, 12 between; heights 56, 72, 88; icon 20; title bodyLarge, support bodyMedium, trailing labelSmall |
| Bottom sheet | surfaceContainerLow, top 28, handle 32x4 onSurfaceVariant, max width 640 |
| Menu | container 16, item 44 (48 touch), item corner 4, selected 12 tertiaryContainer, width 112 to 280, scales from 0.8 |
| Dialog | corner 28, surfaceContainerHigh, headlineSmall |
| Slider | track 16, handle 4x44, gap 6 |
| Card | filled surfaceContainerHighest, outlined surface + outlineVariant, corner 12 |
| Chip | 32, corner 8, labelLarge, selected secondaryContainer |
| Text field | outlined corner 4, height 56 |
| Badge | 6 dot, 16 with number |

**Grouped pages must use `surfaceContainer` as page colour**, because segments are `surface`. The app bar must then use the same page colour, and connected groups on that page need `surfaceContainerHighest` for unselected segments. My first lab render showed both faults; the kit has a parameter for each.

## 4. Theme [T]

Before (`/home/user/flutterclaw/lib/app.dart:14`):

```dart
ThemeData(colorSchemeSeed: const Color(0xFF6750A4), useMaterial3: true, brightness: brightness)
```

After: `buildAndroidTheme(ColorScheme cs)` in Appendix A, `theme.dart`. It sets `StyleVariant.material3Expressive` on six button and FAB themes, `Typography.material2025`, the current slider and progress styles (`year2023: false`), container colours and shapes, and the `M3eMotion` extension. Add the app's `SemanticColors` to `extensions`.

Migration steps:

1. `flutter pub add material_ui:1.14.0`, then `dart fix --apply --code=migrate_design_widgets` (material_ui README, "Migration").
2. Use the `GlobalMaterialLocalizations.delegates` from material_ui.
3. Wrap `MaterialApp.builder` in `MaterialUiCompatibilityBridge` until every dependency has moved. Any plugin widget that still imports the old library needs it to find `Theme`.
4. Do this as one mechanical commit with no visual change. Then switch on the Expressive theme.

On iOS keep a separate theme builder. Do not put these component themes on both platforms.

## 5. Dynamic colour

Android 14+ exposes finished colour roles (`android.R.color.system_primary_light` and so on). I confirmed that all 28 roles used here exist in light and dark in the API 37 `android.jar`. Compose itself separates API 34+ from 31-33 (`DynamicTonalPalette.android.kt:192-205`).

Kotlin side (not compiled; the names are verified):

```kotlin
private val ROLES = listOf(
  "primary","on_primary","primary_container","on_primary_container",
  "secondary","on_secondary","secondary_container","on_secondary_container",
  "tertiary","on_tertiary","tertiary_container","on_tertiary_container",
  "error","on_error","error_container","on_error_container",
  "surface","on_surface","on_surface_variant","surface_dim","surface_bright",
  "surface_container_lowest","surface_container_low","surface_container",
  "surface_container_high","surface_container_highest","outline","outline_variant")

private fun systemColors(): Map<String, Int> = buildMap {
  if (Build.VERSION.SDK_INT < 31) return@buildMap
  put("seed", getColor(android.R.color.system_accent1_500))
  if (Build.VERSION.SDK_INT < 34) return@buildMap
  for (r in ROLES) for (m in listOf("light", "dark")) {
    // By name: a role missing on some API level is skipped, not a crash.
    val id = resources.getIdentifier("system_${r}_$m", "color", "android")
    if (id != 0) put("${r}_$m", getColor(id))
  }
}
// In configureFlutterEngine:
MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "flutterclaw/system_colors")
  .setMethodCallHandler { call, result ->
    if (call.method == "get") result.success(systemColors()) else result.notImplemented()
  }
```

Dart side: `SystemColors` in Appendix A (analyzed, not run on a device). Rules:

- Await `load()` before `runApp`. It is one local channel call. The class reloads on resume and when accessibility features change.
- Offer three choices in Settings: Wallpaper (default on Android 12+), Brand, and High contrast.
- Brand scheme: `ColorScheme.fromSeed(seedColor: ..., contrastLevel: ...)`.
- Contrast: Flutter 3.50.4 sets `MediaQuery.highContrast` on Android 14+ when the user's contrast is above 0 (`FL/engine/src/flutter/shell/platform/android/io/flutter/view/AccessibilityBridge.java:719-733`, `:3008-3011`). It is a boolean, so medium and high look the same (flutter/flutter#182863). For the Brand scheme use `highContrastTheme` built with `contrastLevel: 1.0`. Check on a device that the wallpaper roles already follow the contrast setting.
- Agent status colours (running, needs approval, failed) are semantic, not wallpaper colours. Harmonize them toward `primary` and always pair them with an icon and text.

## 6. Component plan

| UI need in FlutterClaw | Delivery | Notes |
|---|---|---|
| Primary, tonal, outlined, text, icon buttons | **Stock** material_ui with `variant` theme | `ButtonStyle(sizeVariant:, shapeVariant:)`; one M button at most per screen |
| Springy press on hero buttons | **In-repo** `M3eSpringShape` [T] | Only for the primary action; default 200 ms morph is fine elsewhere |
| Approve / Always / Deny row | **In-repo** `M3eButtonGroup` [T] | Equal width on phones; stack vertically above 1.5x text scale |
| Auto / Ask / Off, Day / Week and other single choices (5 `SegmentedButton`) | **In-repo** `M3eConnectedButtonGroup` [T] | Replaces `SegmentedButton`; 2 to 5 short labels |
| Run now + options | **In-repo** `M3eSplitButton` [T] | Uses stock `MenuAnchor` |
| New chat / voice / routine | **In-repo** `M3eFabMenu` [T] | 2 to 6 items. On Chats only |
| Waiting for the first token, connecting, pull to refresh | **Stock** `LoadingIndicator` and `.contained` | Replace most of the 35 progress indicators. Under 200 ms show nothing |
| Downloads, sandbox install, model setup | **In-repo** `M3eWavyLinearProgress` [T] | Determinate; set `animateWave: false` for jobs over 30 s |
| Small determinate rings | **In-repo** `M3eWavyCircularProgress` [T] | No ticker |
| Settings, agents, routines, channels (80 `Card`, 55 `ListTile`) | **In-repo** `M3eSegmentedTile` [T] over stock `ListTile` | Groups of 2 to 8 rows with a titleSmall header |
| Chat list | Stock `ListTile` | Segments add noise in long, dense lists |
| Destination app bars | **In-repo** `SliverM3eAppBar` [T] | Large on tab roots, medium in detail pages, small `AppBar` in chat |
| Bottom navigation | **In-repo** `M3eNavigationBar` [T] | 64 dp instead of 80 gives the chat 16 dp more |
| Rail | Stock `NavigationRail`, themed (96 wide, 220 expanded) [T] | Write a wide rail only if the expand animation is wanted |
| Shell | **In-repo** `M3eAdaptiveShell` [T] | Replaces `home_screen.dart:133-173`; keep the `IndexedStack` as `body` |
| Artifact or canvas tools, text selection actions | **In-repo** `M3eFloatingToolbar` + `ScrollHideController` [T] | Never together with the navigation bar |
| Chat composer | **In-repo**, custom | surfaceContainerHigh, corner 28, min 56; send button morphs into stop with `SpringBuilder` |
| Search | Stock `SearchAnchor` / `SearchBar` with theme | Values from 3.6 |
| Sheets, dialogs, snackbars, menus | Stock with theme | Shapes and colours only |
| Switch, slider, checkbox, radio, text field, chips, badge | Stock | Slider with `year2023: false` |
| Avatars, agent identity, celebration | Stock `MaterialShapeBorder(shape: MaterialShapes.*)` | One stable shape per agent id; morph when the agent starts a run |

### Known simplifications in the lab code

- `M3eButtonGroup` shrinks buttons that do not fit; Compose moves them to an overflow menu.
- `M3eFabMenu` has no large FAB start size and closes with an outside tap or Back.
- Spatial springs rebuild one small subtree per frame. Keep the `child` argument for static content.
- `SliverM3eAppBar` always rebuilds its delegate while scrolling. It has two texts and a few icons.
- `M3eAdaptiveShell` detects tabletop posture but does not move content away from a vertical hinge. Port the idea from OpenClaw's `ui/WindowLayout.kt` (`foldSafeRegion`) when two-pane layouts arrive.

### Core helpers

`SpringValue` keeps velocity when the target changes, stops its ticker when settled and jumps under reduced motion:

```dart
SpringBuilder(
  value: running ? 28 : 16,             // corner in dp
  spring: M3eSpring.fastSpatial,
  visibleDelta: 0.2,                    // stop within 0.2 dp
  builder: (context, r, child) => Material(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r)),
    child: child,
  ),
  child: const _StaticContent(),
);

M3eSpringShape(
  size: ButtonSizeVariant.medium,
  builder: (context, states, style) => FilledButton(
    onPressed: approve, statesController: states, style: style, child: Text(l10n.approve)),
);
```

Tested behaviour: 9.4 % overshoot; retarget keeps direction; medium button morphs 28 -> 12 and dips under 11.6 before settling; group width stays constant while the pressed item grows 15 %; a quick tap still reaches 75 % of the expansion; disabling a pressed button resets it without an exception; right-to-left order; app bar 152 -> 64 at 1x and 2x text; draft text survives a resize from bar to rail.

## 7. Android integration

### 7.1 Edge-to-edge and back

- Target 36 has no opt-out from edge-to-edge (`FL/packages/flutter/lib/src/services/system_chrome.dart:601-608`). Remove any status or navigation bar colour. Let app bars and navigation bars paint behind the system bars with `SafeArea` inside them, as the kit does.
- Give scroll views bottom padding from `MediaQuery.paddingOf(context).bottom`; do not wrap whole pages in `SafeArea`.
- The default Android route transition is already `PredictiveBackPageTransitionsBuilder` (`MUI/page_transitions_theme.dart:950-957`). Leave `pageTransitionsTheme` unset.
- Set `android:enableOnBackInvokedCallback="true"` in `<application>`. It opts in Android 15 and earlier; Android 16 enables predictive back by default for apps that target 36.
- Use `PopScope` with a `canPop` that is correct **before** the gesture starts. Never decide inside the callback whether to leave; that removes the preview.
- Back on a secondary tab should return to Chats, then leave the app.

### 7.2 Adaptive layout

| Window | Shell | Chat |
|---|---|---|
| Under 600 | short bar | one pane |
| 600 to 839 | collapsed rail | one pane, content max 640 |
| 840 to 1199 | collapsed rail | list 360 + chat |
| 1200 and up | expanded rail | list 360 + chat + optional 320 context pane (runs, files) |
| Height under 480 | bar with icons beside labels | one pane |

Use `MediaQuery.sizeOf`, never device type or orientation. From target 37, orientation and resizability limits are ignored at 600 dp smallest width and above, with no opt-out [D: https://developer.android.com/about/versions/17/behavior-changes-17]. Android 17 also lets users open any app as a bubble, so the UI must work at about 360 x 480 dp (https://android-developers.googleblog.com/2026/06/Android-17.html).

### 7.3 Live Updates: the highest-value surface

A running agent task is user-started, ongoing and time-sensitive, which is what Live Updates are for. An idle "gateway running" notification is not, and chat messages are not [D: https://developer.android.com/develop/ui/views/notifications/live-update].

- Manifest: `<uses-permission android:name="android.permission.POST_PROMOTED_NOTIFICATIONS"/>`. It is not a runtime permission.
- One notification per run, `ongoing`, with a title, no custom views, not colorized, not a group summary, channel above `IMPORTANCE_MIN`.
- Chip text under 7 characters is always shown whole: `3/7`, `Reply`.
- `ProgressStyle` segments = plan steps; a point = pending approval. Use an indeterminate bar while there is no plan.
- Before promoting, check `canPostPromotedNotifications()`. Offer the settings screen `ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS` once.
- If the user dismisses it, do not post it again for that run.
- When the run ends, cancel it and post a normal "done" notification with the result.
- Update at most once per second and only when a visible value changes.
- `showRunUpdate` in Appendix A compiles against flutter_local_notifications 23.2.0. Unpromoted devices get a normal progress notification.

The foreground service notification from `flutter_foreground_task` cannot be promoted (no such API in 11.0.3). Either keep it as a quiet separate notification or, better, post the service notification from native code when the service is rewritten.

### 7.4 Other surfaces

| Surface | Priority | Plan |
|---|---|---|
| Conversation notifications | P0 | MessagingStyle, long-lived shortcut per agent, LocusId, inline reply, approve and deny actions. OpenClaw pattern: `ConversationNotifications.kt:375, 478, 508-514, 543-548` |
| Share target | P1 | `SEND` and `SEND_MULTIPLE` for text, images, files; per-agent direct share through the same shortcuts |
| App shortcuts | P1 | New chat, Voice, Approvals |
| Quick Settings tile | P1 | About 60 lines of Kotlin `TileService`: "Talk to agent", or node online state. Set a tile category |
| Home widget | P1 | `home_widget` 0.11 + Glance 1.2.0: small (ask), medium (status and next routine). Target 37 limits widget bitmap memory, so use vector drawing |
| Assistant role | P2 | `ACTION_ASSIST` as OpenClaw does |
| App Functions | P2 | `androidx.appfunctions` 1.0.0 is published but the docs still call it an experimental preview (https://developer.android.com/ai/appfunctions). FlutterClaw can expose `askAgent` and `createRoutine`; it cannot call other apps' functions, since that needs a privileged permission |
| Message bubbles | P2 | Needs `BubbleMetadata` plus the conversation shortcut; the plugin has no bubble API, so this is native code |

### 7.5 Prepare for target 37 [D]

- `ACCESS_LOCAL_NETWORK` becomes a runtime permission. The LAN gateway and mDNS stop working without it. Ask in context, when the user connects a computer.
- Files passed to `System.load()` must be read-only. Check the PRoot and sandbox loaders.
- Background audio needs a foreground service with while-in-use access. This affects voice mode.
- Play is expected to require target 37 in August 2027 [W].

## 8. Performance and energy rules

1. **No endless animation without a reason on screen.** Loading indicators run only while waiting. Today `lib/ui/widgets/chat/typing_indicator.dart:21` repeats while mounted and the skeleton in `lib/ui/widgets/empty_state.dart:113` runs one shimmer ticker per box. Share one ticker per screen for skeletons, or use a static placeholder plus one `LoadingIndicator`.
2. Tickers stop when settled. The tests check that no frame is scheduled after a spring settles, for a finished progress bar and with a still wave.
3. Put a `RepaintBoundary` around each looping painter and nothing else. Pass animations to `CustomPainter(repaint:)` so that no widget rebuilds per frame.
4. Never animate layout of a chat list per token. Batch stream updates to one per frame at most; about 15 per second is enough for text.
5. Avoid `BackdropFilter`, `saveLayer`, `Opacity` over large subtrees and animated elevation. Material surfaces express depth with container colours. Use `FadeTransition` for fades.
6. Keep simultaneous springs under about six. The FAB menu with six items is the ceiling.
7. Wrap off-screen tabs of the `IndexedStack` in `TickerMode(enabled: index == selected)`, or hidden tabs keep animating.
8. In battery saver, set `animateWave: false` and use `M3eMotion.standard()`.
9. Profile on a mid-range device in profile mode: chat stream, tab change, sheet drag, app bar scroll. Target under 8.3 ms per frame for UI and raster at 120 Hz.
10. Cache shape morphs. `MaterialShapeBorder` keeps 20; do not build `RoundedPolygon` in `build`.

## 9. Accessibility rules

1. **Touch targets of 48 dp.** 32 and 40 dp buttons keep a 48 dp target through `MaterialTapTargetSize.padded`; do not set `shrinkWrap`. Add `androidTapTargetGuideline`, `labeledTapTargetGuideline` and `textContrastGuideline` to the widget tests of each screen. The kit components pass the target check; the shell passes contrast in light mode.
2. **Reduced motion.** Android's "Remove animations" sets the transition scale to 0, which Flutter reports as `MediaQuery.disableAnimations` (`AccessibilityBridge.java:577-584`). Springs jump, waves go flat and stand still, but an indeterminate bar keeps moving because it carries information.
3. **Text at 200 %.** Heights are minimums. Navigation labels stop at 1.3x and collapsed app bar text at 1.4x; content never stops. Add a long-press or tooltip for clipped navigation labels.
4. **Contrast.** Follow `highContrast`. Selected and status states need a second cue: filled icon, corner change or text.
5. **Semantics.** Navigation uses tab roles, single-choice groups set `inMutuallyExclusiveGroup`, menus expose `expanded`, hidden FAB menu items leave the tree, progress reports a percentage. Announce run state with a polite live region on state changes, never per token.
6. **Scroll-hidden toolbars stay visible** with TalkBack or switch access (`MediaQuery.accessibleNavigation`).
7. **Keyboard.** Focus rings must stay visible; segmented rows go to corner 16 when focused. Escape and Back close menus and sheets.
8. **Haptics.** Use light feedback on toggle, press-and-hold, approve and long-press only. Respect the system touch feedback setting.

## 10. Order of work

1. (P0, M) Migrate to material_ui with no visual change; bridge for old packages.
2. (P0, S) Theme builder, tokens, `M3eMotion`, `StatesBuilder`; replace literal radii, sizes and colours.
3. (P0, M) Adaptive shell, short bar, flexible app bars, predictive back.
4. (P0, L) Segmented lists for settings, agents, routines and channels; delete cards.
5. (P0, M) Composer, approval button group, loading states.
6. (P0, M) Live Update for runs, conversation notifications.
7. (P1, S) System colours and contrast.
8. (P1, M) FAB menu, split button, connected groups, wavy progress.
9. (P1, M) Share target, shortcuts, tile, widget.
10. (P1, M) Two-pane layouts and fold support.

Acceptance: goldens for each component in light, dark, 200 % text and right-to-left; the three guideline checks on each screen; a profile-mode trace on one mid-range phone; manual checks on Android 12, 14, 16 and 17.

## 11. Open points

- Medium contrast cannot be told from high contrast through Flutter 3.50.4.
- `material_ui` will probably add the missing components. Keep the in-repo names prefixed `M3e` and their parameters close to Compose, so that they can be replaced one at a time. Tracking issue: flutter/flutter#168813. Its current state could not be read from this environment.
- December 2026 guidance for expressive chips, text fields and time pickers needs reading in a browser before those screens are finished.
- The Kotlin in section 5 and all device behaviour are untested.

## Sources

- https://pub.dev/packages/material_ui, https://pub.dev/packages/flutter_local_notifications, https://pub.dev/packages/home_widget, https://pub.dev/packages/dynamic_color
- https://m3.material.io/blog/building-with-m3-expressive, https://m3.material.io/blog/compose-material-3-is-stable, https://m3.material.io/blog/2026-wrapped [W]
- https://developer.android.com/develop/ui/views/notifications/live-update
- https://developer.android.com/about/versions/17/behavior-changes-17, https://developer.android.com/about/versions/17/features
- https://developer.android.com/ai/appfunctions
- https://android-developers.googleblog.com/2026/06/Android-17.html
- https://github.com/flutter/flutter/issues/168813

## Appendix A. Lab source

Lab renders: `/home/user/lab/m3-expressive/kit/shot_light.png` and `/home/user/lab/m3-expressive/kit/shot_dark.png`. Tests: `/home/user/lab/m3-expressive/kit/test/kit_test.dart`. Dependencies: material_ui 1.14.0, flutter_local_notifications 23.2.0. `system_colors.dart` and `live_run.dart` are analyzed only; the rest is widget-tested.

### motion.dart

```dart
import 'dart:ui' show lerpDouble;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

/// The six roles of a Material motion scheme.
/// Spatial = position, size, shape, rotation (may overshoot).
/// Effects = colour, opacity (critically damped, never overshoots).
enum M3eSpring {
  fastSpatial,
  defaultSpatial,
  slowSpatial,
  fastEffects,
  defaultEffects,
  slowEffects,
}

@immutable
class M3eMotion extends ThemeExtension<M3eMotion> {
  const M3eMotion.expressive() : expressive = true;
  const M3eMotion.standard() : expressive = false;

  final bool expressive;

  static M3eMotion of(BuildContext context) =>
      Theme.of(context).extension<M3eMotion>() ?? const M3eMotion.expressive();

  SpringDescription spring(M3eSpring role) => switch ((role, expressive)) {
    (M3eSpring.fastSpatial, true) => Springs.expressiveFastSpatial,
    (M3eSpring.defaultSpatial, true) => Springs.expressiveDefaultSpatial,
    (M3eSpring.slowSpatial, true) => Springs.expressiveSlowSpatial,
    (M3eSpring.fastSpatial, false) => Springs.standardFastSpatial,
    (M3eSpring.defaultSpatial, false) => Springs.standardDefaultSpatial,
    (M3eSpring.slowSpatial, false) => Springs.standardSlowSpatial,
    (M3eSpring.fastEffects, _) => Springs.expressiveFastEffects,
    (M3eSpring.defaultEffects, _) => Springs.expressiveDefaultEffects,
    (M3eSpring.slowEffects, _) => Springs.expressiveSlowEffects,
  };

  @override
  M3eMotion copyWith() => this;

  @override
  M3eMotion lerp(M3eMotion? other, double t) => t < 0.5 ? this : (other ?? this);
}

/// A double that chases a target on a spring and keeps its velocity when the
/// target changes mid-flight. Idle cost is zero: the ticker stops on settle.
class SpringValue extends Animation<double> with AnimationWithParentMixin<double> {
  SpringValue({required TickerProvider vsync, required double initial, this.visibleDelta = 0.002})
    : _controller = AnimationController.unbounded(vsync: vsync, value: initial),
      _target = initial;

  final AnimationController _controller;

  /// Distance at which the spring may stop: about half a physical pixel in
  /// the units of the value (0.002 for a 0..1 fraction, 0.2 for dp).
  final double visibleDelta;

  double _target;
  double get target => _target;

  @override
  Animation<double> get parent => _controller;

  @override
  double get value => _controller.value;

  void animateTo(double target, SpringDescription spring, {bool reduceMotion = false}) {
    if (reduceMotion) {
      jumpTo(target);
      return;
    }
    if (target == _target) return;
    _target = target;
    _controller.animateWith(
      SpringSimulation(
        spring,
        _controller.value,
        target,
        _controller.velocity,
        snapToEnd: true,
        tolerance: Tolerance(distance: visibleDelta, velocity: visibleDelta * 10),
      ),
    );
  }

  void jumpTo(double target) {
    _target = target;
    _controller.value = target;
  }

  void dispose() => _controller.dispose();
}

/// Implicit spring animation of one double.
class SpringBuilder extends StatefulWidget {
  const SpringBuilder({
    super.key,
    required this.value,
    required this.builder,
    this.spring = M3eSpring.fastSpatial,
    this.visibleDelta = 0.002,
    this.from,
    this.child,
  });

  final double value;

  /// Start value for the first build (enter animations). Defaults to [value].
  final double? from;
  final M3eSpring spring;
  final double visibleDelta;
  final ValueWidgetBuilder<double> builder;
  final Widget? child;

  @override
  State<SpringBuilder> createState() => _SpringBuilderState();
}

class _SpringBuilderState extends State<SpringBuilder> with SingleTickerProviderStateMixin {
  late final SpringValue _value = SpringValue(
    vsync: this,
    initial: widget.from ?? widget.value,
    visibleDelta: widget.visibleDelta,
  );

  void _retarget() => _value.animateTo(
    widget.value,
    M3eMotion.of(context).spring(widget.spring),
    reduceMotion: MediaQuery.disableAnimationsOf(context),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _retarget();
  }

  @override
  void didUpdateWidget(SpringBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _retarget();
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _value,
    builder: (context, child) => widget.builder(context, _value.value, child),
    child: widget.child,
  );
}

double lerpClamped(double a, double b, double t) => lerpDouble(a, b, t.clamp(0.0, 1.0))!;
```

### states.dart

```dart
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Owns a [WidgetStatesController] and rebuilds only when [select] changes.
///
/// Do not use a plain ValueListenableBuilder: ButtonStyleButton updates its
/// controller from didUpdateWidget (selected, disabled), that is, during
/// build, which throws "setState() called during build".
class StatesBuilder<T> extends StatefulWidget {
  const StatesBuilder({super.key, required this.select, required this.builder});

  final T Function(Set<WidgetState> states) select;
  final Widget Function(BuildContext context, WidgetStatesController controller, T value) builder;

  @override
  State<StatesBuilder<T>> createState() => _StatesBuilderState<T>();
}

class _StatesBuilderState<T> extends State<StatesBuilder<T>> {
  final WidgetStatesController _controller = WidgetStatesController();
  late T _value = widget.select(_controller.value);

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChange);
  }

  void _onChange() {
    if (widget.select(_controller.value) == _value) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _apply());
    } else {
      _apply();
    }
  }

  void _apply() {
    if (!mounted) return;
    final next = widget.select(_controller.value);
    if (next != _value) setState(() => _value = next);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller, _value);
}
```

### theme.dart

```dart
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Corner tokens, ShapeTokens.kt (material3 1.5.0).
abstract final class M3eShape {
  static const double none = 0, xs = 4, sm = 8, md = 12, lg = 16;
  static const double lgIncreased = 20, xl = 28, xlIncreased = 32, xxl = 48;
}

ThemeData buildAndroidTheme(ColorScheme cs, {double wordmarkWidth = 100}) {
  const m3e = StyleVariant.material3Expressive;
  RoundedRectangleBorder rounded(double r) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
  return ThemeData(
    colorScheme: cs,
    platform: TargetPlatform.android,
    typography: Typography.material2025(platform: TargetPlatform.android, colorScheme: cs),
    extensions: const [M3eMotion.expressive()],
    // Components that already have an Expressive variant in material_ui 1.14.
    filledButtonTheme: const FilledButtonThemeData(variant: m3e),
    outlinedButtonTheme: const OutlinedButtonThemeData(variant: m3e),
    elevatedButtonTheme: const ElevatedButtonThemeData(variant: m3e),
    textButtonTheme: const TextButtonThemeData(variant: m3e),
    iconButtonTheme: const IconButtonThemeData(variant: m3e),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(variant: m3e),
    // 2024 sliders and progress bars are opt-in in Flutter.
    // ignore: deprecated_member_use
    sliderTheme: const SliderThemeData(year2023: false),
    // ignore: deprecated_member_use
    progressIndicatorTheme: const ProgressIndicatorThemeData(year2023: false),
    // Stock widgets moved to current tokens by theme.
    appBarTheme: AppBarThemeData(
      backgroundColor: cs.surface,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 4,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: cs.surface,
      indicatorColor: cs.secondaryContainer,
      minWidth: 96,
      minExtendedWidth: 220,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cs.surfaceContainerLow,
      showDragHandle: true,
      dragHandleSize: const Size(32, 4),
      constraints: const BoxConstraints(maxWidth: 640),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(M3eShape.xl)),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainerHighest,
      shape: rounded(M3eShape.lg),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(cs.surfaceContainerLow),
        elevation: const WidgetStatePropertyAll(3),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
        shape: WidgetStatePropertyAll(rounded(M3eShape.lg)),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(112, 48)),
        shape: WidgetStatePropertyAll(rounded(M3eShape.md)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cs.surfaceContainerHigh,
      shape: rounded(M3eShape.xl),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    // pageTransitionsTheme: leave the default, it is already
    // PredictiveBackPageTransitionsBuilder on Android.
  );
}
```

### spring_shape.dart

```dart
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'states.dart';

/// Gives any official material_ui button a spring-driven shape morph.
///
/// material_ui 1.14 resolves the right shape tokens but animates them with
/// `Curves.fastOutSlowIn` over 200 ms (material.dart:543-545), so the corner
/// never overshoots. This wrapper owns the shape and turns that tween off.
class M3eSpringShape extends StatelessWidget {
  const M3eSpringShape({
    super.key,
    required this.builder,
    this.size = ButtonSizeVariant.small,
    this.square = false,
    this.selected,
  });

  /// Pass both arguments to the button: `statesController:` and `style:`.
  final Widget Function(BuildContext, WidgetStatesController, ButtonStyle) builder;
  final ButtonSizeVariant size;
  final bool square;
  final bool? selected;

  static double heightOf(ButtonSizeVariant s) => switch (s) {
    ButtonSizeVariant.xSmall => 32,
    ButtonSizeVariant.small => 40,
    ButtonSizeVariant.medium => 56,
    ButtonSizeVariant.large => 96,
    ButtonSizeVariant.xLarge => 136,
  };

  static double squareRadius(ButtonSizeVariant s) => switch (s) {
    ButtonSizeVariant.xSmall || ButtonSizeVariant.small => 12,
    ButtonSizeVariant.medium => 16,
    ButtonSizeVariant.large || ButtonSizeVariant.xLarge => 28,
  };

  static double pressedRadius(ButtonSizeVariant s) => switch (s) {
    ButtonSizeVariant.xSmall || ButtonSizeVariant.small => 8,
    ButtonSizeVariant.medium => 12,
    ButtonSizeVariant.large || ButtonSizeVariant.xLarge => 16,
  };

  @override
  Widget build(BuildContext context) => StatesBuilder<bool>(
    select: (s) => s.contains(WidgetState.pressed),
    builder: (context, states, pressed) {
      final full = MediaQuery.textScalerOf(context).scale(heightOf(size)) / 2;
      // A selected toggle swaps round and square.
      final isSquare = (selected ?? false) ? !square : square;
      return SpringBuilder(
        value: pressed ? pressedRadius(size) : (isSquare ? squareRadius(size) : full),
        visibleDelta: 0.2,
        builder: (context, r, _) => builder(
          context,
          states,
          ButtonStyle(
            sizeVariant: size,
            animationDuration: Duration.zero,
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(r < 0 ? 0 : r)),
            ),
          ),
        ),
      );
    },
  );
}
```

### button_group.dart

```dart
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'states.dart';

typedef M3eGroupItemBuilder = Widget Function(BuildContext context, WidgetStatesController states);

/// Standard button group: the pressed button grows by 15 % of its width and
/// its neighbours give up that space (ButtonGroupDefaults.ExpandedRatio).
class M3eButtonGroup extends StatefulWidget {
  const M3eButtonGroup({
    super.key,
    required this.children,
    this.spacing = 12,
    this.equalWidth = false,
    this.compressionLimit = 16,
  });

  final List<M3eGroupItemBuilder> children;
  final double spacing;

  /// Fill the available width with equal shares.
  final bool equalWidth;

  /// Most dp a neighbour may lose: its own end padding.
  final double compressionLimit;

  @override
  State<M3eButtonGroup> createState() => _M3eButtonGroupState();
}

class _M3eButtonGroupState extends State<M3eButtonGroup> with TickerProviderStateMixin {
  final List<WidgetStatesController> _states = [];
  final List<SpringValue> _press = [];

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(M3eButtonGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    while (_states.length < widget.children.length) {
      final states = WidgetStatesController();
      final press = SpringValue(vsync: this, initial: 0);
      states.addListener(() => _onStates(states, press));
      press.addListener(() => _onStates(states, press));
      _states.add(states);
      _press.add(press);
    }
    while (_states.length > widget.children.length) {
      _states.removeLast().dispose();
      _press.removeLast().dispose();
    }
  }

  void _onStates(WidgetStatesController states, SpringValue press) {
    if (!mounted) return;
    final pressed = states.value.contains(WidgetState.pressed);
    // Let a quick tap reach 75 % before springing back, as Compose does.
    if (!pressed && press.target == 1 && press.value < 0.75 && press.isAnimating) return;
    press.animateTo(
      pressed ? 1 : 0,
      M3eMotion.of(context).spring(M3eSpring.fastSpatial),
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  void dispose() {
    for (final p in _press) {
      p.dispose();
    }
    for (final s in _states) {
      s.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _GroupLayout(
    press: List.of(_press),
    spacing: widget.spacing,
    equalWidth: widget.equalWidth,
    compressionLimit: widget.compressionLimit,
    textDirection: Directionality.of(context),
    children: [
      for (var i = 0; i < widget.children.length; i++) widget.children[i](context, _states[i]),
    ],
  );
}

class _GroupLayout extends MultiChildRenderObjectWidget {
  const _GroupLayout({
    required this.press,
    required this.spacing,
    required this.equalWidth,
    required this.compressionLimit,
    required this.textDirection,
    required super.children,
  });

  final List<SpringValue> press;
  final double spacing;
  final bool equalWidth;
  final double compressionLimit;
  final TextDirection textDirection;

  @override
  _RenderGroup createRenderObject(BuildContext context) =>
      _RenderGroup(press, spacing, equalWidth, compressionLimit, textDirection);

  @override
  void updateRenderObject(BuildContext context, _RenderGroup renderObject) {
    renderObject
      ..press = press
      ..configure(spacing, equalWidth, compressionLimit, textDirection);
  }
}

class _GroupParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderGroup extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _GroupParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _GroupParentData> {
  _RenderGroup(this._press, this._spacing, this._equal, this._limit, this._direction);

  List<SpringValue> _press;
  double _spacing, _limit;
  bool _equal;
  TextDirection _direction;

  set press(List<SpringValue> value) {
    if (attached) _listen(false);
    _press = value;
    if (attached) _listen(true);
    markNeedsLayout();
  }

  void configure(double spacing, bool equal, double limit, TextDirection direction) {
    if (spacing == _spacing && equal == _equal && limit == _limit && direction == _direction) {
      return;
    }
    _spacing = spacing;
    _equal = equal;
    _limit = limit;
    _direction = direction;
    markNeedsLayout();
  }

  void _listen(bool on) {
    for (final p in _press) {
      on ? p.addListener(markNeedsLayout) : p.removeListener(markNeedsLayout);
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen(true);
  }

  @override
  void detach() {
    _listen(false);
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _GroupParentData) child.parentData = _GroupParentData();
  }

  double _sum(double Function(RenderBox) f) {
    var total = _spacing * math.max(0, childCount - 1);
    for (var c = firstChild; c != null; c = childAfter(c)) {
      total += f(c);
    }
    return total;
  }

  double _max(double Function(RenderBox) f) {
    var m = 0.0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      m = math.max(m, f(c));
    }
    return m;
  }

  @override
  double computeMinIntrinsicWidth(double height) => _sum((c) => c.getMinIntrinsicWidth(height));
  @override
  double computeMaxIntrinsicWidth(double height) => _sum((c) => c.getMaxIntrinsicWidth(height));
  @override
  double computeMinIntrinsicHeight(double width) =>
      _max((c) => c.getMinIntrinsicHeight(double.infinity));
  @override
  double computeMaxIntrinsicHeight(double width) =>
      _max((c) => c.getMaxIntrinsicHeight(double.infinity));

  List<double> _widths(BoxConstraints constraints) {
    final gaps = _spacing * (childCount - 1);
    if (_equal && constraints.hasBoundedWidth) {
      return List.filled(childCount, math.max(0, constraints.maxWidth - gaps) / childCount);
    }
    final w = getChildrenAsList().map((c) => c.getMaxIntrinsicWidth(double.infinity)).toList();
    final total = w.fold(0.0, (a, b) => a + b);
    final available = constraints.maxWidth - gaps;
    if (constraints.hasBoundedWidth && total > available) {
      // Compose moves the overflow into a menu. Here: shrink; callers should
      // pass fewer buttons on compact widths.
      return [for (final x in w) x * math.max(0, available) / total];
    }
    return w;
  }

  Size _layout(BoxConstraints constraints, Size Function(RenderBox, BoxConstraints) measure) {
    if (childCount == 0) return constraints.smallest;
    final w = _widths(constraints);
    final n = w.length;
    for (var i = 0; n > 1 && i < n && i < _press.length; i++) {
      final p = _press[i].value;
      if (p == 0) continue;
      final edge = i == 0 || i == n - 1;
      final grow = p * math.min(w[i] * 0.15 / (edge ? 1 : 2), _limit);
      if (i > 0) {
        final g = math.min(grow, w[i - 1]);
        w[i - 1] -= g;
        w[i] += g;
      }
      if (i < n - 1) {
        final g = math.min(grow, w[i + 1]);
        w[i + 1] -= g;
        w[i] += g;
      }
    }
    var i = 0;
    var x = 0.0;
    var h = 0.0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      final s = measure(
        c,
        BoxConstraints(minWidth: w[i], maxWidth: w[i], maxHeight: constraints.maxHeight),
      );
      (c.parentData! as _GroupParentData).offset = Offset(x, 0);
      x += w[i++] + _spacing;
      h = math.max(h, s.height);
    }
    return constraints.constrain(Size(x - _spacing, h));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    if (childCount == 0) return constraints.smallest;
    final w = _widths(constraints);
    final width = w.fold(0.0, (a, b) => a + b) + _spacing * (childCount - 1);
    var i = 0;
    return constraints.constrain(
      Size(
        width,
        _max((c) {
          final cw = w[i++];
          return c
              .getDryLayout(
                BoxConstraints(minWidth: cw, maxWidth: cw, maxHeight: constraints.maxHeight),
              )
              .height;
        }),
      ),
    );
  }

  @override
  void performLayout() {
    size = _layout(constraints, (c, bc) {
      c.layout(bc, parentUsesSize: true);
      return c.size;
    });
    for (var c = firstChild; c != null; c = childAfter(c)) {
      final pd = c.parentData! as _GroupParentData;
      final dx = _direction == TextDirection.ltr
          ? pd.offset.dx
          : size.width - pd.offset.dx - c.size.width;
      pd.offset = Offset(dx, (size.height - c.size.height) / 2);
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Connected button group: the Expressive replacement for SegmentedButton.
/// Built on the official toggle FilledButton, so it keeps ink, focus, 48 dp
/// targets and semantics.
class M3eConnectedButtonGroup<T> extends StatelessWidget {
  const M3eConnectedButtonGroup({
    super.key,
    required this.values,
    required this.selected,
    required this.onChanged,
    required this.label,
    this.icon,
    this.multiSelect = false,
    this.unselectedColor,
  });

  /// Default surfaceContainer. Pass surfaceContainerHighest when the group
  /// sits on a surfaceContainer page, or the segments vanish.
  final Color? unselectedColor;

  final List<T> values;
  final Set<T> selected;
  final ValueChanged<Set<T>>? onChanged;
  final String Function(T) label;
  final IconData? Function(T, bool selected)? icon;
  final bool multiSelect;

  void _toggle(T v) {
    if (!multiSelect) {
      onChanged!({v});
    } else {
      onChanged!(selected.contains(v) ? ({...selected}..remove(v)) : {...selected, v});
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    child: Row(
      children: [
        for (final (i, v) in values.indexed) ...[
          if (i > 0) const SizedBox(width: 2),
          Expanded(
            child: MergeSemantics(
              child: Semantics(
                inMutuallyExclusiveGroup: !multiSelect,
                child: _Segment(
                  first: i == 0,
                  last: i == values.length - 1,
                  selected: selected.contains(v),
                  label: label(v),
                  unselectedColor: unselectedColor,
                  icon: icon?.call(v, selected.contains(v)),
                  onPressed: onChanged == null ? null : () => _toggle(v),
                ),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.first,
    required this.last,
    required this.selected,
    required this.label,
    required this.icon,
    required this.onPressed,
    required this.unselectedColor,
  });

  final Color? unselectedColor;
  final bool first, last, selected;
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButtonTheme(
    data: const FilledButtonThemeData(variant: StyleVariant.material3Expressive),
    child: StatesBuilder<bool>(
      select: (s) => s.contains(WidgetState.pressed),
      builder: (context, states, pressed) {
        const full = 20.0;
        // Inner corner: 8 rest, 4 pressed, 50 % selected.
        final inner = pressed
            ? 4.0
            : selected
            ? full
            : 8.0;
        return SpringBuilder(
          value: inner,
          visibleDelta: 0.2,
          builder: (context, r, _) {
            final rIn = Radius.circular(r.clamp(0, 40));
            const rOut = Radius.circular(full);
            final style = ButtonStyle(
              animationDuration: Duration.zero,
              padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
              backgroundColor: selected || unselectedColor == null || onPressed == null
                  ? null
                  : WidgetStatePropertyAll(unselectedColor),
              minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadiusDirectional.horizontal(
                    start: first ? rOut : rIn,
                    end: last ? rOut : rIn,
                  ).resolve(Directionality.of(context)),
                ),
              ),
            );
            final text = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
            return icon == null
                ? FilledButton(
                    onPressed: onPressed,
                    isSelected: selected,
                    statesController: states,
                    style: style,
                    child: text,
                  )
                : FilledButton.icon(
                    onPressed: onPressed,
                    isSelected: selected,
                    statesController: states,
                    style: style,
                    icon: Icon(icon),
                    label: text,
                  );
          },
        );
      },
    ),
  );
}
```

### split_button.dart

```dart
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'states.dart';

/// Small filled split button: 40 dp, gap 2, inner corner 4 -> 12 pressed,
/// trailing half becomes a circle while its menu is open.
class M3eSplitButton extends StatelessWidget {
  const M3eSplitButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.menuLabel,
    required this.menuChildren,
    this.icon,
  });

  final String label, menuLabel;
  final IconData? icon;
  final VoidCallback? onPressed;
  final List<Widget> menuChildren;

  static ButtonStyle _style(double inner, {required bool leading, required TextDirection dir}) {
    const outer = Radius.circular(20);
    final r = Radius.circular(inner.clamp(0, 20));
    return ButtonStyle(
      animationDuration: Duration.zero,
      minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
      padding: WidgetStatePropertyAll(
        leading
            ? const EdgeInsetsDirectional.only(start: 16, end: 12)
            : const EdgeInsets.symmetric(horizontal: 13),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadiusDirectional.horizontal(
            start: leading ? outer : r,
            end: leading ? r : outer,
          ).resolve(dir),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dir = Directionality.of(context);
    Widget half({
      required bool leading,
      required double rest,
      required Widget child,
      required VoidCallback? onPressed,
    }) => StatesBuilder<bool>(
      select: (s) => s.contains(WidgetState.pressed),
      builder: (context, states, pressed) => SpringBuilder(
        value: pressed ? 12 : rest,
        visibleDelta: 0.2,
        builder: (context, r, _) => FilledButton(
          onPressed: onPressed,
          statesController: states,
          style: _style(r, leading: leading, dir: dir),
          child: child,
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        half(
          leading: true,
          rest: 4,
          onPressed: onPressed,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [if (icon != null) Icon(icon, size: 20), Text(label)],
          ),
        ),
        MenuAnchor(
          alignmentOffset: const Offset(0, 4),
          menuChildren: menuChildren,
          builder: (context, menu, _) => MergeSemantics(
            child: Semantics(
              expanded: menu.isOpen,
              child: half(
                leading: false,
                rest: menu.isOpen ? 20 : 4,
                onPressed: onPressed == null
                    ? null
                    : () => menu.isOpen ? menu.close() : menu.open(),
                child: SpringBuilder(
                  value: menu.isOpen ? 0.5 : 0,
                  builder: (context, t, child) =>
                      RotationTransition(turns: AlwaysStoppedAnimation(t), child: child),
                  child: Icon(Icons.keyboard_arrow_down, size: 22, semanticLabel: menuLabel),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
```

### fab_menu.dart

```dart
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

@immutable
class M3eFabMenuItem {
  const M3eFabMenuItem({required this.icon, required this.label, required this.onPressed});
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
}

/// FAB that opens a menu of 2 to 6 related actions.
///
/// Place it as `Scaffold.floatingActionButton`. Items are laid out above the
/// button and are absent from the tree (and from semantics) while closed.
class M3eFabMenu extends StatefulWidget {
  const M3eFabMenu({
    super.key,
    required this.items,
    required this.openLabel,
    required this.closeLabel,
    this.icon = Icons.add,
  }) : assert(items.length >= 2 && items.length <= 6);

  final List<M3eFabMenuItem> items;
  final String openLabel, closeLabel;
  final IconData icon;

  @override
  State<M3eFabMenu> createState() => _M3eFabMenuState();
}

class _M3eFabMenuState extends State<M3eFabMenu> {
  bool _open = false;
  void _set(bool open) {
    if (open != _open) setState(() => _open = open);
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.items.length;
    return PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _set(false);
      },
      child: TapRegion(
        onTapOutside: _open ? (_) => _set(false) : null,
        child: FocusTraversalGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // One slow effects spring counts the visible items, bottom first.
              SpringBuilder(
                value: _open ? n.toDouble() : 0,
                spring: M3eSpring.slowEffects,
                visibleDelta: 0.5,
                builder: (context, count, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < n; i++)
                      _Item(
                        key: ValueKey(i),
                        item: widget.items[i],
                        visible: i >= n - count.round(),
                        interactive: _open,
                        onPressed: () {
                          _set(false);
                          widget.items[i].onPressed();
                        },
                      ),
                  ],
                ),
              ),
              SpringBuilder(
                value: _open ? 0 : 1,
                builder: (context, t, _) => SizedBox(height: 8 * (1 - t).clamp(0, 1)),
              ),
              _ToggleFab(
                open: _open,
                icon: widget.icon,
                label: _open ? widget.closeLabel : widget.openLabel,
                onPressed: () => _set(!_open),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    super.key,
    required this.item,
    required this.visible,
    required this.interactive,
    required this.onPressed,
  });

  final M3eFabMenuItem item;
  final bool visible, interactive;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SpringBuilder(
      value: visible ? 1 : 0,
      spring: M3eSpring.fastEffects,
      builder: (context, alpha, _) {
        if (alpha <= 0.002 && !visible) return const SizedBox.shrink();
        return IgnorePointer(
          ignoring: !interactive,
          child: ExcludeSemantics(
            excluding: !interactive,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: FadeTransition(
                opacity: AlwaysStoppedAnimation(alpha.clamp(0.0, 1.0)),
                child: Material(
                  color: cs.primaryContainer,
                  shape: const StadiumBorder(),
                  elevation: 6,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onPressed,
                    child: Semantics(
                      button: true,
                      child: SpringBuilder(
                        from: 0,
                        value: visible ? 1 : 0,
                        builder: (context, w, child) => Align(
                          widthFactor: w < 0 ? 0 : w,
                          alignment: AlignmentDirectional.centerEnd,
                          heightFactor: 1,
                          child: child,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(item.icon, size: 24, color: cs.onPrimaryContainer),
                                const SizedBox(width: 8),
                                Text(
                                  item.label,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(color: cs.onPrimaryContainer),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 56 dp FAB that morphs radius 16 -> 28 and primaryContainer -> primary.
class _ToggleFab extends StatelessWidget {
  const _ToggleFab({
    required this.open,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final bool open;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SpringBuilder(
      value: open ? 1 : 0,
      builder: (context, t, _) {
        final c = t.clamp(0.0, 1.0);
        return FloatingActionButton(
          heroTag: null,
          tooltip: label,
          onPressed: onPressed,
          backgroundColor: Color.lerp(cs.primaryContainer, cs.primary, c),
          foregroundColor: Color.lerp(cs.onPrimaryContainer, cs.onPrimary, c),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular((16 + 12 * t).clamp(0, 28)),
          ),
          child: Semantics(
            expanded: open,
            child: Icon(c > 0.5 ? Icons.close : icon, size: 24 - 4 * c),
          ),
        );
      },
    );
  }
}
```

### floating_toolbar.dart

```dart
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Horizontal floating toolbar, optionally paired with a FAB.
class M3eFloatingToolbar extends StatelessWidget {
  const M3eFloatingToolbar({
    super.key,
    required this.children,
    this.fab,
    this.vibrant = false,
    this.visible = true,
  });

  final List<Widget> children;
  final Widget? fab;
  final bool vibrant;

  /// Usually `ScrollHideController.visible`.
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = vibrant ? cs.primaryContainer : cs.surfaceContainer;
    final fg = vibrant ? cs.onPrimaryContainer : cs.onSurface;
    // Never hide it from a screen reader or switch user.
    final show = visible || MediaQuery.accessibleNavigationOf(context);
    final bar = Material(
      color: bg,
      shape: const StadiumBorder(),
      elevation: fab == null ? 0 : 1,
      child: IconTheme.merge(
        data: IconThemeData(color: fg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: children),
          ),
        ),
      ),
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.all(16),
      child: SpringBuilder(
        value: show ? 0 : 1,
        builder: (context, t, child) => IgnorePointer(
          ignoring: !show,
          child: FractionalTranslation(translation: Offset(0, 1.6 * t), child: child),
        ),
        child: RepaintBoundary(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Flexible(child: bar),
              ?fab,
            ],
          ),
        ),
      ),
    );
  }
}

/// Hides after 40 dp of scrolling down and shows after 40 dp up
/// (FloatingToolbarDefaults.ScrollDistanceThreshold).
class ScrollHideController extends ChangeNotifier {
  static const double threshold = 40;
  bool _visible = true;
  bool get visible => _visible;
  double _run = 0;

  bool onNotification(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification) {
      final d = n.scrollDelta ?? 0;
      if (d == 0) return false;
      _run = d.sign == _run.sign ? _run + d : d;
      if (_run > threshold) _set(false);
      if (_run < -threshold || n.metrics.extentBefore <= 0) _set(true);
    }
    return false;
  }

  void _set(bool v) {
    if (v == _visible) return;
    _visible = v;
    notifyListeners();
  }
}
```

### navigation.dart

```dart
import 'dart:ui' show DisplayFeatureState, SemanticsRole;

import 'package:material_ui/material_ui.dart';

import 'motion.dart';

@immutable
class M3eDestination {
  const M3eDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.badge = 0,
  });
  final IconData icon, selectedIcon;
  final String label;
  final int badge;
}

/// Short (flexible) navigation bar: 64 dp. Icon above label on compact
/// widths, icon beside label from 600 dp.
class M3eNavigationBar extends StatelessWidget {
  const M3eNavigationBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.horizontalItems = false,
  }) : assert(destinations.length >= 3 && destinations.length <= 6);

  final List<M3eDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool horizontalItems;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainer,
      child: SafeArea(
        top: false,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Semantics(
            role: SemanticsRole.tabBar,
            container: true,
            explicitChildNodes: true,
            child: LayoutBuilder(
              builder: (context, c) {
                // Centered arrangement: 3 items use 60 % of the width, 4 use 70 %...
                final n = destinations.length;
                final pad = horizontalItems ? c.maxWidth * (100 - 10 * (n + 3)) / 200 : 0.0;
                return Padding(
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 64),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, d) in destinations.indexed)
                            Expanded(
                              child: _NavItem(
                                d: d,
                                selected: i == selectedIndex,
                                horizontal: horizontalItems,
                                onTap: () => onSelected(i),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.d,
    required this.selected,
    required this.horizontal,
    required this.onTap,
  });

  final M3eDestination d;
  final bool selected, horizontal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget icon = Icon(
      selected ? d.selectedIcon : d.icon,
      size: 24,
      color: selected ? cs.onSecondaryContainer : cs.onSurfaceVariant,
    );
    if (d.badge > 0) {
      icon = Badge.count(count: d.badge, child: icon);
    }
    final label = Text(
      d.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: selected
            ? (horizontal ? cs.onSecondaryContainer : cs.secondary)
            : cs.onSurfaceVariant,
      ),
    );
    Widget pill(Widget child, {required double height, double? width}) => SpringBuilder(
      value: selected ? 1 : 0,
      spring: M3eSpring.defaultSpatial,
      builder: (context, t, child) =>
          CustomPaint(painter: _PillPainter(cs.secondaryContainer, t < 0 ? 0 : t), child: child),
      child: SizedBox(
        height: height,
        width: width,
        child: Center(widthFactor: 1, child: child),
      ),
    );
    final content = horizontal
        ? pill(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  icon,
                  Flexible(child: label),
                ],
              ),
            ),
            height: 40,
          )
        : Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 4,
            children: [pill(icon, height: 32, width: 56), label],
          );
    return MergeSemantics(
      child: Semantics(
        role: SemanticsRole.tab,
        selected: selected,
        child: InkResponse(
          onTap: onTap,
          containedInkWell: false,
          highlightShape: BoxShape.rectangle,
          borderRadius: BorderRadius.circular(16),
          radius: 32,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Center(child: content),
          ),
        ),
      ),
    );
  }
}

class _PillPainter extends CustomPainter {
  const _PillPainter(this.color, this.t);
  final Color color;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: size.center(Offset.zero),
          width: size.width * t,
          height: size.height,
        ),
        Radius.circular(size.height / 2),
      ),
      Paint()..color = color.withValues(alpha: color.a * t.clamp(0, 1)),
    );
  }

  @override
  bool shouldRepaint(_PillPainter old) => old.t != t || old.color != color;
}

enum M3eNavType { barCompact, barMedium, railCollapsed, railExpanded }

/// NavigationSuiteScaffoldDefaults.navigationSuiteType, material3 1.5.0.
M3eNavType navTypeFor(Size window, {bool tabletop = false, bool expandRail = false}) {
  if (window.width < 600) return M3eNavType.barCompact;
  if (tabletop || window.height < 480) return M3eNavType.barMedium;
  return expandRail && window.width >= 1200 ? M3eNavType.railExpanded : M3eNavType.railCollapsed;
}

/// Shell: bar on compact, rail otherwise. The body keeps its State when the
/// window is resized or the device is folded.
class M3eAdaptiveShell extends StatefulWidget {
  const M3eAdaptiveShell({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.body,
    this.fab,
  });

  final List<M3eDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget body;
  final Widget? fab;

  @override
  State<M3eAdaptiveShell> createState() => _M3eAdaptiveShellState();
}

class _M3eAdaptiveShellState extends State<M3eAdaptiveShell> {
  final GlobalKey _bodyKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final tabletop = mq.displayFeatures.any(
      (f) => f.bounds.width > f.bounds.height && f.state == DisplayFeatureState.postureHalfOpened,
    );
    final type = navTypeFor(mq.size, tabletop: tabletop, expandRail: true);
    final body = KeyedSubtree(key: _bodyKey, child: widget.body);
    if (type == M3eNavType.barCompact || type == M3eNavType.barMedium) {
      return Scaffold(
        body: body,
        floatingActionButton: widget.fab,
        bottomNavigationBar: M3eNavigationBar(
          destinations: widget.destinations,
          selectedIndex: widget.selectedIndex,
          onSelected: widget.onSelected,
          horizontalItems: type == M3eNavType.barMedium,
        ),
      );
    }
    final expanded = type == M3eNavType.railExpanded;
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            extended: expanded,
            minWidth: 96,
            minExtendedWidth: 220,
            labelType: expanded ? NavigationRailLabelType.none : NavigationRailLabelType.all,
            selectedIndex: widget.selectedIndex,
            onDestinationSelected: widget.onSelected,
            leading: widget.fab,
            destinations: [
              for (final d in widget.destinations)
                NavigationRailDestination(
                  icon: Badge.count(
                    count: d.badge,
                    isLabelVisible: d.badge > 0,
                    child: Icon(d.icon),
                  ),
                  selectedIcon: Icon(d.selectedIcon),
                  label: Text(d.label),
                ),
            ],
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
```

### flexible_app_bar.dart

```dart
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Medium / large flexible top app bar with subtitle.
/// Medium: 112 (136 with subtitle). Large: 120 (152 with subtitle).
class SliverM3eAppBar extends StatelessWidget {
  const SliverM3eAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.large = false,
    this.leading,
    this.actions = const [],
    this.pageColor,
  });

  final String title;

  /// Page background. Pass `surfaceContainer` on grouped (segmented) pages.
  final Color? pageColor;
  final String? subtitle;
  final bool large;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);
    final extra = subtitle == null ? 0.0 : (large ? 32.0 : 24.0);
    final base = (large ? 120.0 : 112.0) + extra;
    // Let the expanded area grow with text; tokens assume scale 1.
    final grow = (base - 64) * (scaler.scale(16) / 16 - 1);
    return SliverPersistentHeader(
      pinned: true,
      delegate: _Delegate(
        top: MediaQuery.paddingOf(context).top,
        max: base + math.max(0, grow),
        title: title,
        subtitle: subtitle,
        leading:
            leading ??
            ((ModalRoute.of(context)?.impliesAppBarDismissal ?? false) ? const BackButton() : null),
        actions: actions,
        scaler: scaler,
        big: large ? t.displaySmall! : t.headlineMedium!,
        bigSub: large ? t.titleMedium! : t.labelLarge!,
        small: t.titleLarge!,
        smallSub: t.labelMedium!,
        colors: Theme.of(context).colorScheme,
        pageColor: pageColor,
      ),
    );
  }
}

class _Delegate extends SliverPersistentHeaderDelegate {
  _Delegate({
    required this.top,
    required this.max,
    required this.title,
    required this.subtitle,
    required this.leading,
    required this.actions,
    required this.scaler,
    required this.big,
    required this.bigSub,
    required this.small,
    required this.smallSub,
    required this.colors,
    required this.pageColor,
  });

  final Color? pageColor;

  final double top, max;
  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;
  final TextScaler scaler;
  final TextStyle big, bigSub, small, smallSub;
  final ColorScheme colors;

  static const Curve _fade = Cubic(.8, 0, .8, .15);

  @override
  double get maxExtent => top + max;
  @override
  double get minExtent => top + 64;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final f = (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    final collapsedAlpha = _fade.transform(f);
    final expandedAlpha = 1 - f;
    Widget titles(TextStyle a, TextStyle b, {required bool isHeader, bool isSmall = false}) =>
        ExcludeSemantics(
          excluding: !isHeader,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // 28 + 16 dp of lines must fit the 64 dp collapsed bar.
                  textScaler: isSmall ? scaler.clamp(maxScaleFactor: 1.4) : scaler,
                  style: a.copyWith(color: colors.onSurface),
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: isSmall ? scaler.clamp(maxScaleFactor: 1.4) : scaler,
                  style: b.copyWith(color: colors.onSurfaceVariant),
                ),
            ],
          ),
        );
    return Material(
      // Colour switches when content starts to scroll below the bar.
      color: f >= 1 || overlapsContent ? colors.surfaceContainer : pageColor ?? colors.surface,
      animationDuration: Durations.short4,
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (expandedAlpha > 0)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 12 - 8 * f,
                  child: Opacity(
                    opacity: expandedAlpha,
                    child: titles(big, bigSub, isHeader: f < 0.5),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 64,
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    ?leading,
                    Expanded(
                      child: Padding(
                        padding: EdgeInsetsDirectional.only(start: leading == null ? 12 : 4),
                        child: collapsedAlpha <= 0
                            ? null
                            : Opacity(
                                opacity: collapsedAlpha,
                                child: titles(small, smallSub, isHeader: f >= 0.5, isSmall: true),
                              ),
                      ),
                    ),
                    ...actions,
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_Delegate old) => true;
}
```

### wavy_progress.dart

```dart
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Linear wavy progress indicator (WavyProgressIndicator.kt, material3 1.5.0).
/// [value] null = indeterminate.
class M3eWavyLinearProgress extends StatefulWidget {
  const M3eWavyLinearProgress({
    super.key,
    this.value,
    this.animateWave = true,
    this.color,
    this.trackColor,
    this.semanticsLabel,
  });

  final double? value;

  /// Set false for long determinate jobs: the wave then stands still and the
  /// widget costs nothing between value changes.
  final bool animateWave;
  final Color? color, trackColor;
  final String? semanticsLabel;

  @override
  State<M3eWavyLinearProgress> createState() => _M3eWavyLinearProgressState();
}

class _M3eWavyLinearProgressState extends State<M3eWavyLinearProgress>
    with TickerProviderStateMixin {
  // Determinate: 1 wavelength per second. Indeterminate: 1750 ms cycle.
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );
  late final AnimationController _cycle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1750),
  );
  late final AnimationController _amplitude = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final Animation<double> _amplitudeCurve = CurvedAnimation(
    parent: _amplitude,
    curve: Easing.standard,
    reverseCurve: Easing.emphasizedAccelerate.flipped,
  );

  void _sync() {
    final v = widget.value;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final wavy = v == null || (v > 0.1 && v < 0.95);
    if (reduce) {
      _amplitude.value = 0;
    } else {
      wavy ? _amplitude.forward() : _amplitude.reverse();
    }
    final runPhase = !reduce && wavy && widget.animateWave;
    if (runPhase != _phase.isAnimating) runPhase ? _phase.repeat() : _phase.stop();
    // An indeterminate bar must still move under reduced motion; it is flat.
    final runCycle = v == null;
    if (runCycle != _cycle.isAnimating) runCycle ? _cycle.repeat() : _cycle.stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(M3eWavyLinearProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _phase.dispose();
    _cycle.dispose();
    _amplitude.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final v = widget.value?.clamp(0.0, 1.0);
    return Semantics(
      label: widget.semanticsLabel,
      value: v == null ? null : '${(v * 100).round()}%',
      child: RepaintBoundary(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 10, maxHeight: 10),
          child: CustomPaint(
            size: const Size(double.infinity, 10),
            painter: _WavyLinearPainter(
              value: v,
              phase: _phase,
              cycle: _cycle,
              amplitude: _amplitudeCurve,
              color: widget.color ?? cs.primary,
              track: widget.trackColor ?? cs.secondaryContainer,
              rtl: Directionality.of(context) == TextDirection.rtl,
            ),
          ),
        ),
      ),
    );
  }
}

class _WavyLinearPainter extends CustomPainter {
  _WavyLinearPainter({
    required this.value,
    required this.phase,
    required this.cycle,
    required this.amplitude,
    required this.color,
    required this.track,
    required this.rtl,
  }) : super(repaint: Listenable.merge([phase, cycle, amplitude]));

  final double? value;
  final Animation<double> phase, cycle, amplitude;
  final Color color, track;
  final bool rtl;

  static const double _stroke = 4, _gap = 4, _stop = 4, _amp = 3;

  static double _seg(double ms, double delay, double duration) =>
      Easing.emphasizedAccelerate.transform(((ms - delay) / duration).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final v = value;
    final segments = <(double, double)>[];
    if (v != null) {
      if (v > 0) segments.add((0, v));
    } else {
      final ms = cycle.value * 1750;
      final a = (_seg(ms, 250, 1000), _seg(ms, 0, 1000));
      final b = (_seg(ms, 900, 850), _seg(ms, 650, 850));
      for (final s in [b, a]) {
        if (s.$2 - s.$1 > 0.001) segments.add(s);
      }
    }
    final y = size.height / 2;
    final w = size.width;
    const cap = _stroke / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Track: everything that is not active, minus a 4 dp gap at each join.
    paint.color = track;
    var from = 0.0;
    void trackTo(double end) {
      final x1 = from + cap, x2 = end - cap;
      if (x2 >= x1) canvas.drawLine(Offset(x1, y), Offset(x2, y), paint);
    }

    for (final (s, e) in segments) {
      trackTo(s * w - _gap);
      from = e * w + _gap;
    }
    trackTo(w);

    paint.color = color;
    final lambda = v == null ? 20.0 : 40.0;
    final amp = _amp * amplitude.value;
    for (final (s, e) in segments) {
      final x1 = s * w + cap;
      final x2 = math.max(x1, e * w - cap);
      if (amp < 0.05) {
        canvas.drawLine(Offset(x1, y), Offset(x2, y), paint);
        continue;
      }
      final step = lambda / 16;
      double at(double x) => y + amp * math.sin((x / lambda - phase.value) * 2 * math.pi);
      final path = Path()..moveTo(x1, at(x1));
      for (var x = x1 + step; x < x2; x += step) {
        path.lineTo(x, at(x));
      }
      path.lineTo(x2, at(x2));
      canvas.drawPath(path, paint);
    }
    if (v != null && v * w < w - _gap - _stop) {
      canvas.drawCircle(Offset(w - _stop / 2, y), _stop / 2, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_WavyLinearPainter old) =>
      old.value != value || old.color != color || old.track != track || old.rtl != rtl;
}

/// Circular determinate wavy indicator, 48 dp, wavelength 15, amplitude 1.6.
/// Repaints only when [value] changes; use [LoadingIndicator] for
/// indeterminate waits.
class M3eWavyCircularProgress extends StatelessWidget {
  const M3eWavyCircularProgress({super.key, required this.value, this.semanticsLabel});
  final double value;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      label: semanticsLabel,
      value: '${(value * 100).round()}%',
      child: CustomPaint(
        size: const Size.square(48),
        painter: _WavyCirclePainter(value.clamp(0.0, 1.0), cs.primary, cs.secondaryContainer),
      ),
    );
  }
}

class _WavyCirclePainter extends CustomPainter {
  const _WavyCirclePainter(this.value, this.color, this.track);
  final double value;
  final Color color, track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 4.0, amp = 1.6;
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - stroke / 2 - amp;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    const top = -math.pi / 2;
    // 4 dp gap plus both round caps, as an angle.
    final gap = value > 0 ? (4 + stroke) / r : 0.0;
    final sweep = value * 2 * math.pi;
    final rest = 2 * math.pi - sweep - 2 * gap;
    if (rest > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        top + sweep + gap,
        rest,
        false,
        paint..color = track,
      );
    }
    if (value <= 0) return;
    final waves = math.max(5, (2 * math.pi * r / 15).round());
    final a = (value > 0.1 && value < 0.95) ? amp : 0.0;
    final steps = math.max(2, (sweep / (2 * math.pi) * waves * 12).ceil());
    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final t = sweep * i / steps;
      final p = c + Offset.fromDirection(top + t, r + a * math.cos(t * waves));
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path, paint..color = color);
  }

  @override
  bool shouldRepaint(_WavyCirclePainter old) =>
      old.value != value || old.color != color || old.track != track;
}
```

### segmented_list.dart

```dart
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'states.dart';

/// One row of a segmented list (SegmentedListItem, material3 1.5.0).
/// Page background must be `surfaceContainer`; rows are `surface`.
class M3eSegmentedTile extends StatelessWidget {
  const M3eSegmentedTile({
    super.key,
    required this.index,
    required this.count,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.selected = false,
    this.onTap,
    this.onLongPress,
  });

  final int index, count;
  final Widget title;
  final Widget? subtitle, leading, trailing;
  final bool selected;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final first = index == 0, last = index == count - 1;
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 2),
      child: Material(
        type: MaterialType.transparency,
        child: StatesBuilder<double>(
          select: (s) => s.contains(WidgetState.pressed) || s.contains(WidgetState.focused)
              ? 16
              : s.contains(WidgetState.hovered)
              ? 12
              : 4,
          builder: (context, states, corner) {
            final inner = selected ? 16.0 : corner;
            return SpringBuilder(
              value: inner,
              visibleDelta: 0.2,
              builder: (context, r, _) {
                final rr = Radius.circular(r < 0 ? 0 : r);
                const outer = Radius.circular(16);
                return ListTile(
                  statesController: states,
                  minTileHeight: subtitle == null ? 56 : 72,
                  minVerticalPadding: 10,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  horizontalTitleGap: 12,
                  minLeadingWidth: 20,
                  tileColor: cs.surface,
                  selectedTileColor: cs.secondaryContainer,
                  selectedColor: cs.onSecondaryContainer,
                  selected: selected,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(
                      top: first ? outer : rr,
                      bottom: last ? outer : rr,
                    ),
                  ),
                  leading: leading,
                  title: title,
                  subtitle: subtitle,
                  trailing: trailing,
                  onTap: onTap,
                  onLongPress: onLongPress,
                );
              },
            );
          },
        ),
      ),
    );
  }
}
```

### system_colors.dart

```dart
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Android 12+ wallpaper colours.
///
/// API 34+: the exact system roles (they already include the user's contrast
/// level). API 31-33: a seed. Call [load] before runApp to avoid a flash.
class SystemColors extends ChangeNotifier with WidgetsBindingObserver {
  static const MethodChannel _channel = MethodChannel('flutterclaw/system_colors');

  ColorScheme? _light, _dark;
  ColorScheme? scheme(Brightness b) => b == Brightness.light ? _light : _dark;

  Future<void> load() async {
    if (!Platform.isAndroid) return;
    Map<String, int>? m;
    try {
      m = await _channel.invokeMapMethod<String, int>('get');
    } on PlatformException {
      m = null;
    } on MissingPluginException {
      m = null;
    }
    final light = m == null ? null : _build(m, Brightness.light);
    final dark = m == null ? null : _build(m, Brightness.dark);
    if (light == _light && dark == _dark) return;
    _light = light;
    _dark = dark;
    notifyListeners();
  }

  void observe() => WidgetsBinding.instance.addObserver(this);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load();
  }

  @override
  void didChangeAccessibilityFeatures() => load();

  static ColorScheme? _build(Map<String, int> m, Brightness b) {
    final seed = m['seed'];
    if (seed == null) return null;
    final base = ColorScheme.fromSeed(seedColor: Color(seed), brightness: b);
    final suffix = b == Brightness.light ? '_light' : '_dark';
    if (!m.containsKey('primary$suffix')) return base;
    Color? c(String role) => m['$role$suffix'] == null ? null : Color(m['$role$suffix']!);
    return base.copyWith(
      primary: c('primary'),
      onPrimary: c('on_primary'),
      primaryContainer: c('primary_container'),
      onPrimaryContainer: c('on_primary_container'),
      secondary: c('secondary'),
      onSecondary: c('on_secondary'),
      secondaryContainer: c('secondary_container'),
      onSecondaryContainer: c('on_secondary_container'),
      tertiary: c('tertiary'),
      onTertiary: c('on_tertiary'),
      tertiaryContainer: c('tertiary_container'),
      onTertiaryContainer: c('on_tertiary_container'),
      error: c('error'),
      onError: c('on_error'),
      errorContainer: c('error_container'),
      onErrorContainer: c('on_error_container'),
      surface: c('surface'),
      onSurface: c('on_surface'),
      onSurfaceVariant: c('on_surface_variant'),
      surfaceDim: c('surface_dim'),
      surfaceBright: c('surface_bright'),
      surfaceContainerLowest: c('surface_container_lowest'),
      surfaceContainerLow: c('surface_container_low'),
      surfaceContainer: c('surface_container'),
      surfaceContainerHigh: c('surface_container_high'),
      surfaceContainerHighest: c('surface_container_highest'),
      outline: c('outline'),
      outlineVariant: c('outline_variant'),
    );
  }
}
```

### live_run.dart

```dart
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// One Live Update per running agent task. Steps are plan items; one point
/// marks a pending approval.
Future<void> showRunUpdate(
  FlutterLocalNotificationsPlugin plugin, {
  required int id,
  required String title,
  required String detail,
  required int steps,
  required int doneSteps,
  required DateTime startedAt,
  bool needsApproval = false,
  String? channelName,
}) => plugin.show(
  id: id,
  title: title,
  body: detail,
  payload: 'run:$id',
  notificationDetails: NotificationDetails(
    android: AndroidNotificationDetails(
      'agent_runs',
      channelName ?? 'Agent tasks',
      importance: Importance.low, // silent; IMPORTANCE_MIN is not promotable
      priority: Priority.low,
      ongoing: true,
      onlyAlertOnce: true,
      autoCancel: false,
      when: startedAt.millisecondsSinceEpoch,
      usesChronometer: true,
      category: AndroidNotificationCategory.progress,
      requestPromotedOngoing: true,
      // Under 7 characters is always shown whole in the status chip.
      shortCriticalText: needsApproval ? 'Reply' : (steps > 0 ? '$doneSteps/$steps' : null),
      styleInformation: steps == 0
          ? const ProgressStyleInformation([ProgressStyleSegment(100)], progressIndeterminate: true)
          : ProgressStyleInformation(
              [for (var i = 0; i < steps; i++) ProgressStyleSegment(100, id: i + 1)],
              points: [if (needsApproval) ProgressStylePoint(doneSteps * 100, id: 99)],
              progress: doneSteps * 100,
            ),
    ),
  ),
);
```
