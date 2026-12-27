import 'package:flutter/widgets.dart';

import '../../foundation/colors.dart';
import '../../foundation/palette.dart';
import 'ansi.dart';

/// Turns the colors that a program chose for a black terminal into colors that
/// can be read on our ground.
final class AnsiColors {
  AnsiColors(this.colors)
    : _ground = Color.alphaBlend(colors.well, colors.page);

  final FcColors colors;
  final Color _ground;
  final _cache = <int, Color>{};

  TextStyle? styleOf(AnsiStyle style) {
    if (style == AnsiStyle.plain) return null;
    var ink = style.ink == null ? null : _ink(style.ink!);
    var ground = style.ground == null ? null : _raw(style.ground!);
    if (style.inverse) {
      (ink, ground) = (ground ?? _ground, ink ?? colors.text);
    }
    if (ground != null) ink = _readable(ink ?? colors.text, ground);
    if (style.faint) ink = colors.textSecondary;
    return TextStyle(
      color: ink,
      background: ground == null ? null : (Paint()..color = ground),
      fontWeight: style.bold ? FontWeight.bold : null,
      fontStyle: style.italic ? FontStyle.italic : null,
      decoration: style.underline || style.strike
          ? TextDecoration.combine([
              if (style.underline) TextDecoration.underline,
              if (style.strike) TextDecoration.lineThrough,
            ])
          : null,
    );
  }

  Color _ink(int index) => _cache[index] ??= _readable(_raw(index), _ground);

  Color _raw(int index) => switch (index) {
    > 255 => Color(index),
    0 || 7 || 15 => colors.text,
    8 => colors.textSecondary,
    1 || 9 => colors.tone(FcTone.danger).ink,
    2 || 10 => colors.tone(FcTone.success).ink,
    3 || 11 => colors.hue(AgentHue.tangerine).solid,
    4 || 12 => colors.hue(AgentHue.cobalt).solid,
    5 || 13 => colors.hue(AgentHue.orchid).solid,
    6 || 14 => colors.hue(AgentHue.lagoon).solid,
    // Shades of gray at the end, before them a cube with six steps per color.
    >= 232 => _gray(8 + (index - 232) * 10),
    _ => Color.fromARGB(
      255,
      _step((index - 16) ~/ 36),
      _step((index - 16) ~/ 6 % 6),
      _step((index - 16) % 6),
    ),
  };

  static Color _gray(int value) => Color.fromARGB(255, value, value, value);

  static int _step(int value) => value == 0 ? 0 : 55 + value * 40;

  /// [ink], moved towards black or white until it has 4.5:1 on [ground].
  static Color _readable(Color ink, Color ground) {
    final light = ground.computeLuminance();
    final end = light > 0.18
        ? const Color(0xFF000000)
        : const Color(0xFFFFFFFF);
    for (var t = 0.0; t < 1; t += 0.1) {
      final color = Color.lerp(ink, end, t)!;
      final other = color.computeLuminance();
      final (low, high) = other < light ? (other, light) : (light, other);
      if ((high + 0.05) / (low + 0.05) >= 4.5) return color;
    }
    return end;
  }
}
