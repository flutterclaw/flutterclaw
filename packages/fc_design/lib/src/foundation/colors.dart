import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoColors;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show ColorScheme;

import 'palette.dart';

/// The surfaces, texts and lines of the app. Screens use these roles and never
/// a literal color.
///
/// iOS gets the system's neutral colors with our accent as a tint only; Android
/// gets the roles of its color scheme, which may come from the wallpaper.
@immutable
final class FcColors {
  const FcColors({
    required this.brightness,
    required this.highContrast,
    required this.page,
    required this.groupedPage,
    required this.card,
    required this.raised,
    required this.well,
    required this.fill,
    required this.pressed,
    required this.line,
    required this.outline,
    required this.text,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.focus,
    required this.onAccent,
    required this.accentContainer,
    required this.onAccentContainer,
    required this.scrim,
    required this.shadow,
    this.isOnTint = false,
    this.isFromScheme = false,
  });

  /// The system colors of iOS, resolved for one appearance.
  factory FcColors.ios({
    required Brightness brightness,
    bool highContrast = false,
  }) {
    final dark = brightness == Brightness.dark;
    final accent = AgentHue.wing.colors(brightness, highContrast: highContrast);
    Color of(Color light, Color night) => dark ? night : light;
    Color system(
      Color light,
      Color night,
      Color lightStrong,
      Color nightStrong,
    ) => switch ((dark, highContrast)) {
      (false, false) => light,
      (true, false) => night,
      (false, true) => lightStrong,
      (true, true) => nightStrong,
    };

    return FcColors(
      brightness: brightness,
      highContrast: highContrast,
      page: of(const Color(0xFFFFFFFF), const Color(0xFF000000)),
      groupedPage: of(const Color(0xFFF2F2F7), const Color(0xFF000000)),
      card: of(const Color(0xFFFFFFFF), const Color(0xFF1C1C1E)),
      raised: of(const Color(0xFFFFFFFF), const Color(0xFF2C2C2E)),
      well: of(const Color(0xFFF2F2F7), const Color(0xFF1C1C1E)),
      fill: of(const Color(0x1F767680), const Color(0x3D767680)),
      pressed: of(const Color(0x14000000), const Color(0x1FFFFFFF)),
      line: highContrast
          ? of(const Color(0x8A3C3C43), const Color(0xB3545458))
          : of(const Color(0x4A3C3C43), const Color(0x99545458)),
      outline: of(const Color(0xFF8E8E93), const Color(0xFF7C7C80)),
      text: of(const Color(0xFF000000), const Color(0xFFFFFFFF)),
      // Darker than Apple's own secondary label, which has 3.4:1 on white.
      textSecondary: system(
        const Color(0xFF6C6C70),
        const Color(0xFFA1A1A7),
        const Color(0xFF515154),
        const Color(0xFFC7C7CC),
      ),
      textTertiary: system(
        const Color(0xFF8A8A8E),
        const Color(0xFF8E8E93),
        const Color(0xFF6C6C70),
        const Color(0xFFAEAEB2),
      ),
      accent: accent.solid,
      focus: accent.solid,
      onAccent: accent.onSolid,
      accentContainer: accent.container,
      onAccentContainer: accent.onContainer,
      scrim: of(const Color(0x33000000), const Color(0x7A000000)),
      shadow: CupertinoColors.black.withValues(alpha: dark ? 0.5 : 0.12),
    );
  }

  /// The roles of a Material color scheme.
  ///
  /// What lies higher is lighter: in the light, white rows on a gray page; in the
  /// dark, gray rows on a page that is nearly black.
  factory FcColors.material(ColorScheme scheme, {bool highContrast = false}) =>
      FcColors(
        brightness: scheme.brightness,
        highContrast: highContrast,
        page: scheme.surface,
        groupedPage: scheme.brightness == Brightness.dark
            ? scheme.surface
            : scheme.surfaceContainer,
        card: scheme.brightness == Brightness.dark
            ? scheme.surfaceContainer
            : scheme.surface,
        raised: scheme.surfaceContainerHigh,
        well: scheme.surfaceContainer,
        fill: scheme.surfaceContainerHighest,
        pressed: scheme.onSurface.withValues(alpha: 0.1),
        line: scheme.outlineVariant,
        outline: scheme.outline,
        text: scheme.onSurface,
        textSecondary: scheme.onSurfaceVariant,
        textTertiary: scheme.outline,
        accent: scheme.primary,
        focus: scheme.secondary,
        onAccent: scheme.onPrimary,
        accentContainer: scheme.primaryContainer,
        onAccentContainer: scheme.onPrimaryContainer,
        scrim: scheme.scrim.withValues(alpha: 0.32),
        shadow: scheme.shadow.withValues(alpha: 0.2),
        isFromScheme: true,
      );

  final Brightness brightness;
  final bool highContrast;

  /// Behind chats and other running text.
  final Color page;

  /// Behind groups of rows.
  final Color groupedPage;

  /// Rows and cards on [groupedPage].
  final Color card;

  /// What floats above content without being glass: composer, menus, toasts.
  final Color raised;

  /// Inset areas: code, a command to approve, a preview.
  final Color well;

  /// Background of quiet controls: fields, chips, gray buttons. May be
  /// translucent.
  final Color fill;

  /// Laid over a control while it is pressed.
  final Color pressed;

  /// Separators. Decorative, so it may be faint.
  final Color line;

  /// The border of a control that has no fill, 3:1 against the page.
  final Color outline;

  final Color text;

  /// Supporting text, 4.5:1 on [page] and [card].
  final Color textSecondary;

  /// Placeholders and disabled text. Never the only copy of a fact.
  final Color textTertiary;

  final Color accent;

  /// The mark around what the keys act on, 3:1 against every surface that is not
  /// filled with a strong color.
  final Color focus;
  final Color onAccent;
  final Color accentContainer;
  final Color onAccentContainer;

  /// Behind sheets and dialogs.
  final Color scrim;

  /// Of the few things that float over scrolling content.
  final Color shadow;

  /// Whether these are the roles on a light card in a color, where red words and
  /// those that can be tapped have to be darker than on white.
  final bool isOnTint;

  /// Whether these are the roles of a color scheme, whose grays have a tint that
  /// may come from the wallpaper.
  final bool isFromScheme;

  bool get isDark => brightness == Brightness.dark;

  /// The roles on something that lies above the page, such as a sheet. In the
  /// dark, what lies higher is lighter; in the light nothing changes.
  FcColors get lifted {
    if (!isDark) return this;
    final higher = Color.lerp(raised, text, 0.08)!;
    return _with(
      page: card,
      groupedPage: card,
      card: raised,
      raised: higher,
      well: raised,
      // On iOS it is translucent and lies on everything.
      fill: fill.a < 1 ? fill : higher,
    );
  }

  /// The roles on a card of Android, where [fill] has nearly the color of the card.
  /// [below] is what the card lies on.
  FcColors onCard(Color below) =>
      _with(fill: isDark ? Color.lerp(raised, text, 0.08)! : below);

  /// The ground of a card of Android that waits for an answer on a plain page. In
  /// the dark a large area in the whole color would be brown.
  Color get waiting {
    final container = tone(FcTone.needsYou).container;
    return isDark ? Color.lerp(well, container, 0.5)! : container;
  }

  /// The roles on a card with the ground [waiting].
  FcColors get onWaiting => isDark
      ? _with(
          fill: Color.lerp(waiting, tone(FcTone.needsYou).onContainer, 0.14),
        )
      : _with(
          fill: page,
          accent: Color.lerp(accent, onAccentContainer, _onTint),
          isOnTint: true,
        );

  /// How much of the way to the text of a container is enough for 4.5:1.
  static const double _onTint = 0.3;

  FcColors _with({
    Color? page,
    Color? groupedPage,
    Color? card,
    Color? raised,
    Color? well,
    Color? fill,
    Color? accent,
    bool? isOnTint,
  }) => FcColors(
    brightness: brightness,
    highContrast: highContrast,
    page: page ?? this.page,
    groupedPage: groupedPage ?? this.groupedPage,
    card: card ?? this.card,
    raised: raised ?? this.raised,
    well: well ?? this.well,
    fill: fill ?? this.fill,
    pressed: pressed,
    line: line,
    outline: outline,
    text: text,
    textSecondary: textSecondary,
    textTertiary: textTertiary,
    accent: accent ?? this.accent,
    focus: focus,
    onAccent: onAccent,
    accentContainer: accentContainer,
    onAccentContainer: onAccentContainer,
    scrim: scrim,
    shadow: shadow,
    isOnTint: isOnTint ?? this.isOnTint,
    isFromScheme: isFromScheme,
  );

  /// The colors of a meaning.
  ToneColors tone(FcTone tone) {
    final colors = _toneOf(tone);
    if (!isOnTint) return colors;
    return ToneColors(
      solid: colors.solid,
      onSolid: colors.onSolid,
      ink: Color.lerp(colors.ink, colors.onContainer, _onTint)!,
      container: colors.container,
      onContainer: colors.onContainer,
    );
  }

  ToneColors _toneOf(FcTone tone) {
    final colors = tone.colors(brightness, highContrast: highContrast);
    if (!isFromScheme) return colors;
    return switch (tone) {
      // Our own gray would be a foreign color among those of a wallpaper.
      FcTone.neutral => ToneColors(
        solid: colors.solid,
        onSolid: colors.onSolid,
        ink: textSecondary,
        container: fill,
        onContainer: text,
      ),
      // As strong as Material has it: a page with the colors of a red wallpaper is
      // as light as our own.
      FcTone.danger when !isDark && !highContrast => ToneColors(
        solid: colors.solid,
        onSolid: colors.onSolid,
        ink: colors.ink,
        container: _dangerContainer,
        onContainer: colors.onContainer,
      ),
      _ => colors,
    };
  }

  static const _dangerContainer = Color(0xFFFFDAD6);

  /// The colors of an agent.
  HueColors hue(AgentHue hue) =>
      hue.colors(brightness, highContrast: highContrast);
}
