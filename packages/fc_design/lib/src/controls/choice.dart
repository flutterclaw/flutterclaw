import 'package:flutter/widgets.dart';

import '../foundation/text_width.dart';
import '../foundation/theme.dart';
import 'choice_apple.dart';
import 'choice_material.dart';
import 'haptics.dart';

/// Two to five short, exclusive choices next to each other. More, or longer ones,
/// belong into a list of `FcCheckRow.single`.
///
/// All options are equally wide if their words allow it. Otherwise long words get more
/// room than short ones, and when that is not enough, for example with large text, the
/// options stand below each other.
class FcChoice<T> extends StatelessWidget {
  const FcChoice({
    required this.options,
    required this.value,
    required this.onChanged,
    this.label,
    super.key,
  }) : assert(options.length > 1 && options.length <= 5, '2 to 5 options');

  /// The values with their words, in the order they are shown.
  final Map<T, String> options;

  final T value;

  /// Null disables the control. Not called for the value that is already set.
  final ValueChanged<T>? onChanged;

  /// What is being chosen, for screen readers.
  final String? label;

  /// How much of [width] each option gets. Null if they need more than that.
  List<double>? _shares(BuildContext context, double width) {
    final fc = context.fc;
    final style = (fc.isApple ? fc.type.footnote : fc.type.button).copyWith(
      fontWeight: FontWeight.w600,
    );
    final count = options.length;
    // What the platforms draw around and between the options.
    final room = width - 2.0 * (count - 1);
    final needed = [
      for (final text in options.values)
        widthOfText(context, text, style) + (fc.isApple ? 16 : 24),
    ];
    if (needed.every((one) => one <= room / count)) {
      return List.filled(count, 1 / count);
    }
    final spare = room - needed.reduce((sum, one) => sum + one);
    return spare < 0
        ? null
        : [for (final one in needed) (one + spare / count) / room];
  }

  @override
  Widget build(BuildContext context) {
    final values = options.keys.toList();
    final texts = options.values.toList();
    final selected = values.indexOf(value);
    final onChanged = this.onChanged;
    final choose = onChanged == null
        ? null
        : (int index) {
            if (index == selected) return;
            FcHaptics.selection();
            onChanged(values[index]);
          };
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final shares = _shares(context, constraints.maxWidth);
          return context.fc.isApple
              ? AppleSegments(
                  texts: texts,
                  selected: selected,
                  onChoose: choose,
                  shares: shares,
                )
              : ConnectedButtons(
                  texts: texts,
                  selected: selected,
                  onChoose: choose,
                  shares: shares,
                );
        },
      ),
    );
  }
}
