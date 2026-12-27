import 'package:flutter/widgets.dart';

import '../foundation/theme.dart';
import 'choice_apple.dart';
import 'choice_material.dart';
import 'haptics.dart';

/// Two to five short, exclusive choices next to each other. More, or longer ones,
/// belong into a list of `FcCheckRow.single`.
///
/// The options stand below each other when one of them does not fit, for example
/// with large text.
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

  bool _stacks(BuildContext context, double width) {
    final fc = context.fc;
    final style = fc.isApple ? fc.type.footnote : fc.type.button;
    final room = width / options.length - (fc.isApple ? 16 : 24);
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    try {
      return options.values.any((text) {
        painter
          ..text = TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style
                .merge(style)
                .copyWith(fontWeight: FontWeight.w600),
          )
          ..layout();
        return painter.width > room;
      });
    } finally {
      painter.dispose();
    }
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
          final stacked = _stacks(context, constraints.maxWidth);
          return context.fc.isApple
              ? AppleSegments(
                  texts: texts,
                  selected: selected,
                  onChoose: choose,
                  stacked: stacked,
                )
              : ConnectedButtons(
                  texts: texts,
                  selected: selected,
                  onChoose: choose,
                  stacked: stacked,
                );
        },
      ),
    );
  }
}
