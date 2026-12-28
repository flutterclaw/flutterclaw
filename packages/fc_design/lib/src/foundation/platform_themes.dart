import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoTextThemeData, CupertinoThemeData;
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'metrics.dart';
import 'motion.dart';
import 'palette.dart';
import 'theme.dart';
import 'type.dart';

/// Our color scheme on Android, for phones without wallpaper colors and for
/// users who prefer it: neutral surfaces, and [AgentHue.wing] as the accent.
///
/// The neutrals are written down because the generated ones take the hue of the
/// seed, and a violet seed makes pink paper.
ColorScheme fcBrandScheme(Brightness brightness, {bool highContrast = false}) {
  final wing = AgentHue.wing.colors(brightness, highContrast: highContrast);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: AgentHue.wing.colors(Brightness.light).solid,
        brightness: brightness,
        contrastLevel: highContrast ? 1 : 0,
      ).copyWith(
        primary: wing.solid,
        onPrimary: wing.onSolid,
        primaryContainer: wing.container,
        onPrimaryContainer: wing.onContainer,
        surfaceTint: const Color(0x00000000),
      );
  return brightness == Brightness.light
      ? scheme.copyWith(
          surface: const Color(0xFFFCFCFD),
          surfaceDim: const Color(0xFFDBDBDF),
          surfaceBright: const Color(0xFFFCFCFD),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          surfaceContainerLow: const Color(0xFFF6F6F8),
          surfaceContainer: const Color(0xFFF1F1F4),
          surfaceContainerHigh: const Color(0xFFEBEBEF),
          surfaceContainerHighest: const Color(0xFFE5E5EA),
          onSurface: highContrast
              ? const Color(0xFF000000)
              : const Color(0xFF1B1B1F),
          onSurfaceVariant: highContrast
              ? const Color(0xFF2B2C33)
              : const Color(0xFF4A4B54),
          outline: highContrast
              ? const Color(0xFF45464E)
              : const Color(0xFF777883),
          outlineVariant: highContrast
              ? const Color(0xFF5F606A)
              : const Color(0xFFCBCBD4),
        )
      : scheme.copyWith(
          surface: const Color(0xFF111114),
          surfaceDim: const Color(0xFF111114),
          surfaceBright: const Color(0xFF37373C),
          surfaceContainerLowest: const Color(0xFF0B0B0E),
          surfaceContainerLow: const Color(0xFF18181C),
          surfaceContainer: const Color(0xFF1D1D21),
          surfaceContainerHigh: const Color(0xFF27272C),
          surfaceContainerHighest: const Color(0xFF323237),
          onSurface: highContrast
              ? const Color(0xFFFFFFFF)
              : const Color(0xFFE5E5EA),
          onSurfaceVariant: highContrast
              ? const Color(0xFFEDEDF6)
              : const Color(0xFFC6C6D0),
          outline: highContrast
              ? const Color(0xFFDADAE4)
              : const Color(0xFF90909B),
          outlineVariant: highContrast
              ? const Color(0xFFA1A2AD)
              : const Color(0xFF46464F),
        );
}

/// What our components need on Android, taken from [theme].
FcThemeData fcMaterialThemeData(
  ThemeData theme, {
  bool highContrast = false,
  bool reduceMotion = false,
}) => FcThemeData(
  language: DesignLanguage.material,
  colors: FcColors.material(theme.colorScheme, highContrast: highContrast),
  // The text theme of ThemeData has no sizes until it is combined with the
  // geometry, which Theme.of does for widgets.
  type: FcType.material(
    ThemeData.localize(theme, theme.typography.englishLike).textTheme,
  ),
  shape: FcShape.material,
  motion: FcMotion.material(reduced: reduceMotion),
);

/// What our components need on iOS.
FcThemeData fcAppleThemeData({
  required Brightness brightness,
  bool glass = false,
  bool highContrast = false,
  bool reduceMotion = false,
  bool reduceTransparency = false,
  TextScaler textScaler = TextScaler.noScaling,
}) => FcThemeData(
  language: glass ? DesignLanguage.glass : DesignLanguage.cupertino,
  colors: FcColors.ios(brightness: brightness, highContrast: highContrast),
  // Rounded, so that the styles are the same for settings that look the same.
  type: FcType.apple(scale: (textScaler.scale(17) / 17 * 20).round() / 20),
  shape: FcShape.ios,
  motion: FcMotion.ios(reduced: reduceMotion),
  solidGlass: reduceTransparency,
);

/// The theme of the few widgets of `cupertino_ui` we use directly.
CupertinoThemeData fcCupertinoTheme(FcThemeData fc) => CupertinoThemeData(
  brightness: fc.colors.brightness,
  primaryColor: fc.colors.accent,
  primaryContrastingColor: fc.colors.onAccent,
  scaffoldBackgroundColor: fc.colors.page,
  textTheme: CupertinoTextThemeData(
    primaryColor: fc.colors.accent,
    textStyle: fc.type.body.copyWith(color: fc.colors.text),
  ),
);

/// The type scale of Material with the letters closer together: next to the apps
/// that come with Android 16, lines with the spacing of the baseline scale look
/// stretched.
Typography _calm(Typography typography) {
  final theme = typography.englishLike;
  TextStyle? set(TextStyle? style, double spacing) =>
      style?.copyWith(letterSpacing: spacing);
  return typography.copyWith(
    englishLike: theme.copyWith(
      displaySmall: set(theme.displaySmall, -0.4),
      displaySmallEmphasized: set(theme.displaySmallEmphasized, -0.4),
      headlineMedium: set(theme.headlineMedium, -0.2),
      headlineMediumEmphasized: set(theme.headlineMediumEmphasized, -0.2),
      headlineSmall: set(theme.headlineSmall, -0.1),
      headlineSmallEmphasized: set(theme.headlineSmallEmphasized, -0.1),
      titleLarge: set(theme.titleLarge, 0),
      titleLargeEmphasized: set(theme.titleLargeEmphasized, 0),
      titleMedium: set(theme.titleMedium, 0),
      titleMediumEmphasized: set(theme.titleMediumEmphasized, 0),
      titleSmall: set(theme.titleSmall, 0),
      titleSmallEmphasized: set(theme.titleSmallEmphasized, 0),
      bodyLarge: set(theme.bodyLarge, 0),
      bodyLargeEmphasized: set(theme.bodyLargeEmphasized, 0),
      bodyMedium: set(theme.bodyMedium, 0.1),
      bodyMediumEmphasized: set(theme.bodyMediumEmphasized, 0.1),
      bodySmall: set(theme.bodySmall, 0.15),
      bodySmallEmphasized: set(theme.bodySmallEmphasized, 0.15),
      labelLarge: set(theme.labelLarge, 0),
      labelLargeEmphasized: set(theme.labelLargeEmphasized, 0),
      labelMedium: set(theme.labelMedium, 0.15),
      labelMediumEmphasized: set(theme.labelMediumEmphasized, 0.15),
      labelSmall: set(theme.labelSmall, 0.2),
      labelSmallEmphasized: set(theme.labelSmallEmphasized, 0.2),
    ),
  );
}

/// Material 3 Expressive for the widgets of `material_ui`.
ThemeData fcMaterialTheme(ColorScheme scheme) {
  const expressive = StyleVariant.material3Expressive;
  const shape = FcShape.material;
  RoundedRectangleBorder rounded(double radius) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));

  return ThemeData(
    colorScheme: scheme,
    platform: TargetPlatform.android,
    typography: _calm(
      Typography.material2025(
        platform: TargetPlatform.android,
        colorScheme: scheme,
      ),
    ),
    scaffoldBackgroundColor: scheme.surface,
    filledButtonTheme: const FilledButtonThemeData(variant: expressive),
    outlinedButtonTheme: const OutlinedButtonThemeData(variant: expressive),
    elevatedButtonTheme: const ElevatedButtonThemeData(variant: expressive),
    textButtonTheme: const TextButtonThemeData(
      variant: expressive,
      // Without a ground also while it can do nothing.
      style: ButtonStyle(
        backgroundColor: WidgetStatePropertyAll(Color(0x00000000)),
      ),
    ),
    iconButtonTheme: const IconButtonThemeData(variant: expressive),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      variant: expressive,
    ),
    // The 2024 look of sliders and progress bars is still behind this flag.
    // ignore: deprecated_member_use
    sliderTheme: const SliderThemeData(year2023: false),
    // ignore: deprecated_member_use
    progressIndicatorTheme: const ProgressIndicatorThemeData(year2023: false),
    appBarTheme: AppBarThemeData(
      backgroundColor: scheme.surface,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: FcSpace.x1,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.secondaryContainer,
      minWidth: 96,
      minExtendedWidth: 220,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      showDragHandle: true,
      dragHandleSize: const Size(32, 4),
      constraints: const BoxConstraints(maxWidth: FcSpace.form),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(shape.sheet)),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerHigh,
      shape: rounded(shape.card),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLow),
        elevation: const WidgetStatePropertyAll(3),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(FcSpace.x1)),
        shape: WidgetStatePropertyAll(rounded(shape.card)),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(112, 48)),
        shape: WidgetStatePropertyAll(rounded(shape.well)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: rounded(shape.sheet),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    // The page transition is left alone: the default follows the back gesture.
  );
}
