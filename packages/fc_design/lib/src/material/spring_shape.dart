import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'states.dart';

/// Gives a button of `material_ui` corners that move on a spring when it is
/// pressed.
///
/// The library has the right corners for each state but moves between them on a
/// fixed curve, so they never overshoot. This owns the shape and turns that
/// animation off. Meant for the main action of a screen.
class SpringShape extends StatelessWidget {
  const SpringShape({
    required this.builder,
    this.size = ButtonSizeVariant.small,
    this.square = false,
    this.selected,
    super.key,
  });

  /// Must give the button both the controller and the style.
  final Widget Function(
    BuildContext context,
    WidgetStatesController states,
    ButtonStyle style,
  )
  builder;

  final ButtonSizeVariant size;

  /// Whether the button rests as a rounded square instead of a capsule.
  final bool square;

  /// For toggles: a selected one swaps round and square.
  final bool? selected;

  static double heightOf(ButtonSizeVariant size) => switch (size) {
    ButtonSizeVariant.xSmall => 32,
    ButtonSizeVariant.small => 40,
    ButtonSizeVariant.medium => 56,
    ButtonSizeVariant.large => 96,
    ButtonSizeVariant.xLarge => 136,
  };

  static double squareRadius(ButtonSizeVariant size) => switch (size) {
    ButtonSizeVariant.xSmall || ButtonSizeVariant.small => 12,
    ButtonSizeVariant.medium => 16,
    ButtonSizeVariant.large || ButtonSizeVariant.xLarge => 28,
  };

  static double pressedRadius(ButtonSizeVariant size) => switch (size) {
    ButtonSizeVariant.xSmall || ButtonSizeVariant.small => 8,
    ButtonSizeVariant.medium => 12,
    ButtonSizeVariant.large || ButtonSizeVariant.xLarge => 16,
  };

  @override
  Widget build(BuildContext context) => StatesBuilder<bool>(
    select: (states) => states.contains(WidgetState.pressed),
    builder: (context, states, pressed) {
      final full = MediaQuery.textScalerOf(context).scale(heightOf(size)) / 2;
      final isSquare = (selected ?? false) ? !square : square;
      return SpringBuilder(
        value: pressed
            ? pressedRadius(size)
            : (isSquare ? squareRadius(size) : full),
        visibleDelta: 0.2,
        builder: (context, radius, _) => builder(
          context,
          states,
          ButtonStyle(
            sizeVariant: size,
            animationDuration: Duration.zero,
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(radius < 0 ? 0 : radius),
              ),
            ),
          ),
        ),
      );
    },
  );
}
