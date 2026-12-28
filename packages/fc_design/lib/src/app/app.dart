import 'dart:async';
import 'dart:io' show Platform;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoApp;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show GlobalMaterialLocalizations, MaterialApp;

import '../foundation/palette.dart';
import '../foundation/platform_themes.dart';
import '../foundation/theme.dart';
import 'native/native_chrome.dart';
import 'native/system_scope.dart';
import 'native/system_settings.dart';
import 'strings.dart';
import 'wallpaper_scheme.dart';

/// Whether the app follows the system between light and dark.
enum FcAppearance { system, light, dark }

/// Root of the app: `CupertinoApp` on iOS and `MaterialApp` on Android, with
/// our theme below it.
///
/// The first frame waits for one short answer of the platform, so that it already
/// has the colors of the wallpaper and the right bars.
class FcApp extends StatefulWidget {
  const FcApp({
    required this.routerConfig,
    required this.title,
    this.appearance = FcAppearance.system,
    this.wallpaperColors = true,
    this.reduceMotion = false,
    this.reduceTransparency = false,
    this.locale,
    this.localeOf,
    this.localizationsDelegates = const [],
    this.supportedLocales = const [Locale('en')],
    this.strings = const FcStrings(),
    this.languageOverride,
    this.builder,
    super.key,
  });

  final RouterConfig<Object> routerConfig;

  /// Shown by the system in the list of recent apps.
  final String title;
  final FcAppearance appearance;

  /// Whether Android takes the colors from the wallpaper. Phones without that
  /// feature use our own scheme.
  final bool wallpaperColors;

  /// Stops motion that is not caused by the user, on top of the setting of the
  /// system. The app sets it on battery saver.
  final bool reduceMotion;

  /// Leaves out what we blur ourselves, on top of the setting of the system. The
  /// app sets it on battery saver. The bars of iOS follow only the system.
  final bool reduceTransparency;

  final Locale? locale;

  /// Which one to show when [locale] is chosen and the phone has the languages
  /// `ofPhone`. It can add the region of the phone. Null for the best match among
  /// [supportedLocales].
  final Locale Function(Locale? chosen, List<Locale>? ofPhone)? localeOf;

  /// Of the app. Those of the platform are added.
  final List<LocalizationsDelegate<Object?>> localizationsDelegates;
  final List<Locale> supportedLocales;
  final FcStrings strings;

  /// Shows the app in another design language than that of the platform.
  final DesignLanguage? languageOverride;

  /// Wraps all pages, below the theme and the words of the design system.
  final TransitionBuilder? builder;

  @override
  State<FcApp> createState() => _FcAppState();
}

class _FcAppState extends State<FcApp> {
  final _reader = SystemSettingsReader();
  NativeChrome? _chrome;

  /// Shows the app without the answer of a platform side that never gives one.
  Timer? _patience;
  bool _ready = false;

  /// What was sent last with [SystemSettingsReader.setAppearance].
  ({bool? dark, bool rightToLeft})? _sent;

  @override
  void initState() {
    super.initState();
    _reader.settings.addListener(_onSettings);
    WidgetsBinding.instance.deferFirstFrame();
    if (defaultTargetPlatform == TargetPlatform.android) {
      // Bars of the system are always transparent; ours lie below them.
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    unawaited(_reader.load().whenComplete(_showFirstFrame));
    _patience = Timer(const Duration(milliseconds: 500), _showFirstFrame);
  }

  void _showFirstFrame() {
    if (_ready) return;
    _ready = true;
    _patience?.cancel();
    WidgetsBinding.instance.allowFirstFrame();
  }

  @override
  void dispose() {
    _showFirstFrame();
    _reader
      ..settings.removeListener(_onSettings)
      ..close();
    _chrome?.close();
    super.dispose();
  }

  void _onSettings() => setState(() {});

  DesignLanguage _language(SystemSettings settings) {
    if (widget.languageOverride case final language?) return language;
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      return DesignLanguage.material;
    }
    return settings.nativeBars || _isGlassSystem
        ? DesignLanguage.glass
        : DesignLanguage.cupertino;
  }

  /// "Version 26.1 (Build 23B74)". Only read on iOS itself.
  static final bool _isGlassSystem =
      Platform.isIOS &&
      (int.tryParse(
                RegExp(r'\d+').stringMatch(Platform.operatingSystemVersion) ??
                    '',
              ) ??
              0) >=
          26;

  void _sendAppearance({required bool rightToLeft}) {
    final next = (
      dark: switch (widget.appearance) {
        FcAppearance.system => null,
        FcAppearance.light => false,
        FcAppearance.dark => true,
      },
      rightToLeft: rightToLeft,
    );
    if (next == _sent) return;
    _sent = next;
    _reader.setAppearance(dark: next.dark, rightToLeft: next.rightToLeft);
  }

  Widget _wrap(BuildContext context, FcThemeData theme, Widget? child) {
    final direction = Directionality.of(context);
    _sendAppearance(rightToLeft: direction == TextDirection.rtl);
    final settings = _reader.settings.value;
    final glass = theme.language == DesignLanguage.glass && settings.nativeBars;
    if (glass) {
      final waits = theme.colors.tone(FcTone.needsYou);
      (_chrome ??= NativeChrome()).setColors(
        accent: theme.colors.accent,
        badge: waits.solid,
        onBadge: waits.onSolid,
      );
    }
    final media = MediaQuery.of(context);
    var result = child ?? const SizedBox.shrink();
    if (widget.builder case final builder?) {
      final pages = result;
      result = Builder(builder: (context) => builder(context, pages));
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _systemBars(theme),
      child: MediaQuery(
        data: media.copyWith(
          disableAnimations: theme.motion.reduced,
          highContrast: theme.colors.highContrast,
        ),
        child: SystemScope(
          settings: settings,
          child: FcTheme(
            data: theme,
            child: FcStringsScope(
              strings: widget.strings,
              child: NativeChromeScope(
                chrome: glass ? _chrome : null,
                child: DefaultTextStyle(
                  style: theme.type.body.copyWith(color: theme.colors.text),
                  child: IconTheme(
                    data: IconThemeData(color: theme.colors.text, size: 24),
                    child: result,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Icons that can be read on our pages, and no background of the system's own.
  static SystemUiOverlayStyle _systemBars(FcThemeData theme) {
    final dark = theme.colors.isDark;
    final icons = dark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: const Color(0x00000000),
      statusBarIconBrightness: icons,
      statusBarBrightness: theme.colors.brightness,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarColor: const Color(0x00000000),
      systemNavigationBarDividerColor: const Color(0x00000000),
      systemNavigationBarIconBrightness: icons,
      systemNavigationBarContrastEnforced: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Brightness, contrast and motion come from the window, before there is an
    // app that would provide them.
    return MediaQuery.fromView(
      view: View.of(context),
      child: Builder(builder: _buildApp),
    );
  }

  Widget _buildApp(BuildContext context) {
    final settings = _reader.settings.value;
    final language = _language(settings);
    final brightness = switch (widget.appearance) {
      FcAppearance.light => Brightness.light,
      FcAppearance.dark => Brightness.dark,
      FcAppearance.system => MediaQuery.platformBrightnessOf(context),
    };
    final highContrast =
        MediaQuery.highContrastOf(context) || settings.contrast > 0;
    final reduceMotion =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    final delegates = <LocalizationsDelegate<Object?>>[
      ...widget.localizationsDelegates,
      // Those of Cupertino and of the widgets library are among them.
      ...GlobalMaterialLocalizations.delegates,
    ];

    // Asked with the chosen one, if there is any, and with those of the phone.
    final resolve = switch (widget.localeOf) {
      null => null,
      final localeOf => (List<Locale>? _, Iterable<Locale> _) => localeOf(
        widget.locale,
        WidgetsBinding.instance.platformDispatcher.locales,
      ),
    };

    if (language.isApple) {
      final theme = fcAppleThemeData(
        brightness: brightness,
        glass: language == DesignLanguage.glass,
        highContrast: highContrast,
        reduceMotion: reduceMotion,
        reduceTransparency:
            widget.reduceTransparency || settings.reduceTransparency,
        textScaler: MediaQuery.textScalerOf(context),
      );
      return CupertinoApp.router(
        routerConfig: widget.routerConfig,
        title: widget.title,
        theme: fcCupertinoTheme(theme),
        locale: widget.locale,
        localeListResolutionCallback: resolve,
        localizationsDelegates: delegates,
        supportedLocales: widget.supportedLocales,
        debugShowCheckedModeBanner: false,
        builder: (context, child) => _wrap(context, theme, child),
      );
    }

    final scheme =
        (widget.wallpaperColors
            ? fcWallpaperScheme(
                settings.wallpaper,
                brightness,
                highContrast: highContrast,
              )
            : null) ??
        fcBrandScheme(brightness, highContrast: highContrast);
    final material = fcMaterialTheme(scheme);
    final theme = fcMaterialThemeData(
      material,
      highContrast: highContrast,
      reduceMotion: reduceMotion,
    );
    return MaterialApp.router(
      routerConfig: widget.routerConfig,
      title: widget.title,
      theme: material,
      color: scheme.primary,
      locale: widget.locale,
      localeListResolutionCallback: resolve,
      localizationsDelegates: delegates,
      supportedLocales: widget.supportedLocales,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => _wrap(context, theme, child),
    );
  }
}
