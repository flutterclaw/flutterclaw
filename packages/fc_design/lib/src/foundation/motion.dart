import 'package:flutter/widgets.dart';

/// What moves, which decides how. Position and size may overshoot; color and
/// opacity never do.
enum FcMove {
  /// A press, a corner, a small symbol.
  quick,

  /// Something that crosses a part of the screen.
  regular,

  /// Something that crosses the screen.
  large,

  /// Color and opacity.
  fade,
}

/// Springs and durations of the platform.
@immutable
final class FcMotion {
  const FcMotion._(this._springs, {required this.reduced});

  /// Springs measured from UIKit.
  const FcMotion.ios({bool reduced = false}) : this._(_ios, reduced: reduced);

  /// The expressive motion scheme of Material 3.
  const FcMotion.material({bool reduced = false})
    : this._(_material, reduced: reduced);

  static const _ios = <FcMove, SpringDescription>{
    FcMove.quick: SpringDescription(mass: 1, stiffness: 452, damping: 38),
    FcMove.regular: SpringDescription(mass: 1, stiffness: 328, damping: 36.2),
    FcMove.large: SpringDescription(mass: 1, stiffness: 246, damping: 31.4),
    FcMove.fade: SpringDescription(mass: 1, stiffness: 500, damping: 44.7),
  };

  static const _material = <FcMove, SpringDescription>{
    FcMove.quick: SpringDescription(mass: 1, stiffness: 800, damping: 33.94),
    FcMove.regular: SpringDescription(mass: 1, stiffness: 380, damping: 31.19),
    FcMove.large: SpringDescription(mass: 1, stiffness: 200, damping: 22.63),
    FcMove.fade: SpringDescription(mass: 1, stiffness: 1600, damping: 80),
  };

  final Map<FcMove, SpringDescription> _springs;

  /// The user asked for less motion, or the battery saver is on. Things then
  /// appear at their final place; only fades remain.
  final bool reduced;

  SpringDescription spring(FcMove move) => _springs[move]!;

  /// For the few animations that need a fixed time. Zero for movement when
  /// motion is [reduced].
  Duration duration(FcMove move) => switch (move) {
    FcMove.fade => const Duration(milliseconds: 150),
    _ when reduced => Duration.zero,
    FcMove.quick => const Duration(milliseconds: 200),
    FcMove.regular => const Duration(milliseconds: 300),
    FcMove.large => const Duration(milliseconds: 450),
  };

  /// For animations with a [duration].
  Curve get curve => Curves.easeOutCubic;
}
