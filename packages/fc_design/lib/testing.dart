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

import 'src/foundation/platform_themes.dart';
import 'src/foundation/theme.dart';

bool _hasFonts = false;

/// Loads the fonts once per test process. Families that are not installed on
/// this machine keep the boxes.
Future<void> loadFcFonts() async {
  if (_hasFonts) return;
  _hasFonts = true;

  Future<void> load(String family, Iterable<String> paths) async {
    final files = paths.map(File.new).where((file) => file.existsSync());
    if (files.isEmpty) return;
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(
        file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
    }
    await loader.load();
  }

  final flutter = Platform.environment['FLUTTER_ROOT'] ?? _flutterRoot();
  final material = '$flutter/bin/cache/artifacts/material_fonts';
  await load('Roboto', [
    for (final weight in ['Regular', 'Medium', 'Bold', 'Italic'])
      '$material/Roboto-$weight.ttf',
  ]);
  await load('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  final inter = [
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold', 'Italic'])
      '/usr/share/fonts/opentype/inter/Inter-$weight.otf',
  ];
  await load('CupertinoSystemText', inter);
  await load('CupertinoSystemDisplay', inter);
  const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
  await load('Menlo', const [mono]);
  await load('monospace', const [mono]);
  await load('Noto Color Emoji', const [
    '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf',
  ]);
  await load('packages/fc_design/FcSymbols', [
    '${_packageRoot('fc_design')}/assets/fonts/FcSymbols.ttf',
  ]);
  await load('packages/cupertino_icons/CupertinoIcons', [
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

  /// Writes what is on the screen to `build/shots/[name].png` below the current
  /// package, for a person to look at.
  Future<File> shoot(String name) async {
    final boundary = renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey(#fcStage)),
    );
    final file = File('build/shots/$name.png');
    await runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(data!.buffer.asUint8List());
    });
    return file;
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
              child: Navigator(
                onGenerateRoute: (settings) => PageRouteBuilder<void>(
                  settings: settings,
                  transitionDuration: Duration.zero,
                  pageBuilder: (context, _, _) => page,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
