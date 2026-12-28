import 'package:material_ui/material_ui.dart';

import '../foundation/platform_themes.dart';

/// The colors of the app on Android: from the wallpaper, or our own where
/// [wallpaper] is empty.
ColorScheme fcAndroidScheme(
  Map<String, int> wallpaper,
  Brightness brightness, {
  bool highContrast = false,
}) =>
    fcWallpaperScheme(wallpaper, brightness, highContrast: highContrast) ??
    fcBrandScheme(brightness, highContrast: highContrast);

/// The color scheme that Android made from the wallpaper, from what the platform
/// side read: finished roles from Android 14 on, tones of three accents before
/// that, nothing before Android 12.
///
/// The roles already follow the contrast the user has chosen in the system.
ColorScheme? fcWallpaperScheme(
  Map<String, int> colors,
  Brightness brightness, {
  bool highContrast = false,
}) {
  final seed = colors['accent1_500'];
  if (seed == null) return null;
  final light = brightness == Brightness.light;
  final base = ColorScheme.fromSeed(
    seedColor: Color(seed),
    brightness: brightness,
    contrastLevel: highContrast ? 1 : 0,
  ).copyWith(surfaceTint: const Color(0x00000000));

  Color? read(String key) => switch (colors[key]) {
    final value? => Color(value),
    null => null,
  };
  final suffix = light ? '_light' : '_dark';
  if (colors.containsKey('primary$suffix')) {
    Color? role(String name) => read('$name$suffix');
    return base.copyWith(
      primary: role('primary'),
      onPrimary: role('on_primary'),
      primaryContainer: role('primary_container'),
      onPrimaryContainer: role('on_primary_container'),
      secondary: role('secondary'),
      onSecondary: role('on_secondary'),
      secondaryContainer: role('secondary_container'),
      onSecondaryContainer: role('on_secondary_container'),
      tertiary: role('tertiary'),
      onTertiary: role('on_tertiary'),
      tertiaryContainer: role('tertiary_container'),
      onTertiaryContainer: role('on_tertiary_container'),
      error: role('error'),
      onError: role('on_error'),
      errorContainer: role('error_container'),
      onErrorContainer: role('on_error_container'),
      surface: role('surface'),
      onSurface: role('on_surface'),
      onSurfaceVariant: role('on_surface_variant'),
      surfaceDim: role('surface_dim'),
      surfaceBright: role('surface_bright'),
      surfaceContainerLowest: role('surface_container_lowest'),
      surfaceContainerLow: role('surface_container_low'),
      surfaceContainer: role('surface_container'),
      surfaceContainerHigh: role('surface_container_high'),
      surfaceContainerHighest: role('surface_container_highest'),
      outline: role('outline'),
      outlineVariant: role('outline_variant'),
    );
  }
  // The generated roles of high contrast are better than the plain tones.
  if (highContrast) return base;
  // Android 12 and 13 number their tones backward: 600 is tone 40.
  Color? tone(int accent, int light40, int dark80) =>
      read('accent${accent}_${light ? light40 : dark80}');
  return base.copyWith(
    primary: tone(1, 600, 200),
    onPrimary: tone(1, 0, 800),
    primaryContainer: tone(1, 100, 700),
    onPrimaryContainer: tone(1, 900, 100),
    secondary: tone(2, 600, 200),
    onSecondary: tone(2, 0, 800),
    secondaryContainer: tone(2, 100, 700),
    onSecondaryContainer: tone(2, 900, 100),
    tertiary: tone(3, 600, 200),
    onTertiary: tone(3, 0, 800),
    tertiaryContainer: tone(3, 100, 700),
    onTertiaryContainer: tone(3, 900, 100),
  );
}
