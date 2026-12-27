import 'package:flutter/widgets.dart';

part 'palette.g.dart';

typedef _Set<T> = ({T light, T dark, T lightStrong, T darkStrong});

T _pick<T>(_Set<T> set, Brightness brightness, bool highContrast) =>
    switch ((brightness, highContrast)) {
      (Brightness.light, false) => set.light,
      (Brightness.dark, false) => set.dark,
      (Brightness.light, true) => set.lightStrong,
      (Brightness.dark, true) => set.darkStrong,
    };

/// The color of an agent. The user picks one; new agents get the next unused.
///
/// The names are stored in the configuration and must not change.
enum AgentHue {
  /// Violet-blue, also the accent of the app outside of a chat.
  wing,
  coral,
  tangerine,
  lime,
  leaf,
  lagoon,
  sky,
  cobalt,
  orchid,
  graphite;

  /// The hue stored as [name], or one that only depends on [seed] if the name is
  /// unknown. Gives agents of other machines a color that stays the same.
  static AgentHue parse(String? name, {required String seed}) =>
      values.asNameMap()[name] ?? forSeed(seed);

  /// Always the same hue for the same [seed], also after a restart.
  static AgentHue forSeed(String seed) {
    // FNV-1a. String.hashCode may differ between runs and platforms.
    var hash = 0x811C9DC5;
    for (final unit in seed.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
    }
    // Graphite looks like "disabled", so it is only used when chosen.
    return values[hash % (values.length - 1)];
  }

  /// The colors of this hue for [brightness].
  HueColors colors(Brightness brightness, {bool highContrast = false}) =>
      _pick(_hues[this]!, brightness, highContrast);
}

/// One hue prepared for one brightness. The contrast of every pair is checked
/// when the values are generated.
@immutable
final class HueColors {
  const HueColors({
    required this.solid,
    required this.onSolid,
    required this.container,
    required this.onContainer,
    required this.orb,
  });

  /// For filled controls, and for text and symbols on a surface: 4.5:1 or more.
  final Color solid;

  /// Content on [solid].
  final Color onSolid;

  /// Background of what the user wrote.
  final Color container;

  /// Text on [container]: 7:1 or more.
  final Color onContainer;

  /// The three colors of the orb, from the light to the shadow side.
  final List<Color> orb;

  static HueColors lerp(HueColors a, HueColors b, double t) => HueColors(
    solid: Color.lerp(a.solid, b.solid, t)!,
    onSolid: Color.lerp(a.onSolid, b.onSolid, t)!,
    container: Color.lerp(a.container, b.container, t)!,
    onContainer: Color.lerp(a.onContainer, b.onContainer, t)!,
    orb: [
      for (var i = 0; i < a.orb.length; i++) Color.lerp(a.orb[i], b.orb[i], t)!,
    ],
  );
}

/// What a color says. Always paired with a word or a symbol.
enum FcTone {
  /// Something waits for an answer of the user. Nothing else is amber.
  needsYou,

  /// It failed and needs action, or it cannot be undone.
  danger,

  /// Connected, finished.
  success,

  /// Worth knowing.
  info,

  /// No judgement: paused, off, unknown.
  neutral;

  /// The colors of this tone for [brightness].
  ToneColors colors(Brightness brightness, {bool highContrast = false}) =>
      _pick(_tones[this]!, brightness, highContrast);
}

/// One tone prepared for one brightness.
@immutable
final class ToneColors {
  const ToneColors({
    required this.solid,
    required this.onSolid,
    required this.ink,
    required this.container,
    required this.onContainer,
  });

  /// Fill of badges and of the one button that matters.
  final Color solid;

  /// Content on [solid].
  final Color onSolid;

  /// Text and symbols on a surface: 4.5:1 or more.
  final Color ink;

  /// Background of cards and strips with this tone.
  final Color container;

  /// Text on [container]: 7:1 or more.
  final Color onContainer;
}
