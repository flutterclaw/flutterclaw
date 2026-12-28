/// Renders components in tests as they look on a phone.
///
/// Flutter's tests draw text as boxes. [loadFcFonts] loads the real fonts of the
/// SDK, and Inter in place of San Francisco, whose license does not allow it
/// anywhere but on Apple's systems.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoTheme, DefaultCupertinoLocalizations;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show DefaultMaterialLocalizations, Material, MaterialType, Theme;

import 'src/app/app.dart';
import 'src/app/native/system_settings.dart';
import 'src/app/testing/app_stage.dart';
import 'src/app/testing/glass_bars_stand_in.dart';
import 'src/app/testing/wallpaper_stand_in.dart';
import 'src/foundation/platform_themes.dart';
import 'src/foundation/theme.dart';

export 'src/app/testing/app_stage.dart' show singlePageRouter;
export 'src/app/testing/copied.dart';
export 'src/app/testing/obstacles.dart';

final String? _wallpaper = Platform.environment['FC_WALLPAPER'];

/// The colors that Android 14 makes of the wallpaper of `FC_WALLPAPER`.
final Map<String, int> shownWallpaper = switch (_wallpaper) {
  final color? => wallpaperOf(Color(int.parse('FF$color', radix: 16))),
  null => const {},
};

bool _hasFonts = false;
bool _hasScripts = false;

/// Finds emoji and other scripts, as the system does by itself.
class _WithFallback extends StatelessWidget {
  const _WithFallback({required this.family, required this.child});

  final String family;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamilyFallback: _fallback),
        primaryTextTheme: theme.primaryTextTheme.apply(
          fontFamilyFallback: _fallback,
        ),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(fontFamily: family, fontFamilyFallback: _fallback),
        child: child,
      ),
    );
  }
}

/// Families for what Roboto and Inter do not contain.
const List<String> _fallback = [
  'Noto Color Emoji',
  'Noto Sans Arabic',
  'Noto Sans Devanagari',
  'Noto Sans Thai',
  // Draws Chinese and Korean in their own forms where the text has that locale.
  'Noto Sans CJK JP',
];

/// Loads the fonts for other scripts, which are large. Only pictures need them.
Future<void> loadFcScripts() async {
  if (_hasScripts) return;
  _hasScripts = true;
  const noto = '/usr/share/fonts/truetype/noto/NotoSans';
  for (final script in ['Arabic', 'Devanagari', 'Thai']) {
    await _load('Noto Sans $script', [
      '$noto$script-Regular.ttf',
      '$noto$script-Bold.ttf',
    ]);
  }
  await _load('Noto Sans CJK JP', const [
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc',
  ]);
}

Future<void> _load(String family, Iterable<String> paths) async {
  final files = paths.map(File.new).where((file) => file.existsSync());
  if (files.isEmpty) return;
  final loader = FontLoader(family);
  for (final file in files) {
    loader.addFont(file.readAsBytes().then(ByteData.sublistView));
  }
  await loader.load();
}

/// Loads the fonts once per test process. The emoji of this machine are only
/// for pictures; without them there are boxes.
Future<void> loadFcFonts() async {
  if (_hasFonts) return;
  _hasFonts = true;

  final flutter = Platform.environment['FLUTTER_ROOT'] ?? _flutterRoot();
  final material = '$flutter/bin/cache/artifacts/material_fonts';
  await _load('Roboto', [
    for (final weight in ['Regular', 'Medium', 'Bold', 'Italic'])
      '$material/Roboto-$weight.ttf',
  ]);
  await _load('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  // Not from the system: text would have other sizes on other computers.
  final own = '${_packageRoot('fc_design')}/test/fonts';
  final inter = [
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold', 'Italic'])
      '$own/Inter-$weight.otf',
  ];
  await _load('CupertinoSystemText', inter);
  await _load('CupertinoSystemDisplay', inter);
  final mono = ['$own/DejaVuSansMono.ttf'];
  await _load('Menlo', mono);
  await _load('monospace', mono);
  await _load('Noto Color Emoji', const [
    '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf',
  ]);
  await _load('packages/fc_design/FcSymbols', [
    '${_packageRoot('fc_design')}/assets/fonts/FcSymbols.ttf',
  ]);
  await _load('packages/cupertino_icons/CupertinoIcons', [
    '${_packageRoot('cupertino_icons')}/assets/CupertinoIcons.ttf',
  ]);
}

/// The SDK that runs this test: `bin/cache/artifacts/engine/…/flutter_tester`.
String _flutterRoot() => Platform.resolvedExecutable.split('/bin/cache/').first;

String _packageRoot(String package) {
  var directory = Directory.current;
  while (true) {
    final config = File('${directory.path}/.dart_tool/package_config.json');
    if (config.existsSync()) {
      final match = RegExp('"name":\\s*"$package",\\s*"rootUri":\\s*"([^"]+)"')
          .firstMatch(config.readAsStringSync());
      if (match != null) {
        final uri = Uri.parse(match[1]!);
        return config.parent.uri.resolveUri(uri).toFilePath();
      }
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('No package config lists $package');
    }
    directory = parent;
  }
}

/// How a component is shown in a test.
@immutable
final class FcLook {
  const FcLook(
    this.language, {
    this.brightness = Brightness.light,
    this.textScale = 1,
    this.direction = TextDirection.ltr,
    this.highContrast = false,
    this.reduceMotion = true,
    this.size = const Size(393, 852),
    this.padding = EdgeInsets.zero,
  });

  final DesignLanguage language;
  final Brightness brightness;
  final double textScale;
  final TextDirection direction;
  final bool highContrast;

  /// On by default, so that a picture does not depend on the moment.
  final bool reduceMotion;

  /// Of the window, in logical pixels.
  final Size size;

  /// What the system bars cover.
  final EdgeInsets padding;

  FcThemeData get theme => language == DesignLanguage.material
      ? fcMaterialThemeData(
          fcMaterialTheme(
            fcBrandScheme(brightness, highContrast: highContrast),
          ),
          highContrast: highContrast,
          reduceMotion: reduceMotion,
        )
      : fcAppleThemeData(
          brightness: brightness,
          glass: language == DesignLanguage.glass,
          highContrast: highContrast,
          reduceMotion: reduceMotion,
          textScaler: TextScaler.linear(textScale),
        );

  /// `material_dark_200_rtl`, for file names.
  String get name => [
    language.name,
    brightness.name,
    if (textScale != 1) '${(textScale * 100).round()}',
    if (direction == TextDirection.rtl) 'rtl',
    if (highContrast) 'contrast',
    if (size.width >= 600) '${size.width.round()}',
  ].join('_');

  /// The same look in another window.
  FcLook inWindow(Size size, [EdgeInsets padding = EdgeInsets.zero]) => FcLook(
    language,
    brightness: brightness,
    textScale: textScale,
    direction: direction,
    highContrast: highContrast,
    reduceMotion: reduceMotion,
    size: size,
    padding: padding,
  );

  /// Both platforms, light and dark.
  static const basics = [
    FcLook(DesignLanguage.cupertino),
    FcLook(DesignLanguage.cupertino, brightness: Brightness.dark),
    FcLook(DesignLanguage.material),
    FcLook(DesignLanguage.material, brightness: Brightness.dark),
  ];

  /// The settings under which layouts break.
  static const hard = [
    FcLook(DesignLanguage.cupertino, textScale: 2),
    FcLook(DesignLanguage.material, textScale: 2),
    FcLook(DesignLanguage.cupertino, direction: TextDirection.rtl),
    FcLook(DesignLanguage.material, direction: TextDirection.rtl),
    FcLook(DesignLanguage.cupertino, highContrast: true),
    FcLook(
      DesignLanguage.material,
      brightness: Brightness.dark,
      highContrast: true,
    ),
  ];
}

extension FcWidgetTester on WidgetTester {
  static const _pictureTime = Duration(milliseconds: 40);

  /// Shows [child] on a page with [look], inside of a navigator.
  ///
  /// Pumps once and settles only on [settle]: a component that never comes to
  /// rest would otherwise hang the test.
  Future<void> pumpFc(
    Widget child, {
    FcLook look = const FcLook(DesignLanguage.material),
    bool settle = true,
  }) async {
    await runAsync(loadFcFonts);
    view
      ..devicePixelRatio = 2
      ..physicalSize = look.size * 2;
    addTearDown(view.reset);
    await pumpWidget(_Stage(look: look, child: child));
    if (settle) await pumpAndSettle(const Duration(milliseconds: 50));
  }

  /// Shows a whole screen inside of a real [FcApp], in a window of [FcLook.size]
  /// with [FcLook.padding]. With [DesignLanguage.glass] the bars of the system are
  /// drawn by a stand-in, see [glassSystem].
  ///
  /// Give it either the [home] page or a [router]. With [picture], call [shoot]
  /// afterwards.
  Future<void> pumpFcApp({
    Widget? home,
    RouterConfig<Object>? router,
    FcLook look = const FcLook(DesignLanguage.material),
    bool settle = true,
    bool picture = false,
  }) {
    final config = router ?? singlePageRouter(home!);
    return pumpFcWindow(
      (stage) => FcApp(
        routerConfig: config,
        title: 'Test',
        languageOverride: look.language,
        builder: (context, child) => Directionality(
          textDirection: look.direction,
          child: stage(context, child),
        ),
      ),
      look: look,
      settle: settle,
      picture: picture,
    );
  }

  /// Shows an app that contains an [FcApp] of its own. The app puts the stage it
  /// is given around all of its pages, below its own direction of text.
  Future<void> pumpFcWindow(
    Widget Function(TransitionBuilder stage) app, {
    FcLook look = const FcLook(DesignLanguage.material),
    bool settle = true,
    bool picture = false,
  }) async {
    await runAsync(loadFcFonts);
    if (picture) await runAsync(loadFcScripts);
    final padding = FakeViewPadding(
      left: look.padding.left * 2,
      top: look.padding.top * 2,
      right: look.padding.right * 2,
      bottom: look.padding.bottom * 2,
    );
    view
      ..devicePixelRatio = 2
      ..physicalSize = look.size * 2
      ..padding = padding
      ..viewPadding = padding;
    platformDispatcher
      ..platformBrightnessTestValue = look.brightness
      ..textScaleFactorTestValue = look.textScale
      ..accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
        disableAnimations: look.reduceMotion,
        highContrast: look.highContrast,
      );
    addTearDown(view.reset);
    addTearDown(platformDispatcher.clearAllTestValues);
    glassSystem(nativeBars: look.language == DesignLanguage.glass);

    await pumpWidget(
      RepaintBoundary(
        key: const ValueKey(#fcStage),
        child: app(
          (context, child) => _WithFallback(
            family: look.language.isApple ? 'CupertinoSystemText' : 'Roboto',
            child: SystemEdgesStandIn(child: GlassBarsStandIn(child: child!)),
          ),
        ),
      ),
    );
    // The answer of the platform comes after the first build.
    await pump();
    if (settle) await pumpAndSettle(const Duration(milliseconds: 50));
    if (look.language == DesignLanguage.glass) {
      // The picture in a title is made outside of the fake time of the test.
      await runAsync(() => Future<void>.delayed(_pictureTime));
      await pump();
      await pump();
    }
  }

  /// Answers the design system like iOS 26 does, and returns what is sent to the
  /// bars from then on.
  List<MethodCall> glassSystem({bool nativeBars = true}) {
    final calls = <MethodCall>[];
    final messenger = binding.defaultBinaryMessenger;
    const system = MethodChannel('ai.flutterclaw/design/system');
    const chrome = MethodChannel('ai.flutterclaw/design/chrome');
    SystemSettingsReader.forget();
    messenger
      ..setMockMethodCallHandler(system, (call) async {
        return call.method == 'get'
            ? {'nativeBars': nativeBars, 'wallpaper': shownWallpaper}
            : null;
      })
      ..setMockMethodCallHandler(chrome, (call) async {
        calls.add(call);
        return null;
      });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(system, null)
        ..setMockMethodCallHandler(chrome, null);
    });
    return calls;
  }

  /// Writes what is on the screen to `build/shots/[name].png` below the current
  /// package, for a person to look at. With the environment variable
  /// `FC_LANGUAGE` the folder is `build/shots/<language>`, and its file `cut.txt`
  /// lists the texts that did not fit and end with an ellipsis. With
  /// `FC_WALLPAPER`, such as `3E8E41`, Android has the colors of a wallpaper of
  /// that color, and the folder is named after it as well.
  Future<File> shoot(String name) async {
    final boundary = renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey(#fcStage)),
    );
    final language = Platform.environment['FC_LANGUAGE'];
    final folder = ['build/shots', ?language, ?_wallpaper].join('/');
    final file = File('$folder/$name.png');
    // Tests draw shadows as solid shapes unless they are told otherwise.
    debugDisableShadows = false;
    _repaint(boundary);
    await pump();
    await runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(data!.buffer.asUint8List());
    });
    debugDisableShadows = true;
    _repaint(boundary);
    if (language != null) {
      final cut = [for (final text in _cutTexts(boundary)) '$name\t$text\n'];
      File('$folder/cut.txt')
          .writeAsStringSync(cut.join(), mode: FileMode.append);
    }
    return file;
  }

  static Iterable<String> _cutTexts(RenderObject object) sync* {
    if (object is RenderParagraph && object.didExceedMaxLines) {
      yield object.text.toPlainText().replaceAll('\n', ' ');
    }
    final below = <RenderObject>[];
    object.visitChildrenForSemantics(below.add);
    for (final child in below) {
      yield* _cutTexts(child);
    }
  }

  static void _repaint(RenderObject object) {
    object.markNeedsPaint();
    // A box keeps the shadows it was first painted with, until it gets another
    // decoration.
    if (object case RenderDecoratedBox(:final decoration)) {
      object
        ..decoration = const BoxDecoration()
        ..decoration = decoration;
    }
    object.visitChildren(_repaint);
  }
}

class _Stage extends StatelessWidget {
  const _Stage({required this.look, required this.child});

  final FcLook look;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fc = look.theme;
    final media = MediaQueryData(
      size: look.size,
      devicePixelRatio: 2,
      textScaler: TextScaler.linear(look.textScale),
      platformBrightness: look.brightness,
      highContrast: look.highContrast,
      disableAnimations: look.reduceMotion,
      padding: look.padding,
      viewPadding: look.padding,
      supportsShowingSystemContextMenu: View.of(context)
          .platformDispatcher
          .supportsShowingSystemContextMenu,
    );
    Widget page = ColoredBox(
      color: fc.colors.page,
      child: DefaultTextStyle(
        style: fc.type.body.copyWith(
          color: fc.colors.text,
          fontFamily: fc.isApple ? 'CupertinoSystemText' : 'Roboto',
          fontFamilyFallback: const ['Noto Color Emoji'],
        ),
        child: IconTheme(
          data: IconThemeData(color: fc.colors.text, size: 24),
          child: child,
        ),
      ),
    );
    if (fc.isApple) {
      page = CupertinoTheme(data: fcCupertinoTheme(fc), child: page);
    } else {
      page = Theme(
        data: fcMaterialTheme(
          fcBrandScheme(look.brightness, highContrast: look.highContrast),
        ),
        child: Material(type: MaterialType.transparency, child: page),
      );
    }
    return RepaintBoundary(
      key: const ValueKey(#fcStage),
      child: Localizations(
        locale: const Locale('en'),
        delegates: const [
          DefaultWidgetsLocalizations.delegate,
          DefaultMaterialLocalizations.delegate,
          DefaultCupertinoLocalizations.delegate,
        ],
        child: Directionality(
          textDirection: look.direction,
          child: MediaQuery(
            data: media,
            child: FcTheme(
              data: fc,
              child: _OnStage(
                page: page,
                child: Navigator(
                  onGenerateRoute: (settings) => PageRouteBuilder<void>(
                    settings: settings,
                    transitionDuration: Duration.zero,
                    pageBuilder: (context, _, _) => _OnStage.of(context),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The page of the newest `pumpFc`. A route is made only once, so it asks for the page
/// here.
class _OnStage extends InheritedWidget {
  const _OnStage({required this.page, required super.child});

  final Widget page;

  static Widget of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OnStage>()!.page;

  @override
  bool updateShouldNotify(_OnStage old) => page != old.page;
}
