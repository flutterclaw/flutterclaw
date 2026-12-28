# Liquid Glass and current HIG on iOS from Flutter 3.50.4

Date of the research: 2026-12-26. Repository audited: `/home/user/flutterclaw` at 57fd65b (2026-06-13).

**What was and was not verified.** Flutter engine, framework and package claims were read in source. Apple API names and availability were checked against Apple's documentation JSON (`https://developer.apple.com/tutorials/data/<path>.json`). The Dart code in the appendix passes `flutter analyze` and 13 widget tests on Flutter 3.50.4. The Swift code was parsed (tree-sitter, no syntax errors) and its symbols were looked up, but it has **never been compiled or run**: this machine has no Xcode. Everything marked "device check" needs macOS CI or a phone before it counts as true.

---

## 1. Decision

Use the real system chrome for the control layer, and Flutter for the content layer. No Liquid Glass package. One small in-repo native module (about 600 lines of Swift, appendix A and B).

| Surface | iOS 26+ | iOS 15.5 to 25 | Android |
|---|---|---|---|
| Tab bar | Real `UITabBarController` in one overlay above Flutter | `CupertinoTabBar` (`cupertino_ui`) | Material 3 Expressive bar (separate spec) |
| Toolbar / navigation bar | `UINavigationController` bar inside that controller; glass `UIBarButtonItem`s | `CupertinoNavigationBar` | M3E app bar |
| Toolbar menus | `UIMenu` on the bar item | `CupertinoMenuAnchor`-style menu or action sheet | M3E menu |
| Composer | Flutter text field on **one** `UiKitView` with `UIGlassEffect(.regular)` | Solid capsule, hairline, soft shadow | M3E field |
| Alerts, action sheets | `UIAlertController` by method channel | the same code | M3E dialog |
| Sheets | Flutter sheet, opaque grouped background, detents and grabber. No glass | the same | M3E bottom sheet |
| Switch, segmented control, slider | Drawn in Flutter at iOS 26 metrics | the same | M3E |
| Lists, cards, message bubbles | Flutter, opaque. **Never glass** | the same | M3E |
| Search | Root level: trailing `UISearchTab`. In a page: Flutter field in content | `CupertinoSearchTextField` | M3E search |
| Main action ("FAB") | `.prominent` toolbar item, one per screen. No FAB on iOS | filled toolbar button | M3E FAB |
| Scroll edge | System effect, from an empty `UIScrollView` behind the bars | Bar blur from `cupertino_ui` | none |

Rejected:

1. **One platform view per control** (`cupertino_native`, `cupertino_native_better`, `adaptive_platform_ui`). Every view slices the Flutter canvas. Their changelogs are mostly clipping, z-order and accessibility fixes for that.
2. **Shader imitation of the bars** (`liquid_glass_widgets`, `liquid_glass_renderer`, `liquid_glass_easy`, `liquidum`). It cannot follow the user's Liquid Glass slider, does not move to the side column on iPhone Duo, and pays GPU time inside our own frame.
3. **Waiting for Flutter.** Official Liquid Glass widgets are in `flutter/packages` but unreleased and undated (section 3).
4. **`UIDesignRequiresCompatibility`** to keep the old look. Apple ignores the key when building with the iOS 27 SDK.
5. **Native sheets with Flutter content.** They need a second `FlutterEngine`, so a second isolate without our Riverpod state.

Why the overlay wins: a view above Flutter lets UIKit's glass sample Flutter's pixels, while Flutter keeps its fastest presentation path (section 4). Alerts, menus, Dynamic Type, VoiceOver, the large content viewer, Reduce Transparency, Increase Contrast, the iOS 27 glass slider and Duo layout come from UIKit without code of ours.

---

## 2. What Apple asks for now

Sources: HIG pages `materials`, `tab-bars`, `toolbars`, `sheets`, `alerts`, `action-sheets`, `menus`, `search-fields`, `segmented-controls`, `toggles`, `typography`, `color`, `motion`, `accessibility`, `live-activities`, `designing-for-iphone-duo` under `https://developer.apple.com/design/human-interface-guidelines/`.

### 2.1 Glass

- Glass belongs to the control layer floating above content. Do not use it in the content layer. The exception is the knob of a slider or switch while it is touched.
- `regular` for almost everything, always when text sits on it. `clear` only over rich media, with a 35% dark dimming layer if that media is bright.
- Never glass on glass. Group neighbours in one `UIGlassContainerEffect`.
- Colour: tint the background of the one primary action. Not every button.
- Bars have no background. Separation comes from the scroll edge effect, one per view.
- Content inside the content layer uses the standard materials (ultra-thin, thin, regular, thick) or opaque colours.

### 2.2 Components

| Component | Rules that affect us |
|---|---|
| Tab bar | Navigation only, no actions. At most 5 tabs, one-word labels, SF Symbols (outline given, UIKit fills the selected one). Never disable or hide single tabs. `onScrollUp` is Apple's recommended minimise direction for bottom-aligned content such as a chat |
| Accessory | Above the bar; goes inline when the bar minimises. Suitable for a running task or live voice session, not for actions |
| Search | A trailing search tab, detached from the others |
| Toolbar | At most three groups. No text and symbol items on the same shared background. One prominent item, trailing. Title under about 15 characters. Every item has a title **and** a symbol, because the system picks one in overflow and on Duo. Reserve the ellipsis for overflow |
| Sheet | Medium and large detents, grabber when resizable, Cancel leading and Done trailing, no custom background view. Partial-height sheets are inset from the screen edges |
| Alert | At most three buttons, title as a full thought, "Cancel" as label, no "OK" where a verb fits |
| Action sheet | Grows out of the control that opened it; at most four buttons |
| Menu | Symbols for all items of a group or for none |
| Segmented control | At most five segments on iPhone; text or symbols, not mixed |
| Switch | Only in list rows; the row label is the label |
| Hit targets | 44 x 44 pt by default, 28 pt at the very least; 12 pt around controls with a background, 24 pt around those without |

### 2.3 Platform changes since the project stopped

| Fact | Consequence |
|---|---|
| App Store requires Xcode 26 / iOS 26 SDK since 2026-04-28 | Apps built that way get Liquid Glass bars by default |
| Built with the iOS 27 SDK, an app without the scene life cycle or a launch screen fails to launch | Already met: `ios/Runner/SceneDelegate.swift`, `UIApplicationSceneManifest`, `UILaunchStoryboardName` |
| iOS 27 has a system slider from opaque to clear glass. There is no API to read it | Only real system glass can follow it. This rules out shaders for the bars |
| iPhone Duo (September 2026): on the outer display and the inner landscape display, tab bar, toolbar and navigation move into a column at the side | A `UITabBarController` does this itself. A Flutter-drawn bar would need private knowledge of the layout |
| iOS 27.0 adds `prominentTabIdentifier`; 27.1 adds `verticalBarEdge`, `preferredVerticalBarBehavior`, `axisBehavior`, `UIView.ReservedRegion` | A `UISearchTab` used as detached button needs `prominentTabIdentifier` on iOS 27. Lay out from safe areas only |
| iOS 27 changes the look of `.automatic` scroll edges | Do not force `.soft` or `.hard` |

---

## 3. Flutter and the package landscape

**Flutter 3.50.4.** `package:flutter/material.dart` and `cupertino.dart` are deprecated since 3.47; widgets now live in `material_ui` 1.14.0 and `cupertino_ui` 1.1.8. `cupertino_ui` 1.1.8 has the iOS 18 look and **no** Liquid Glass. Its `CupertinoColors.systemBlue` is still (0,122,255) and `systemRed` (255,59,48) (`lib/src/colors.dart:135,247`), whereas the HIG now lists (0,136,255) and (255,56,60).

**Official work.** [flutter/flutter#170310](https://github.com/flutter/flutter/issues/170310) is open at P3. The [2026-09-09 blog post](https://flutter.dev/blog/decoupling-material-cupertino) says implementations of Liquid Glass and Material 3 Expressive are under way. In `flutter/packages` main (186a51f, checked 2026-12-26) the folder `packages/cupertino_ui/lib/src/liquid_glass/` already holds shaders and a progressive blur, but nothing is exported. It descends from `liquid_glass_widgets`. No date is announced.

**Missing in the framework.** `MediaQuery` has no `reduceTransparency` in 3.50.4 (proposed in flutter PR 196829). We need our own channel (appendix A, `accessibilityChanged`).

| Package | Version, date | Likes, licence | Assessment |
|---|---|---|---|
| `liquid_glass_widgets` | 1.33.0, 2026-12-24 | 418, MIT | Best shader package, no dependencies, base of the official work. Own benchmark on iPhone 16 Pro, iOS 27.2.1: scaffold chrome 2.03 ms raster and about 6.4 ms GPU per frame, 61.8 MB VRAM; glass cards that are not hoisted 8.9 to 13 ms |
| `liquid_glass_renderer` | 1.0.0-dev.3, 2026-11-27 | 916, Apache-2.0 | Pre-release; needs the Flutter GPU preview |
| `liquid_glass_easy` | 5.2.0, 2026-11-02 | 301, MIT | Shader only |
| `cupertino_native_better` | 2.26.1, 2026-12-25 | 106, MIT | About 20,000 lines of Swift, one platform view per control |
| `adaptive_platform_ui` | 1.1.0, 2026-12-12 | 451, MIT | Same architecture |
| `cupertino_native` | 0.1.1, 2025-09-08 | 349, BSD-3 | Stale |
| `native_glass_navbar` | 2.0.0, 2026-11-17 | 58 | Tab bar only |
| `uikit_tab_bar` | 0.5.1, 2026-12-09 | 2, MIT | Real `UITabBarController` in a platform view; good code, tiny audience |
| `veneer` | 0.25.9, 2026-12-26 | 5, MIT | Overlay architecture like ours, 9,700 lines of Swift, one author, moving daily. Adds its overlay **inside** the `FlutterView` |

Conclusion: own the native module; learn from `veneer` and `uikit_tab_bar` (MIT: keep the notice if code is copied; appendix A was written for this project). When `cupertino_ui` ships Liquid Glass, reconsider it for the content-layer knobs and for `GlassSurface`, not for the bars.

---

## 4. Cost: overlay, platform view, shader

Read in `/home/user/sdk/flutter/engine/src/flutter/shell/platform/darwin/ios/framework/Source/`:

- **No platform view in the frame**: `FlutterPlatformViewsController.mm` (`submitFrame`, about line 745) submits the frame as is.
- **One or more platform views**: every frame sets `present_with_transaction = true` (lines 824 and 842), which ties Flutter's presentation to Core Animation's commit. Flutter content painted over a view goes to an extra surface with a full-screen drawable, about 12.6 MB on a 1206 x 2622 display. `flow/view_slicer.cc` joins all overlapping rectangles into one.
- `BackdropFilter` over a platform view supports only a plain blur (`FlutterPlatformViewsController.mm`, `kBackdropFilter` case). A Flutter rounded clip on a platform view turns into a layer mask.
- **An overlay outside Flutter's compositor does none of this.** Glass is composited by the render server, which has to sample the pixels under each bar whenever Flutter presents. That costs GPU, but not our raster thread.

| Approach | Extra work in our frame | Follows system settings | Risk |
|---|---|---|---|
| Overlay of system bars | None | Yes | Z-order: native bars are above every Flutter widget |
| One platform view (composer) | Transaction presentation, one overlay surface for the text on top | Yes | Sync cost while a reply streams at 120 Hz |
| Platform view per control | The above, multiplied and with clips | Yes | Known bug class |
| Shaders | 2 to 13 ms raster (package's own figures) | Partly | Look drifts with every iOS release |

No controlled public measurement of Liquid Glass battery cost was found. Treat energy as unknown until section 11 is done; do not quote numbers.

### Where to attach the overlay

`accessibility_bridge.mm:447` sets `FlutterView.accessibilityElements = @[container]`. A view added *inside* the `FlutterView` is therefore invisible to VoiceOver and XCUITest. So the window root becomes a container with two siblings:

```
UIWindow
└─ ChromeContainerViewController
   ├─ FlutterViewController.view      content, unchanged
   └─ ChromeOverlayView               passes touches through except on bar controls
      └─ UITabBarController
         └─ UINavigationController    one per tab
            └─ empty page + clear UIScrollView  (gives the scroll edge effect)
```

Effects of a container root, checked in the engine:

- Plugins and scene events: `FlutterView.willMoveToWindow` (`FlutterView.mm:320`) registers the engine with the scene again after the move, so scene events keep arriving. Calling `super.scene(willConnectTo:)` before wrapping lets the engine register as root first.
- `FlutterAppDelegate.rootFlutterViewController` returns nil. It serves URL opening and state restoration through the application delegate, which scene-based apps do not use.
- `SystemNavigator.pop` calls `dismiss` on the Flutter controller instead of doing nothing (`FlutterPlatformPlugin.mm:404-420`). Harmless here, since iOS apps must not quit themselves.
- No Swift or Objective-C plugin in the local pub cache casts the root view controller to `FlutterViewController`. **Our own `SceneDelegate.swift:31` does**, and would silently drop deep links. Appendix A fixes it.

---

## 5. How a screen uses it

```dart
// before: lib/ui/screens/home_screen.dart
Scaffold(
  body: IndexedStack(index: _currentIndex, children: _screens),
  bottomNavigationBar: NavigationBar(destinations: [/* Material icons */]),
)

// after
ChromeScaffold(
  spec: ChromeSpec(
    title: context.l10n.chat,
    tabs: [
      ChromeTab(id: 'chat', title: context.l10n.chat, symbol: 'bubble.left.and.bubble.right'),
      ChromeTab(id: 'channels', title: context.l10n.channels, symbol: 'point.3.connected.trianglepath.dotted'),
      ChromeTab(id: 'agents', title: context.l10n.agents, symbol: 'person.2'),
      ChromeTab(id: 'settings', title: context.l10n.settings, symbol: 'gearshape'),
    ],
    selectedTab: current.id,
    trailing: [
      ChromeItem(id: 'new', title: context.l10n.newSession, symbol: 'square.and.pencil', prominent: true),
    ],
  ),
  onTab: select,
  onItem: onItem,
  body: IndexedStack(index: current.index, children: screens),
  fallbackBuilder: buildFlutterBars, // Cupertino before iOS 26, Material on Android
)
```

The four tabs are today's; the information architecture belongs to the UX spec. `context.l10n.newSession` stands for whatever key that spec defines.

Rules that make this work (all covered by the widget tests):

1. **Ownership follows the route.** The topmost current route's `ChromeScaffold` owns the bars (`ModalRoute.isCurrentOf`), and only if it is visible in its `IndexedStack` (`Visibility.of`). No navigator observer.
2. **Any Flutter modal hides the native bars**, because they would float above its scrim. Prefer native alerts, menus and action sheets, which need no hiding.
3. **One message per frame, only on change.** A push removes one spec and adds another; UIKit must receive one update to morph the glass.
4. **Insets come from the safe area.** The host copies the empty page's safe area into `FlutterViewController.additionalSafeAreaInsets`; Dart sees it as `MediaQuery.padding` (`FlutterViewController.mm:1485`). It covers the tab bar, toolbar, accessory and the Duo side column, on any edge. Scrollables take it as `padding`; never wrap a whole page in `SafeArea`, or nothing scrolls under the glass.
5. **UIKit gives feedback at once, Dart owns the state.** Programmatic selection does not echo back.

Limits to accept:

- **Large titles** collapse with a `UIScrollView`, which Flutter does not have. Draw the large title in Flutter content, and set `ChromeSpec.title` only once it has scrolled away.
- **Minimise on scroll** ignores programmatic offsets. `uikit_tab_bar` and `veneer` drive it with a proxy scroll view fed by a pan recogniser. Leave it `.never` for the first release and add it later for long lists.
- **Interactive back swipe** stays Flutter's (`CupertinoPageRoute`); the bars change when the pop completes.
- **Hiding the bars** uses `setTabBarHidden` and `setNavigationBarHidden`. Never animate `alpha` on glass or its parents: Apple documents that it breaks the effect.

---

## 6. Component metrics

"HIG" means published by Apple. "Measured" means taken from UIKit by third parties: the [optics spec of `liquid_glass_widgets`](https://raw.githubusercontent.com/sdegenaar/liquid_glass_widgets/main/docs/IOS26_27_OPTICS_SPEC.md) (iOS 26 and 27) and `liquidum` (iOS 26.5 simulator, iPhone 17 Pro Max). Where a system component is used, these numbers matter only for the fallback, for layout around it and for screenshot tests.

### 6.1 Bars (UIKit draws them)

| Item | Value | Source |
|---|---|---|
| Tab bar capsule | 62 pt high, 21 pt from the sides, tab pill 54 pt with 4 pt inset | Measured |
| Bottom inset it causes | 83 pt; 139 pt with accessory (iPhone Air) | Measured |
| Tab symbol / label | about 25 pt / 10 pt, tracking +0.12 | Measured / HIG |
| Accessory | 48 pt high | Measured |
| Detached trailing button | 62 pt circle | Measured |
| Navigation row | 54 pt below the status bar; items 44 pt high, 20 pt from the sides, 12 pt apart | Measured |
| Large title row | 52 pt | Measured |
| Duo side column | 84 pt wide including the status items | Measured |

Never hard-code any of these for layout; read `MediaQuery.padding`.

### 6.2 Composer

Same geometry as OpenClaw's `CleanChatComposerControls.swift` (44 pt controls, 32 pt primary disc, 6 pt inset).

| Item | Value |
|---|---|
| Side margin | 16 pt, plus `MediaQuery.padding.left/right` |
| Gap to bar, home indicator or keyboard | 8 pt |
| Resting size | 56 pt high, radius 28 (= 44/2 + 6), so buttons are concentric |
| Radius when it grows | stays 28 |
| Text | Body 17/22, 1 to 6 lines, then scrolls; 8 pt horizontal, 11 pt vertical inset |
| Leading | `plus` with a native menu: Photos, Camera, Files, Commands |
| Trailing | One 32 pt disc in a 44 pt target. Empty: microphone. Text: `arrow.up`, accent fill. Running: `stop.fill`. Same place, symbol replaced over 0.25 s |
| Disabled send | 40% opacity |
| Attachments | 64 pt thumbnails, radius 16, 8 pt gap, above the text row |
| Glass | `.regular`, `isUserInteractionEnabled = false`, no tint |

Today's bar (`lib/ui/widgets/chat/input_bar.dart:148-233`) is a full-width opaque strip with up to five buttons, an error-coloured stop button and a 10 pt usage label. The 10 pt label is below the HIG minimum of 11 pt.

### 6.3 Overlays

| Item | Value | Source |
|---|---|---|
| Alert | 320 pt wide, radius 34, text inset 30/22, buttons 48 pt capsules, 16 pt inset, 8 pt gap | Measured (UIKit draws it) |
| Menu | 250 pt wide, radius 32 to 34, rows 42 pt, group gap 21 pt | Measured (UIKit draws it) |
| Sheet, partial | inset 8 pt from sides and bottom, top radius 38; full width at the large detent | Measured |
| Sheet detents | medium 0.5, large; grabber 36 x 5 pt, 5 pt from the top | Convention; compare with a native screenshot |
| Sheet scrim | black 20% light, 48% dark | Measured |
| Sheet background | light #F2F2F7 with white rows; dark #1C1C1E with #2C2C2E rows | System grouped colours |

### 6.4 Controls drawn in Flutter

| Item | Value | Source |
|---|---|---|
| Switch | track 63 x 28, thumb 37 x 24, inset 2, 44 pt target; off track #3C3C43 30%, dark #EBEBF5 30%; on = system green | Measured |
| Segmented control in content | 32 pt high, inset 2, 13 pt labels, medium when selected; track #73737B 12%, dark #757582 24%; selection white, dark #C1C1CC 47% | Measured |
| Slider | track 6 pt | Measured |
| Buttons | mini and small 28, medium 34, large 50 pt, capsule | Measured |
| List row | at least 52 pt, 16 pt side padding, group radius 26, section header 17 pt semibold in title case | Proposal, following the HIG note on larger rows |
| Card | radius 20, no border, no shadow | Proposal |
| Message bubble | radius 20, padding 14 x 10, at most 80% width; assistant replies without bubble, full width | Proposal |

Concentric rule: inner radius = outer radius - padding. If the result is under 8, use 8. In Flutter use `RoundedSuperellipseBorder` for continuous corners.

### 6.5 Springs and durations

Mass 1. Damping ratio = damping / (2 * sqrt(stiffness)). Values fitted to UIKit by the sources above.

| Motion | Stiffness | Damping | Ratio |
|---|---|---|---|
| Menu or popover opens | 332 | 29.2 | 0.80 |
| Menu or popover closes | 284 | 28.7 | 0.85 |
| Alert appears (scale 1.2 to 1, fade) | 524 | 45.8 | 1.00 |
| Sheet appears, programmatic dismiss | 328 | 36.2 | 1.00 |
| Sheet settles after a drag | 166 | 21.8 | 0.85 |
| Switch thumb | 452 | 44.8 | 1.05 |
| Switch colour | 49 | 14 | 1.00 |
| Composer grows a line | 322 | 35.9 | 1.00 (proposal, 0.35 s) |
| Scrim | 0.275 s ease-out | | |

```dart
const sheetSpring = SpringDescription(mass: 1, stiffness: 328, damping: 36.2);
controller.animateWith(SpringSimulation(sheetSpring, controller.value, 1, velocity));
```

### 6.6 Haptics

System bars, menus and alerts play their own. In Flutter: `selectionClick` for segment changes and detents, `lightImpact` for switches, `successNotification` for a finished long task while the app is in front, `errorNotification` for a failure. Nothing while tokens stream. Offer a setting to turn them off, as the HIG asks.

---

## 7. Typography

System font at the Large content size. Tracking is Apple's published table for each size (HIG, `typography`).

| Style | Size / leading | Weight | Tracking (pt) | Use here |
|---|---|---|---|---|
| Large Title | 34 / 41 | Bold | +0.40 | Root screen titles in content |
| Title 1 | 28 / 34 | Bold | +0.38 | Onboarding |
| Title 2 | 22 / 28 | Bold | -0.26 | Empty states |
| Title 3 | 20 / 25 | Semibold | -0.45 | Card titles, H2 in replies |
| Headline | 17 / 22 | Semibold | -0.43 | Row titles, section headers |
| Body | 17 / 22 | Regular | -0.43 | Messages, rows, composer |
| Callout | 16 / 21 | Regular | -0.31 | Tool cards |
| Subheadline | 15 / 20 | Regular | -0.23 | Row subtitles, code |
| Footnote | 13 / 18 | Regular | -0.08 | Section footers, timestamps |
| Caption 1 | 12 / 16 | Regular | 0 | Metadata |
| Caption 2 | 11 / 13 | Regular | +0.06 | Smallest text allowed |

- Body grows to 19/24 at xLarge and 21/26 at xxLarge; the full table including the accessibility sizes is in `/home/user/lab/liquid-glass/typo.txt`.
- The code has 63 literal `fontSize:` values. Replace them with styles.
- Do not clamp `textScaler`. From about 1.6x, rows stack their value under the title.
- Do not set `fontFamily` on iOS, and do not bundle SF: its licence forbids it. For code use `fontFamily: 'Menlo'` or a bundled open font.

---

## 8. Colour

Light / dark / Increase Contrast light / Increase Contrast dark, from the HIG `color` page.

| Role | Light | Dark | IC light | IC dark |
|---|---|---|---|---|
| Red | #FF383C | #FF4245 | #E9152D | #FF6165 |
| Orange | #FF8D28 | #FF9230 | #C55300 | #FFA056 |
| Yellow | #FFCC00 | #FFD600 | #A16A00 | #FEDF43 |
| Green | #34C759 | #30D158 | #008932 | #4AD968 |
| Mint | #00C8B3 | #00DAC3 | #008575 | #54DFCB |
| Teal | #00C3D0 | #00D2E0 | #008198 | #3BDDEC |
| Cyan | #00C0E8 | #3CD3FE | #007EAE | #6DD9FF |
| Blue | #0088FF | #0091FF | #1E6EF4 | #5CB8FF |
| Indigo | #6155F5 | #6D7CFF | #564ADE | #A7AAFF |
| Purple | #CB30E0 | #DB34F2 | #B02FC2 | #EA8DFF |
| Pink | #FF2D55 | #FF375F | #E7124D | #FF8AC4 |
| Brown | #AC7F5E | #B78A66 | #956D51 | #DBA679 |
| Gray | #8E8E93 | #8E8E93 | #6C6C70 | #AEAEB2 |
| Gray 2 | #AEAEB2 | #636366 | #8E8E93 | #7C7C80 |
| Gray 3 | #C7C7CC | #48484A | #AEAEB2 | #545456 |
| Gray 4 | #D1D1D6 | #3A3A3C | #BCBCC0 | #444446 |
| Gray 5 | #E5E5EA | #2C2C2E | #D8D8DC | #363638 |
| Gray 6 | #F2F2F7 | #1C1C1E | #EBEBF0 | #242426 |

Labels and backgrounds (from `cupertino_ui` 1.1.8 `colors.dart`; `CupertinoDynamicColor` resolves all variants):

| Role | Light | Dark |
|---|---|---|
| Label | #000000 | #FFFFFF |
| Secondary label | #3C3C43 60% (IC 68%) | #EBEBF5 60% (IC 68%) |
| Separator | #3C3C43 29% | #545458 60% |
| Background | #FFFFFF | #000000 |
| Grouped background | #F2F2F7 | #000000 |
| Grouped row | #FFFFFF | #1C1C1E |
| Tertiary fill | #767680 12% | #767680 24% |

Computed contrast, which decides usage:

- System red, blue, green and orange on white give 3.6, 3.5, 2.2 and 2.3 to 1. They fail 4.5:1 as text. **Use them for fills and symbols; put status in words in the label colour.** With Increase Contrast they reach about 4.55.
- Secondary label on white is 3.4:1, Apple's own value. Keep it for supporting text only, never for the only copy of a fact.
- Today's seed #6750A4 gives 6.4:1 on white but only 2.6:1 on #1C1C1E. The accent needs a light variant for dark mode; the brand spec should choose it.
- On iOS the accent appears as tint only: selected tab, primary action, links, switches if wanted. Surfaces stay neutral, unlike the purple tint Material 3 gives them now (`lib/app.dart`, `_buildTheme`).
- The code has 97 uses of `Colors.`; they do not adapt to contrast settings.

---

## 9. Performance and energy rules

1. The bars are native; no `BackdropFilter`, `ShaderMask` or `Opacity` layer around scrolling content on iOS.
2. At most one platform view on a screen, the composer. It is unmounted with its page, never kept under an opaque route.
3. No Flutter `ClipRRect`, `Opacity` or `Transform` above that view. Corners come from `cornerConfiguration`.
4. Paint as little as possible over the platform view: text field and buttons only. Nothing animates there while a reply streams.
5. Update bars only on change, and never per scroll pixel. `scrolledUnder` is a boolean.
6. No idle animation: no shimmer, pulse or gradient loop at rest. A finished screen must stop producing frames.
7. Streaming text: coalesce tokens to one update per frame at most, repaint only the last message (`RepaintBoundary`). 120 Hz stays enabled (`CADisableMinimumFrameDurationOnPhone` is set); scrolling and springs use it, streaming does not need more than 30 updates per second.
8. Low Power Mode: drop decorative motion. The system lowers the display rate by itself.

Budgets for a release build on a 120 Hz phone, to be confirmed on hardware: UI and raster 99th percentile under 8.3 ms while scrolling, no missed frames in a push, zero Flutter frames per second when idle.

**Composer decision rule.** Measure streaming with the glass composer against a solid one. If glass costs more than 1 ms of raster at the 90th percentile or any hitch, move the composer into the overlay as a native `UITextView` (about 700 lines, `veneer`'s `ComposerBaseView.swift` and `NativeComposerView.swift` show the effort) or keep it solid. Do not ship the slow version for its looks.

---

## 10. Accessibility rules

| Setting | System bars, alerts, composer glass | What Flutter must do |
|---|---|---|
| Reduce Transparency | Automatic | Read from our channel; fallback surfaces are solid already |
| Liquid Glass slider (iOS 27) | Automatic | Nothing; cannot be read |
| Increase Contrast | Automatic | `MediaQuery.highContrastOf`: IC colours, 1 pt borders on cards and bubbles |
| Reduce Motion | Automatic | `MediaQuery.disableAnimationsOf`: replace movement by a 0.2 s fade, no springs. The app uses it **nowhere** today |
| Prefer Cross-Fade | Automatic | `GlassAccessibility.crossFade`: fade page transitions |
| Bold Text | Automatic | `MediaQuery.boldTextOf` is applied by `Text` |
| On/Off Labels | Automatic | `onOffSwitchLabelsOf`, see `IosSwitch` |
| Larger Text | Bars show the large content viewer | Rows reflow, no clamping |
| VoiceOver | Bars are read as UIKit controls | Do not duplicate bar items as `Semantics`. Announce the end of a reply once, not each token |
| Voice Control, Full Keyboard Access | Automatic | Labels equal visible text; focus order follows reading order |

VoiceOver order across the two siblings (toolbar, content, tab bar) is a device check. If it is wrong, set `accessibilityElements` on the container view.

---

## 11. Testing without an iPhone in the loop

| Layer | Where | What it proves |
|---|---|---|
| Widget tests with a mock channel | Linux, every commit | Ownership, coalescing, modals, fallback (13 written, appendix C) |
| Goldens of fallback and content at 1.0x and 2.0x text, light and dark, high contrast | Linux | Layout and colour. They cannot show glass |
| Compile: `flutter build ios --simulator --debug` | GitHub runner `macos-26` (Xcode 26.x) and `xcode-27` | The Swift module builds with both SDKs |
| XCUITest with screenshots | the same runners | Bars exist, are tappable, reach VoiceOver; glass over real content |
| Profile run and Instruments | A physical phone, before each release | Frame times, hitches, energy |

GitHub's `xcode-27` image (macOS 27.0.1, Xcode 27.0 to 27.3, default 27.1) has simulators for iPhone 17, 18 Pro, Air, iPads and **iPhone Duo** on iOS 27.1 and 27.2 ([readme](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)). `macos-26` has SDKs 26.0 to 26.5. The repository has no iOS build job today (`.github/workflows/` contains only the sandbox image and l10n), so the first pull request must add one.

```yaml
name: iOS
on: [pull_request]
jobs:
  chrome:
    strategy:
      fail-fast: false
      matrix:
        include:
          - { runner: macos-26, device: "iPhone 17" }
          - { runner: xcode-27, device: "iPhone 18 Pro" }
          - { runner: xcode-27, device: "iPhone Duo" }
    runs-on: ${{ matrix.runner }}
    timeout-minutes: 45
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with: { flutter-version: 3.50.4, cache: true }
      - run: flutter build ios --simulator --debug --dart-define=UI_FIXTURES=true
      - run: >
          xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner
          -destination "platform=iOS Simulator,name=${{ matrix.device }}"
          -resultBundlePath result.xcresult
      - uses: actions/upload-artifact@v4
        if: always()
        with: { name: "xcresult-${{ matrix.runner }}-${{ matrix.device }}", path: result.xcresult }
```

`UI_FIXTURES` stands for a build flag that fills the app with canned sessions and needs no network. The app has none yet. Pin the action versions in use by the repository when adding this.

```swift
final class ChromeUITests: XCTestCase {
  func testTabsAreNativeAndSwitchPages() {
    let app = XCUIApplication()
    app.launch()
    let settings = app.tabBars.buttons["Settings"]
    XCTAssertTrue(settings.waitForExistence(timeout: 20))
    settings.tap()
    XCTAssertTrue(settings.isSelected)
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = "settings"
    shot.lifetime = .keepAlways
    add(shot)
    // No bar may hide the content's accessibility tree.
    XCTAssertGreaterThan(app.descendants(matching: .staticText).count, 3)
  }
}
```

On Duo the tab bar may not appear under `app.tabBars`; query by button label there.

Device checks to run first, in this order. Each one can change the design:

1. Touches on content, on the bar, between bar items and at the screen edges reach the right layer.
2. VoiceOver reads toolbar, content, tab bar, in that order, and both layers respond.
3. The scroll edge effect appears over Flutter pixels, and only when `scrolledUnder` is true.
4. Insets are right on iPhone, iPad and Duo, in rotation, and with the keyboard open.
5. Bars return after a Flutter sheet, a native alert, a cold deep link and a trip to the background.
6. Streaming with the composer glass against the solid version (section 9).
7. On iPad, `UITabBarController` shows a bar at the top; `ChromeOverlayView.hitTest` must find it, because it may live outside `tabBar`.

---

## 12. Outside the app's window

- **Live Activity** (`ios/FlutterClawWidgets/GatewayLiveActivity.swift`). It shows the gateway as "running" without an end, whereas the HIG wants tasks with a beginning and an end, at most eight hours. Make it one activity per agent task: tool name, elapsed time, Stop button (`LiveActivityIntent`), ending with the result. The minimal and compact leading views are an 8 pt coloured dot, so state is told by colour alone; use a symbol per state inside 28 x 28 pt. Fonts of 9 and 10 pt are too small. Horizontal margin 16 becomes 14. Expanded height 84 to 160 pt.
- **App Intents** (no code yet): "Ask <agent>", "Start voice", "New chat", "Stop task", with `AgentEntity`. They feed Siri, Spotlight, Shortcuts and the Action button. Since iOS 27 the HIG prefers app schemas where one fits.
- **Controls** (iOS 18+): "Ask" and "Voice" buttons for Control Center, Lock Screen and Action button, with `controlWidgetActionHint`.
- **Widgets**: small and medium with the last reply and a voice button. Support tinted and clear rendering (`widgetAccentable`), let the system draw the background (`containerBackground`), redact on the Lock Screen.
- **App icon**: `Assets.xcassets` has only the flat `AppIcon.appiconset`. Build a layered `.icon` in Icon Composer with default, dark, clear and tinted variants. Needs a Mac.
- **Symbols in Flutter content**: `CupertinoIcons` is an old, partial set and `Icons.` appears 366 times. Render real SF Symbols on the device through the channel (`UIImage(systemName:withConfiguration:)` to PNG at the screen scale), cache by name, size and weight, and tint in Dart. The symbols never leave Apple platforms, as their licence requires. Android keeps Material Symbols.

---

## 13. Order of work

1. **P0, S**: iOS build job on `macos-26` and `xcode-27`.
2. **P0, M**: container root, `ChromeHost`, `ChromeScaffold`; home screen on it; deep link fix; device checks 1 to 5.
3. **P0, M**: tokens (sections 6 to 8), `material_ui` / `cupertino_ui` migration, fallback bars for iOS 15.5 to 25.
4. **P0, S**: native alerts and action sheets in place of the 28 `showDialog` calls; attach and picker menus in place of small bottom sheets.
5. **P1, M**: composer; measure; apply the decision rule.
6. **P1, M**: content controls, list rows, bubbles, Reduce Motion and contrast paths. Replace the 115 `SnackBar`s: iOS has no such pattern. Use inline state for errors and nothing for expected success.
7. **P1, M**: task Live Activity, App Intents, controls.
8. **P2**: minimise on scroll, bottom accessory for live voice, layered icon, widgets.

Rollback is cheap: when `capabilities` answers `liquidGlass: false`, every screen builds its Flutter bars. Keep a debug switch for that. It also gives the glass-versus-solid measurement.

---

## 14. Risks

- **Bars above every Flutter widget.** Anything drawn inside the page near an edge ends up under them. Today that means the `SnackBar`s, and any `OverlayEntry` added later. Pages pushed through `FlutterClawApp.navigatorKey` (OAuth, QR scanner, headless browser) are routes, so the bars hide by themselves; they need their own `ChromeScaffold` to show a Back button.
- **Untested Swift.** Hit testing, the scroll edge effect from a parked scroll view, and nested navigation bars over a transparent page are inferred from two working packages, not from a run of this code. Both packages use a free-standing `UINavigationBar`; this design uses `UINavigationController` because only managed bars are documented to move into the Duo column. If hit testing fails, the free-standing bar is the way back.
- **UIKit changes yearly.** `isInTabContent`-style assumptions about private view trees are avoided here; keep it so.
- **Two bar implementations** (native and Cupertino). Raising the minimum to iOS 26 would delete the second one, as OpenClaw did (26.2). That is a product decision.
- **State restoration** through `FlutterAppDelegate` stops finding the root controller. The app does not use it.

## 15. Open questions

1. Keep iOS 15.5 to 25 (two chromes to maintain) or raise the minimum?
2. Does a conversation keep the tab bar, or push without it like Messages? The composer gains 62 pt without it. This report supports both.
3. Which accent, and its dark variant?
4. Is there a physical iPhone, ideally iOS 27, and an Apple developer account for the device checks?

---

## Appendix A. Swift

Files are in `/home/user/lab/liquid-glass/proto/swift/`. Parsed, not compiled. iOS 26 SDK or newer. In `AppDelegate.didInitializeImplicitFlutterEngine`, after `GeneratedPluginRegistrant.register`:

```swift
if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FlutterClawChrome") {
  ChromePlugin.shared.register(with: registrar)
}
```

It must run there, before Dart's `main`, or `capabilities` finds no handler and the app falls back.

To add search as a detached trailing tab, append a `UISearchTab` in `rebuild` with `automaticallyActivatesSearch = false`. On iOS 27 also call `setProminentTabIdentifier(_:animated:)`, inside `#if compiler(>=6.4)` so Xcode 26 still builds.

### SceneDelegate.swift (replaces the current file)

```swift
import Flutter
import UIKit

final class SceneDelegate: FlutterSceneDelegate {
  private weak var flutter: FlutterViewController?

  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    // First super: it registers the storyboard's engine with this scene.
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    guard let window, let flutter = window.rootViewController as? FlutterViewController else { return }
    self.flutter = flutter
    window.rootViewController = nil
    let container = ChromeContainerViewController(flutter: flutter)
    window.rootViewController = container
    ChromePlugin.shared.attach(to: container)
    if let url = connectionOptions.urlContexts.first?.url { forward(url) }
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: contexts)
    if let url = contexts.first?.url { forward(url) }
  }

  private func forward(_ url: URL) {
    guard url.scheme == "flutterclaw", let flutter else { return }
    FlutterMethodChannel(
      name: "ai.flutterclaw/deeplinks", binaryMessenger: flutter.binaryMessenger
    ).invokeMethod("onDeepLink", arguments: url.absoluteString)
  }
}
```

### ChromeContainerViewController.swift

```swift
import Flutter
import UIKit

/// Window root: the Flutter view controller full screen, the native chrome
/// above it. They are siblings on purpose. The engine assigns
/// `FlutterView.accessibilityElements`, which hides any subview of the Flutter
/// view from VoiceOver and XCUITest.
final class ChromeContainerViewController: UIViewController {
  let flutter: FlutterViewController

  init(flutter: FlutterViewController) {
    self.flutter = flutter
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    embed(flutter, in: view)
  }

  func embed(_ child: UIViewController, in parent: UIView) {
    addChild(child)
    child.view.frame = parent.bounds
    child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    parent.addSubview(child.view)
    child.didMove(toParent: self)
  }

  // Flutter keeps deciding what SystemChrome lets it decide.
  override var childForStatusBarStyle: UIViewController? { flutter }
  override var childForStatusBarHidden: UIViewController? { flutter }
  override var childForHomeIndicatorAutoHidden: UIViewController? { flutter }
  override var childForScreenEdgesDeferringSystemGestures: UIViewController? { flutter }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
    flutter.supportedInterfaceOrientations
  }
}
```

### ChromePlugin.swift

```swift
import Flutter
import UIKit

/// Registered from `AppDelegate.didInitializeImplicitFlutterEngine`, which runs
/// before Dart's `main`; `SceneDelegate` attaches the views afterwards.
@MainActor
final class ChromePlugin: NSObject {
  static let shared = ChromePlugin()

  private var channel: FlutterMethodChannel?
  private var host: AnyObject?

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "ai.flutterclaw/chrome", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "capabilities":
        result(self?.capabilities())
      case "update":
        if #available(iOS 26.0, *), let host = self?.host as? ChromeHost {
          host.update(call.arguments as? [String: Any] ?? [:])
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel

    if #available(iOS 26.0, *) {
      host = ChromeHost(channel: channel)
      registrar.register(
        GlassViewFactory(), withId: "ai.flutterclaw/glass",
        gestureRecognizersBlockingPolicy:
          FlutterPlatformViewGestureRecognizersBlockingPolicyDoNotBlockGesture)
    }

    let dialogs = FlutterMethodChannel(
      name: "ai.flutterclaw/dialogs", binaryMessenger: registrar.messenger())
    dialogs.setMethodCallHandler { call, result in NativeDialogs.handle(call, result) }

    for name in [
      UIAccessibility.reduceTransparencyStatusDidChangeNotification,
      UIAccessibility.prefersCrossFadeTransitionsStatusDidChange,
    ] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(accessibilityChanged), name: name, object: nil)
    }
  }

  func attach(to container: ChromeContainerViewController) {
    if #available(iOS 26.0, *), let host = host as? ChromeHost { host.attach(to: container) }
  }

  private func capabilities() -> [String: Any] {
    var result: [String: Any] = [
      "reduceTransparency": UIAccessibility.isReduceTransparencyEnabled,
      "prefersCrossFade": UIAccessibility.prefersCrossFadeTransitions,
      "liquidGlass": false,
    ]
    // Not attached means no bars at all, so Flutter must draw them.
    if #available(iOS 26.0, *), let host = host as? ChromeHost {
      result["liquidGlass"] = host.isAttached
    }
    return result
  }

  @objc private func accessibilityChanged() {
    channel?.invokeMethod("accessibilityChanged", arguments: capabilities())
  }
}

/// The composer's glass: one platform view, no controls inside.
@available(iOS 26.0, *)
final class GlassViewFactory: NSObject, FlutterPlatformViewFactory {
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    let radius = ((args as? [String: Any])?["radius"] as? NSNumber)?.doubleValue ?? 28
    return GlassPlatformView(frame: frame, radius: radius)
  }
}

@available(iOS 26.0, *)
private final class GlassPlatformView: NSObject, FlutterPlatformView {
  private let glass: UIVisualEffectView

  init(frame: CGRect, radius: Double) {
    glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    super.init()
    glass.frame = frame
    glass.isUserInteractionEnabled = false
    // The effect's own corners: a Flutter clip would become a layer mask.
    glass.cornerConfiguration = .corners(radius: .fixed(radius))
  }

  func view() -> UIView { glass }
}
```

### ChromeHost.swift

```swift
import Flutter
import UIKit

/// Tab bar and navigation bar of the app on iOS 26+, driven by Dart.
///
/// A real `UITabBarController` whose single visible branch is a
/// `UINavigationController` with an empty root. UIKit therefore owns glass,
/// badges, overflow, Dynamic Type, VoiceOver, the large content viewer, the
/// user's Liquid Glass setting and the vertical bars of iPhone Duo.
@available(iOS 26.0, *)
@MainActor
final class ChromeHost: NSObject, UITabBarControllerDelegate {
  private let channel: FlutterMethodChannel
  private let tabs = UITabBarController()
  private let overlay = ChromeOverlayView()
  private weak var container: ChromeContainerViewController?

  private var pages: [String: ChromePage] = [:]
  private var tabIds: [String] = []
  private var applying = false
  private var visible = false
  private var insetsScheduled = false

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  var isAttached: Bool { container != nil }

  func attach(to container: ChromeContainerViewController) {
    self.container = container
    overlay.frame = container.view.bounds
    overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    overlay.chrome = tabs
    container.view.addSubview(overlay)
    tabs.view.backgroundColor = .clear
    tabs.view.isOpaque = false
    // Minimising needs a UIScrollView that a finger moves; see the report.
    tabs.tabBarMinimizeBehavior = .never
    container.embed(tabs, in: overlay)
    overlay.isHidden = true
  }

  // MARK: - Update

  /// `{visible, tabs, selectedTab, title, subtitle, backTitle, leading,
  ///   trailing, scrolledUnder}`; only `visible` while a Flutter modal is up.
  func update(_ next: [String: Any]) {
    let shouldShow = next["visible"] as? Bool ?? false
    guard shouldShow else {
      setVisible(false)
      return
    }
    let structureChanged = applyTabs(next["tabs"] as? [[String: Any]] ?? [])
    applySelection(next["selectedTab"] as? String)
    applyBar(next, animated: visible && !structureChanged)
    setVisible(true)
    if tabs.delegate == nil { tabs.delegate = self }
  }

  /// Hides by moving the bars out: `alpha` below 1 on a superview of a glass
  /// view breaks its rendering. The insets stay as they are, so the page
  /// under a modal does not reflow.
  private func setVisible(_ value: Bool) {
    guard value != visible else { return }
    visible = value
    if value { overlay.isHidden = false }
    let hidesTabs = !value || tabIds.isEmpty
    let animated = overlay.window != nil && !UIAccessibility.isReduceMotionEnabled
    tabs.setTabBarHidden(hidesTabs, animated: animated)
    for page in pages.values {
      page.navigation.setNavigationBarHidden(!value, animated: animated && page === selectedPage)
    }
  }

  /// Returns whether the set of tabs changed. Replacing tabs restarts UIKit's
  /// layout, so titles, symbols and badges are updated in place.
  private func applyTabs(_ items: [[String: Any]]) -> Bool {
    let ids = items.compactMap { $0["id"] as? String }
    // A pushed Flutter page has no tabs: keep the controller's, hide the bar.
    if ids.isEmpty {
      if tabs.tabs.isEmpty { rebuild(ids: ["page"], items: [["title": ""]]) }
      if visible { tabs.setTabBarHidden(true, animated: !UIAccessibility.isReduceMotionEnabled) }
      tabIds = []
      return false
    }
    let current = tabs.tabs.map(\.identifier)
    let changed = current != ids
    if changed { rebuild(ids: ids, items: items) }
    for (id, item) in zip(ids, items) {
      guard let tab = tabs.tab(forIdentifier: id) else { continue }
      let title = item["title"] as? String ?? ""
      if tab.title != title { tab.title = title }
      let badge = item["badge"] as? String
      if tab.badgeValue != badge { tab.badgeValue = badge }
    }
    if tabIds.isEmpty, visible {
      tabs.setTabBarHidden(false, animated: !UIAccessibility.isReduceMotionEnabled)
    }
    tabIds = ids
    return changed
  }

  private func rebuild(ids: [String], items: [[String: Any]]) {
    applying = true
    defer { applying = false }
    pages = pages.filter { ids.contains($0.key) }
    tabs.setTabs(
      zip(ids, items).map { id, item in
        let page = pages[id] ?? makePage(id)
        let symbol = item["symbol"] as? String
        // Outline symbols: UIKit substitutes the filled variant itself.
        return UITab(
          title: item["title"] as? String ?? "",
          image: symbol.flatMap { UIImage(systemName: $0) },
          identifier: id
        ) { _ in page.navigation }
      }, animated: false)
  }

  private func makePage(_ id: String) -> ChromePage {
    let page = ChromePage()
    page.navigation.setNavigationBarHidden(!visible, animated: false)
    page.placeholder.onSafeAreaChange = { [weak self] in self?.scheduleInsets() }
    pages[id] = page
    return page
  }

  private func applySelection(_ id: String?) {
    guard let id, tabs.selectedTab?.identifier != id, let tab = tabs.tab(forIdentifier: id)
    else { return }
    applying = true
    tabs.selectedTab = tab
    applying = false
  }

  private var selectedPage: ChromePage? {
    (tabs.selectedTab ?? tabs.tabs.first).flatMap { pages[$0.identifier] }
  }

  private func applyBar(_ next: [String: Any], animated: Bool) {
    guard let page = selectedPage else { return }
    let item = page.placeholder.navigationItem
    item.title = next["title"] as? String
    item.subtitle = next["subtitle"] as? String
    page.placeholder.setScrolledUnder(next["scrolledUnder"] as? Bool ?? false)

    var leading = next["leading"] as? [[String: Any]] ?? []
    if let title = next["backTitle"] as? String {
      leading.insert(["id": "back", "title": title, "symbol": "chevron.backward"], at: 0)
    }
    let trailing = next["trailing"] as? [[String: Any]] ?? []
    if page.leadingSpec != leading as NSArray {
      page.leadingSpec = leading as NSArray
      item.setLeftBarButtonItems(barItems(leading), animated: animated)
    }
    if page.trailingSpec != trailing as NSArray {
      page.trailingSpec = trailing as NSArray
      // UIKit lays right items out from the trailing edge inwards.
      item.setRightBarButtonItems(barItems(trailing.reversed()), animated: animated)
    }
  }

  // MARK: - Items

  private func barItems(_ specs: [[String: Any]]) -> [UIBarButtonItem] {
    var result: [UIBarButtonItem] = []
    var group: Int?
    for spec in specs {
      let next = spec["group"] as? Int ?? 0
      // A zero-width fixed space ends the shared glass background.
      if let group, group != next { result.append(.fixedSpace(0)) }
      group = next
      result.append(barItem(spec))
    }
    return result
  }

  private func barItem(_ spec: [String: Any]) -> UIBarButtonItem {
    let id = spec["id"] as? String ?? ""
    let title = spec["title"] as? String ?? ""
    let image = (spec["symbol"] as? String).flatMap { UIImage(systemName: $0) }
    let children = spec["menu"] as? [[String: Any]] ?? []
    let item: UIBarButtonItem
    if children.isEmpty {
      let action = UIAction(title: title, image: image) { [weak self] _ in
        self?.channel.invokeMethod("itemPressed", arguments: ["id": id])
      }
      item = UIBarButtonItem(primaryAction: action)
    } else {
      let menu = UIMenu(children: children.map(menuAction))
      item = UIBarButtonItem(title: title, image: image, target: nil, action: nil, menu: menu)
    }
    item.accessibilityLabel = title
    item.accessibilityIdentifier = "chrome.item.\(id)"
    item.isEnabled = spec["enabled"] as? Bool ?? true
    if spec["prominent"] as? Bool ?? false { item.style = .prominent }
    if let badge = spec["badge"] as? String {
      if badge.isEmpty {
        item.badge = .indicator()
      } else if let count = Int(badge) {
        item.badge = .count(count)
      } else {
        item.badge = .string(badge)
      }
    }
    return item
  }

  private func menuAction(_ spec: [String: Any]) -> UIAction {
    let id = spec["id"] as? String ?? ""
    var attributes: UIMenuElement.Attributes = []
    if spec["destructive"] as? Bool ?? false { attributes.insert(.destructive) }
    if !(spec["enabled"] as? Bool ?? true) { attributes.insert(.disabled) }
    return UIAction(
      title: spec["title"] as? String ?? "",
      image: (spec["symbol"] as? String).flatMap { UIImage(systemName: $0) },
      attributes: attributes,
      state: (spec["selected"] as? Bool ?? false) ? .on : .off
    ) { [weak self] _ in
      self?.channel.invokeMethod("itemPressed", arguments: ["id": id])
    }
  }

  // MARK: - Insets

  /// The empty page's safe area already contains whatever bars UIKit shows and
  /// wherever it put them. Handing the difference to Flutter's view controller
  /// makes it `MediaQuery.padding`, without a message to Dart.
  ///
  /// Deferred to the end of the run loop turn: showing both bars changes the
  /// safe area twice, and Flutter must lay out once.
  private func scheduleInsets() {
    guard visible, !insetsScheduled else { return }
    insetsScheduled = true
    DispatchQueue.main.async { [weak self] in
      self?.insetsScheduled = false
      self?.publishInsets()
    }
  }

  private func publishInsets() {
    guard visible, let container, let page = selectedPage?.placeholder.view else { return }
    let inner = page.safeAreaInsets
    let outer = container.view.safeAreaInsets
    let extra = UIEdgeInsets(
      top: max(0, inner.top - outer.top), left: max(0, inner.left - outer.left),
      bottom: max(0, inner.bottom - outer.bottom), right: max(0, inner.right - outer.right))
    guard container.flutter.additionalSafeAreaInsets != extra else { return }
    container.flutter.additionalSafeAreaInsets = extra
  }

  // MARK: - UITabBarControllerDelegate

  func tabBarController(
    _ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?
  ) {
    // UIKit also calls this for programmatic changes.
    guard !applying else { return }
    channel.invokeMethod("tabSelected", arguments: ["id": selectedTab.identifier])
  }
}

/// One tab's branch: a navigation controller around an empty page.
@available(iOS 26.0, *)
@MainActor
private final class ChromePage {
  let placeholder = ChromePlaceholderViewController()
  let navigation: UINavigationController
  var leadingSpec: NSArray?
  var trailingSpec: NSArray?

  init() {
    navigation = UINavigationController(rootViewController: placeholder)
    navigation.view.backgroundColor = .clear
    navigation.interactivePopGestureRecognizer?.isEnabled = false
    placeholder.navigationItem.largeTitleDisplayMode = .never
  }
}

/// Nothing but a clear scroll view, which gives the bars above it their system
/// scroll edge effect. Offset 0 means "at the top" (no effect), 1 "scrolled".
@available(iOS 26.0, *)
@MainActor
private final class ChromePlaceholderViewController: UIViewController {
  var onSafeAreaChange: (() -> Void)?
  private let edge = UIScrollView()
  private var scrolledUnder = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
    edge.backgroundColor = .clear
    edge.isUserInteractionEnabled = false
    edge.contentInsetAdjustmentBehavior = .never
    edge.showsVerticalScrollIndicator = false
    edge.isAccessibilityElement = false
    edge.accessibilityElementsHidden = true
    edge.frame = view.bounds
    edge.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(edge)
    setContentScrollView(edge)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // Two points taller than the viewport: at offset 1 both edges are active.
    edge.contentSize = CGSize(width: edge.bounds.width, height: edge.bounds.height + 2)
    edge.contentOffset.y = scrolledUnder ? 1 : 0
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    onSafeAreaChange?()
  }

  func setScrolledUnder(_ value: Bool) {
    guard value != scrolledUnder else { return }
    scrolledUnder = value
    guard isViewLoaded else { return }
    edge.contentOffset.y = value ? 1 : 0
  }
}

/// Lets every touch through that does not land on a control of the bars.
@available(iOS 26.0, *)
@MainActor
final class ChromeOverlayView: UIView {
  weak var chrome: UITabBarController?

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard let chrome, let hit = super.hitTest(point, with: event), hit !== self else { return nil }
    if !chrome.isTabBarHidden, hit.isDescendant(of: chrome.tabBar) { return hit }
    var view: UIView? = hit
    while let current = view, current !== chrome.view {
      if current is UIControl { return hit }
      view = current.superview
    }
    return nil
  }
}
```

### NativeDialogs.swift

```swift
import Flutter
import UIKit

/// `UIAlertController` for Dart. Works on every iOS version.
@MainActor
enum NativeDialogs {
  static func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
      call.method == "alert" || call.method == "actionSheet"
    else { return result(FlutterMethodNotImplemented) }
    guard let presenter = topViewController() else {
      return result(FlutterError(code: "no_window", message: "No active window", details: nil))
    }
    let isSheet = call.method == "actionSheet"
    let alert = UIAlertController(
      title: args["title"] as? String, message: args["message"] as? String,
      preferredStyle: isSheet ? .actionSheet : .alert)
    // An iPad popover closed by a tap outside runs no action at all.
    let reply = OneShot(result)
    for spec in args["actions"] as? [[String: Any]] ?? [] {
      let id = spec["id"] as? String
      let style: UIAlertAction.Style =
        switch spec["style"] as? String {
        case "cancel": .cancel
        case "destructive": .destructive
        default: .default
        }
      let action = UIAlertAction(title: spec["title"] as? String, style: style) { _ in
        reply.send(style == .cancel ? nil : id)
      }
      alert.addAction(action)
      if spec["preferred"] as? Bool ?? false { alert.preferredAction = action }
    }
    if isSheet, let popover = alert.popoverPresentationController,
      let source = args["source"] as? [Double], source.count == 4
    {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(
        x: source[0], y: source[1], width: source[2], height: source[3])
    }
    objc_setAssociatedObject(alert, &OneShot.key, reply, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    presenter.present(alert, animated: true)
  }

  static func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    var top = scene?.keyWindow?.rootViewController
    while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
    return top
  }
}

/// Answers Dart exactly once: with the action, or with nil when the alert is
/// deallocated without one having run.
private final class OneShot {
  static var key: UInt8 = 0
  private var result: FlutterResult?

  init(_ result: @escaping FlutterResult) { self.result = result }

  func send(_ value: String?) {
    result?(value)
    result = nil
  }

  deinit { result?(nil) }
}
```

## Appendix B. Dart

Files are in `/home/user/lab/liquid-glass/proto/lib/`. `flutter analyze` is clean on 3.50.4.

Startup, in `main()` before `runApp`:

```dart
final chrome = NativeChrome();
await chrome.initialize();
runApp(NativeChromeScope(chrome: chrome, child: const FlutterClawApp()));
```

### chrome_spec.dart

```dart
import 'package:flutter/foundation.dart';

/// One destination of the tab bar. [symbol] is an SF Symbol name; [fallbackIcon]
/// belongs to the Flutter bar and never crosses the channel.
@immutable
class ChromeTab {
  const ChromeTab({required this.id, required this.title, required this.symbol, this.badge});

  final String id;
  final String title;
  final String symbol;
  final String? badge;

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'symbol': symbol,
        'badge': badge,
      };
}

/// One toolbar button. Items with the same [group] share a glass capsule.
/// [title] is mandatory: it is the VoiceOver label, the large-content-viewer
/// label and the row title when UIKit moves the item into the overflow menu.
@immutable
class ChromeItem {
  const ChromeItem({
    required this.id,
    required this.title,
    this.symbol,
    this.group = 0,
    this.prominent = false,
    this.destructive = false,
    this.enabled = true,
    this.selected = false,
    this.badge,
    this.menu = const [],
  });

  final String id;
  final String title;
  final String? symbol;
  final int group;
  final bool prominent;
  final bool destructive;
  final bool enabled;
  final bool selected;
  final String? badge;

  /// Non-empty turns the button into a pull-down menu button.
  final List<ChromeItem> menu;

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'symbol': symbol,
        'group': group,
        'prominent': prominent,
        'destructive': destructive,
        'enabled': enabled,
        'selected': selected,
        'badge': badge,
        'menu': [for (final m in menu) m.toMap()],
      };
}

/// Everything the native chrome shows for one screen. Immutable and compared
/// by value so that rebuilding a widget with the same chrome costs nothing.
@immutable
class ChromeSpec {
  const ChromeSpec({
    this.tabs = const [],
    this.selectedTab,
    this.title,
    this.subtitle,
    this.backTitle,
    this.leading = const [],
    this.trailing = const [],
    this.scrolledUnder = false,
  });

  /// Empty hides the tab bar (pushed screens that own the whole height).
  final List<ChromeTab> tabs;
  final String? selectedTab;
  final String? title;
  final String? subtitle;

  /// Localised "Back"; null means there is nothing to go back to.
  final String? backTitle;
  final List<ChromeItem> leading;
  final List<ChromeItem> trailing;

  /// Whether content is under the top bar: turns the scroll edge effect on.
  final bool scrolledUnder;

  Map<String, Object?> toMap() => {
        'tabs': [for (final t in tabs) t.toMap()],
        'selectedTab': selectedTab,
        'title': title,
        'subtitle': subtitle,
        'backTitle': backTitle,
        'leading': [for (final i in leading) i.toMap()],
        'trailing': [for (final i in trailing) i.toMap()],
        'scrolledUnder': scrolledUnder,
      };
}

/// Deep equality for channel payloads (maps, lists, scalars).
bool samePayload(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.entries.every((e) => b.containsKey(e.key) && samePayload(e.value, b[e.key]));
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!samePayload(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
```

### native_chrome.dart

```dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'chrome_spec.dart';

/// Accessibility settings that Flutter 3.50.4 does not report.
@immutable
class GlassAccessibility {
  const GlassAccessibility({this.reduceTransparency = false, this.crossFade = false});

  factory GlassAccessibility.fromMap(Map<Object?, Object?> map) => GlassAccessibility(
        reduceTransparency: map['reduceTransparency'] == true,
        crossFade: map['prefersCrossFade'] == true,
      );

  final bool reduceTransparency;

  /// Settings > Accessibility > Motion > Prefer Cross-Fade Transitions.
  final bool crossFade;

  @override
  bool operator ==(Object other) =>
      other is GlassAccessibility &&
      other.reduceTransparency == reduceTransparency &&
      other.crossFade == crossFade;

  @override
  int get hashCode => Object.hash(reduceTransparency, crossFade);
}

typedef ChromeHandler = void Function(String id);

/// Owns the channel to the native chrome. A single instance is created in
/// `main()` and exposed through a Riverpod provider.
class NativeChrome {
  NativeChrome({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('ai.flutterclaw/chrome');

  final MethodChannel _channel;
  final List<ChromeClaim> _claims = [];
  Map<String, Object?>? _sent;
  bool _flushScheduled = false;

  /// True only on iOS 26+ with the overlay attached. Never flips afterwards.
  bool get available => _available;
  bool _available = false;

  final ValueNotifier<GlassAccessibility> accessibility =
      ValueNotifier(const GlassAccessibility());

  /// Call once, before `runApp`, so the first frame already knows which chrome
  /// it has to lay out. Anything but a positive answer means "fallback".
  Future<void> initialize() async {
    if (defaultTargetPlatform != TargetPlatform.iOS || kIsWeb) return;
    _channel.setMethodCallHandler(_onCall);
    try {
      final caps = await _channel.invokeMapMethod<String, Object?>('capabilities');
      _available = caps?['liquidGlass'] == true;
      if (caps != null) accessibility.value = GlassAccessibility.fromMap(caps);
    } on MissingPluginException {
      _available = false;
    } on PlatformException {
      _available = false;
    }
  }

  Future<void> _onCall(MethodCall call) async {
    final args = call.arguments;
    switch (call.method) {
      case 'accessibilityChanged':
        accessibility.value = GlassAccessibility.fromMap(args as Map<Object?, Object?>);
      case 'tabSelected':
        _active?.onTab?.call((args as Map)['id'] as String);
      case 'itemPressed':
        _active?.onItem?.call((args as Map)['id'] as String);
    }
  }

  ChromeClaim? get _active {
    for (final claim in _claims.reversed) {
      if (claim.current) return claim;
    }
    return null;
  }

  void _add(ChromeClaim claim) {
    _claims.add(claim);
    _scheduleFlush();
  }

  void _remove(ChromeClaim claim) {
    _claims.remove(claim);
    _scheduleFlush();
  }

  /// Coalesces every change of a frame into one message: a route change
  /// removes one claim and adds another, and UIKit must see one update to
  /// morph the glass between them.
  void _scheduleFlush() {
    if (_flushScheduled || !_available) return;
    _flushScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _flushScheduled = false;
      final active = _active;
      final next = <String, Object?>{
        'visible': active != null,
        // While a Flutter modal covers everything the last spec is kept, so
        // that the bars come back unchanged and the insets do not move.
        ...?active?.spec.toMap(),
      };
      if (samePayload(next, _sent)) return;
      _sent = next;
      unawaited(_channel.invokeMethod<void>('update', next));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// A mounted [ChromeScaffold]'s request for chrome.
class ChromeClaim {
  ChromeClaim(this._owner);

  final NativeChrome _owner;
  ChromeSpec spec = const ChromeSpec();
  bool current = false;
  ChromeHandler? onTab;
  ChromeHandler? onItem;

  void attach() => _owner._add(this);
  void detach() => _owner._remove(this);
  void update({required ChromeSpec spec, required bool current}) {
    this.spec = spec;
    this.current = current;
    _owner._scheduleFlush();
  }
}

/// Gives descendants the [NativeChrome]; tests inject one with a mock channel.
class NativeChromeScope extends InheritedWidget {
  const NativeChromeScope({super.key, required this.chrome, required super.child});

  final NativeChrome chrome;

  static NativeChrome of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeChromeScope>()!.chrome;

  @override
  bool updateShouldNotify(NativeChromeScope oldWidget) => oldWidget.chrome != chrome;
}
```

### chrome_scaffold.dart

```dart
import 'package:flutter/widgets.dart';

import 'chrome_spec.dart';
import 'native_chrome.dart';

/// A screen whose bars are native on iOS 26+ and Flutter widgets elsewhere.
///
/// The body is laid out full-bleed; bars overlap it and arrive as
/// `MediaQuery.padding` (UIKit adds them to the Flutter view controller's safe
/// area). Give every scrollable `padding: MediaQuery.paddingOf(context)`.
class ChromeScaffold extends StatefulWidget {
  const ChromeScaffold({
    super.key,
    required this.spec,
    required this.body,
    required this.fallbackBuilder,
    this.onTab,
    this.onItem,
  });

  final ChromeSpec spec;
  final Widget body;

  /// Builds the Cupertino (iOS 15-25) or Material (Android) scaffold.
  final Widget Function(BuildContext context, ChromeSpec spec, Widget body) fallbackBuilder;
  final ChromeHandler? onTab;
  final ChromeHandler? onItem;

  @override
  State<ChromeScaffold> createState() => _ChromeScaffoldState();
}

class _ChromeScaffoldState extends State<ChromeScaffold> {
  ChromeClaim? _claim;

  void _sync() {
    // False under any Flutter modal (dialog, sheet, menu) and for pages below
    // the top one: both must not own the chrome.
    final routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    // False for the hidden children of an IndexedStack.
    final shown = Visibility.of(context);
    _claim!
      ..onTab = widget.onTab
      ..onItem = _handleItem
      ..update(spec: widget.spec, current: routeCurrent && shown);
  }

  void _handleItem(String id) {
    if (id == 'back') {
      Navigator.of(context).maybePop();
    } else {
      widget.onItem?.call(id);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final chrome = NativeChromeScope.of(context);
    if (_claim == null && chrome.available) _claim = ChromeClaim(chrome)..attach();
    if (_claim != null) _sync();
  }

  @override
  void didUpdateWidget(ChromeScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_claim != null) _sync();
  }

  @override
  void dispose() {
    _claim?.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _claim != null
      ? widget.body
      : widget.fallbackBuilder(context, widget.spec, widget.body);
}
```

### glass_surface.dart

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'native_chrome.dart';

/// System Liquid Glass behind [child]; a solid surface where there is none.
///
/// One instance per screen, for the composer. Never in a list, never nested.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    required this.radius,
    required this.fallbackColor,
    required this.fallbackBorder,
  });

  final Widget child;
  final double radius;
  final Color fallbackColor;
  final Color fallbackBorder;

  static const _noGestures = <Factory<OneSequenceGestureRecognizer>>{};

  @override
  Widget build(BuildContext context) {
    final chrome = NativeChromeScope.of(context);
    if (chrome.available) {
      // Reduce Transparency, Increase Contrast and the user's Liquid Glass
      // setting are applied by UIKit inside the effect.
      return Stack(
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: UiKitView(
                viewType: 'ai.flutterclaw/glass',
                hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                gestureRecognizers: _noGestures,
                creationParams: {'radius': radius},
                creationParamsCodec: const StandardMessageCodec(),
              ),
            ),
          ),
          child,
        ],
      );
    }
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fallbackColor,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: fallbackBorder, width: 0.5),
        ),
        shadows: const [
          BoxShadow(color: Color(0x0D000000), blurRadius: 8, offset: Offset(0, 4)),
        ],
      ),
      child: child,
    );
  }
}
```

### composer.dart

```dart
import 'package:flutter/widgets.dart';

import 'glass_surface.dart';

/// Geometry of the iOS composer: 44 pt controls, 6 pt from the glass edge, so
/// the resting capsule is 56 pt high with a 28 pt radius. The radius stays 28
/// when the text grows, which keeps the round buttons concentric with it.
class IosComposer extends StatelessWidget {
  const IosComposer({
    super.key,
    required this.field,
    required this.leading,
    required this.trailing,
    required this.surface,
    required this.border,
    this.attachments,
  });

  /// A borderless multi-line text field, 1 to 6 lines of 17/22.
  final Widget field;
  final Widget leading;
  final Widget trailing;
  final Widget? attachments;
  final Color surface;
  final Color border;

  static const inset = 6.0;
  static const control = 44.0;
  static const radius = control / 2 + inset;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    // Above the keyboard 8 pt; above bars or the home indicator, whose height
    // is already in the padding, 8 pt more.
    final bottom = (keyboard > 0 ? keyboard : media.padding.bottom) + 8;
    return Padding(
      padding: EdgeInsets.fromLTRB(16 + media.padding.left, 8, 16 + media.padding.right, bottom),
      child: GlassSurface(
        radius: radius,
        fallbackColor: surface,
        fallbackBorder: border,
        child: Padding(
          padding: const EdgeInsets.all(inset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ?attachments,
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  leading,
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
                      child: field,
                    ),
                  ),
                  trailing,
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
```

### ios_dialogs.dart

```dart
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

enum IosActionStyle { normal, cancel, destructive }

class IosAction {
  const IosAction(this.id, this.title, {this.style = IosActionStyle.normal, this.preferred = false});

  final String id;
  final String title;
  final IosActionStyle style;
  final bool preferred;

  Map<String, Object?> toMap() =>
      {'id': id, 'title': title, 'style': style.name, 'preferred': preferred};
}

/// `UIAlertController` on every iOS version: iOS 26 draws it in glass, older
/// versions in their own look, and both follow all accessibility settings.
class IosDialogs {
  const IosDialogs([this._channel = const MethodChannel('ai.flutterclaw/dialogs')]);

  final MethodChannel _channel;

  /// Returns the chosen action's id, or null when dismissed.
  Future<String?> alert({String? title, String? message, required List<IosAction> actions}) {
    assert(actions.isNotEmpty && actions.length <= 3, 'HIG: at most three buttons');
    return _channel.invokeMethod<String>('alert', {
      'title': title,
      'message': message,
      'actions': [for (final a in actions) a.toMap()],
    });
  }

  /// [source] is the context of the control that was tapped: the sheet grows
  /// out of it (iOS 26) and iPad requires it.
  Future<String?> actionSheet(
    BuildContext source, {
    String? title,
    String? message,
    required List<IosAction> actions,
  }) {
    final box = source.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return _channel.invokeMethod<String>('actionSheet', {
      'title': title,
      'message': message,
      'source': [rect.left, rect.top, rect.width, rect.height],
      'actions': [for (final a in actions) a.toMap()],
    });
  }
}
```

### ios_switch.dart

```dart
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// UISwitch as of iOS 26: 63x28 track, 37x24 capsule thumb. Drawn in Flutter,
/// because it scrolls inside lists; no shader and no layer at rest.
class IosSwitch extends StatefulWidget {
  const IosSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.activeColor = const Color(0xFF34C759),
    this.trackColor = const Color(0x4D3C3C43),
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;
  final Color activeColor;
  final Color trackColor;

  @override
  State<IosSwitch> createState() => _IosSwitchState();
}

class _IosSwitchState extends State<IosSwitch> with SingleTickerProviderStateMixin {
  static const _size = Size(63, 28);
  static const _travel = 22.0; // 63 - 37 - 2 * 2
  static const _spring = SpringDescription(mass: 1, stiffness: 452, damping: 44.8);

  late final AnimationController _position =
      AnimationController.unbounded(vsync: this, value: widget.value ? 1 : 0);

  @override
  void didUpdateWidget(IosSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) _settle(0);
  }

  void _settle(double velocity) {
    final target = widget.value ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = target;
    } else {
      _position.animateWith(SpringSimulation(_spring, _position.value, target, velocity));
    }
  }

  void _toggle() {
    HapticFeedback.lightImpact();
    widget.onChanged?.call(!widget.value);
  }

  void _dragUpdate(DragUpdateDetails details) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final delta = details.primaryDelta! / _travel * (rtl ? -1 : 1);
    _position.value = (_position.value + delta).clamp(0.0, 1.0);
  }

  void _dragEnd(DragEndDetails details) {
    if (_position.value >= 0.5 != widget.value) {
      _toggle();
      // The owner may refuse the change; go to whatever it decided.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _settle(0);
      });
    } else {
      _settle(0);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    return Semantics(
      label: widget.semanticLabel,
      toggled: widget.value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? _toggle : null,
        onHorizontalDragUpdate: enabled ? _dragUpdate : null,
        onHorizontalDragEnd: enabled ? _dragEnd : null,
        child: SizedBox(
          width: _size.width,
          height: 44, // touch target; the track is 28
          child: Center(
            child: CustomPaint(
              size: _size,
              painter: _SwitchPainter(
                position: _position,
                on: widget.activeColor,
                off: widget.trackColor,
                rtl: Directionality.of(context) == TextDirection.rtl,
                marks: MediaQuery.onOffSwitchLabelsOf(context),
                opacity: enabled ? 1 : 0.5,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchPainter extends CustomPainter {
  _SwitchPainter({
    required this.position,
    required this.on,
    required this.off,
    required this.rtl,
    required this.marks,
    required this.opacity,
  }) : super(repaint: position);

  final Animation<double> position;
  final Color on;
  final Color off;
  final bool rtl;
  final bool marks;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final t = position.value.clamp(0.0, 1.0);
    final track = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14));
    canvas.drawRRect(track, Paint()..color = _fade(Color.lerp(off, on, t)!));
    if (marks) {
      // Settings > Accessibility > On/Off Labels: I on the leading side, O on
      // the trailing one; the thumb covers the one that does not apply.
      final ink = Paint()
        ..color = _fade(const Color(0xFFFFFFFF))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      final i = Offset(rtl ? 50 : 13, 14);
      final o = Offset(rtl ? 13 : 50, 14);
      if (t > 0.5) canvas.drawLine(i.translate(0, -5), i.translate(0, 5), ink);
      if (t <= 0.5) canvas.drawCircle(o, 5, ink);
    }
    final x = 2 + 22 * (rtl ? 1 - position.value : position.value);
    final thumb = RRect.fromRectAndRadius(Rect.fromLTWH(x, 2, 37, 24), const Radius.circular(12));
    canvas.drawRRect(thumb, Paint()..color = _fade(const Color(0xFFFFFFFF)));
  }

  Color _fade(Color c) => c.withValues(alpha: c.a * opacity);

  @override
  bool shouldRepaint(_SwitchPainter old) =>
      old.on != on || old.off != off || old.rtl != rtl || old.marks != marks || old.opacity != opacity;
}
```

### ios_type.dart

```dart
import 'package:flutter/widgets.dart';

/// SF Pro text styles at the Large (default) content size.
///
/// Sizes, leading and tracking are Apple's published values. No font family is
/// set: '.AppleSystemUIFont' is Flutter's iOS default and picks the optical
/// size. Scaling comes from [MediaQuery.textScalerOf]; never clamp body text.
abstract final class IosType {
  static const largeTitle = TextStyle(fontSize: 34, height: 41 / 34, letterSpacing: 0.40, fontWeight: FontWeight.w700);
  static const title1 = TextStyle(fontSize: 28, height: 34 / 28, letterSpacing: 0.38, fontWeight: FontWeight.w700);
  static const title2 = TextStyle(fontSize: 22, height: 28 / 22, letterSpacing: -0.26, fontWeight: FontWeight.w700);
  static const title3 = TextStyle(fontSize: 20, height: 25 / 20, letterSpacing: -0.45, fontWeight: FontWeight.w600);
  static const headline = TextStyle(fontSize: 17, height: 22 / 17, letterSpacing: -0.43, fontWeight: FontWeight.w600);
  static const body = TextStyle(fontSize: 17, height: 22 / 17, letterSpacing: -0.43);
  static const callout = TextStyle(fontSize: 16, height: 21 / 16, letterSpacing: -0.31);
  static const subheadline = TextStyle(fontSize: 15, height: 20 / 15, letterSpacing: -0.23);
  static const footnote = TextStyle(fontSize: 13, height: 18 / 13, letterSpacing: -0.08);
  static const caption1 = TextStyle(fontSize: 12, height: 16 / 12);
  static const caption2 = TextStyle(fontSize: 11, height: 13 / 11, letterSpacing: 0.06);
}
```

## Appendix C. Tests run

`/home/user/lab/liquid-glass/proto/test/chrome_test.dart`, 13 tests, all passing on Flutter 3.50.4 (Linux):

- one update per change, none for an identical rebuild
- a pushed page takes the bars over in one update, the native Back button pops
- a Flutter modal hides the bars and gives them back
- only the shown child of an `IndexedStack` owns the bars
- native tab selection reaches the active page
- without glass the Flutter bars are built and nothing is sent
- Android gets the fallback
- Reduce Transparency changes are observable
- `GlassSurface` falls back to a painted surface
- the composer is 56 pt high, 8 pt above bar and keyboard
- the switch is 63 pt wide with a 44 pt target and one semantics node, jumps under Reduce Motion, and returns when a drag is refused
