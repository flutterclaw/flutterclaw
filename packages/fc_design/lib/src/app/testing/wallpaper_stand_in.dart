import 'package:material_ui/material_ui.dart';

/// The finished roles that Android 14 and later make of a wallpaper of [color],
/// by the names under which the platform side sends them.
Map<String, int> wallpaperOf(Color color) => {
  'accent1_500': color.toARGB32(),
  for (final brightness in Brightness.values)
    for (final MapEntry(:key, :value) in _roles(
      ColorScheme.fromSeed(seedColor: color, brightness: brightness),
    ).entries)
      '${key}_${brightness.name}': value.toARGB32(),
};

Map<String, Color> _roles(ColorScheme scheme) => {
  'primary': scheme.primary,
  'on_primary': scheme.onPrimary,
  'primary_container': scheme.primaryContainer,
  'on_primary_container': scheme.onPrimaryContainer,
  'secondary': scheme.secondary,
  'on_secondary': scheme.onSecondary,
  'secondary_container': scheme.secondaryContainer,
  'on_secondary_container': scheme.onSecondaryContainer,
  'tertiary': scheme.tertiary,
  'on_tertiary': scheme.onTertiary,
  'tertiary_container': scheme.tertiaryContainer,
  'on_tertiary_container': scheme.onTertiaryContainer,
  'error': scheme.error,
  'on_error': scheme.onError,
  'error_container': scheme.errorContainer,
  'on_error_container': scheme.onErrorContainer,
  'surface': scheme.surface,
  'on_surface': scheme.onSurface,
  'on_surface_variant': scheme.onSurfaceVariant,
  'surface_dim': scheme.surfaceDim,
  'surface_bright': scheme.surfaceBright,
  'surface_container_lowest': scheme.surfaceContainerLowest,
  'surface_container_low': scheme.surfaceContainerLow,
  'surface_container': scheme.surfaceContainer,
  'surface_container_high': scheme.surfaceContainerHigh,
  'surface_container_highest': scheme.surfaceContainerHighest,
  'outline': scheme.outline,
  'outline_variant': scheme.outlineVariant,
};
