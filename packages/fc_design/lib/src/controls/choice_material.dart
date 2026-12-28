import 'package:material_ui/material_ui.dart';

import '../foundation/theme.dart';
import '../foundation/whole_words.dart';
import '../material/motion.dart';
import '../material/states.dart';
import 'focus_mark.dart';

/// The connected button group of Material 3 Expressive, which took the place of
/// the segmented button. The chosen part is a capsule, the others have small
/// corners towards their neighbors, and all of them give way when pressed.
class ConnectedButtons extends StatelessWidget {
  const ConnectedButtons({
    required this.texts,
    required this.selected,
    required this.onChoose,
    required this.shares,
    super.key,
  });

  final List<String> texts;
  final int selected;
  final ValueChanged<int>? onChoose;

  /// Of the width, for each of [texts]. Null to put them below each other.
  final List<double>? shares;

  @override
  Widget build(BuildContext context) {
    final shares = this.shares;
    final parts = [
      for (final (index, text) in texts.indexed)
        MergeSemantics(
          child: Semantics(
            inMutuallyExclusiveGroup: true,
            selected: index == selected,
            child: _Part(
              text: text,
              first: index == 0,
              last: index == texts.length - 1,
              stacked: shares == null,
              selected: index == selected,
              onPressed: onChoose == null ? null : () => onChoose!(index),
            ),
          ),
        ),
    ];
    return shares == null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2,
            children: parts,
          )
        : Row(
            spacing: 2,
            children: [
              for (final (index, part) in parts.indexed)
                Expanded(flex: (shares[index] * 10000).round(), child: part),
            ],
          );
  }
}

class _Part extends StatelessWidget {
  const _Part({
    required this.text,
    required this.first,
    required this.last,
    required this.stacked,
    required this.selected,
    required this.onPressed,
  });

  final String text;
  final bool first;
  final bool last;
  final bool stacked;
  final bool selected;
  final VoidCallback? onPressed;

  static const double _full = 20;

  @override
  Widget build(BuildContext context) => StatesBuilder<bool>(
    select: (states) => states.contains(WidgetState.pressed),
    builder: (context, states, pressed) => SpringBuilder(
      value: pressed
          ? 4
          : selected
          ? _full
          : 8,
      visibleDelta: 0.2,
      builder: (context, radius, child) {
        final inner = Radius.circular(radius.clamp(0, 40));
        const outer = Radius.circular(_full);
        final corners = stacked
            ? BorderRadius.vertical(
                top: first ? outer : inner,
                bottom: last ? outer : inner,
              )
            : BorderRadiusDirectional.horizontal(
                start: first ? outer : inner,
                end: last ? outer : inner,
              ).resolve(Directionality.of(context));
        return FocusMark(
          // The next part is too close for a mark outside.
          gap: MaterialOutline.inside - MaterialOutline.gap,
          color: selected ? Theme.of(context).colorScheme.onPrimary : null,
          child: FilledButton(
            onPressed: onPressed,
            isSelected: selected,
            statesController: states,
            style: ButtonStyle(
              animationDuration: Duration.zero,
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
              minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
              // The default would vanish on the page of a grouped list.
              backgroundColor: selected || onPressed == null
                  ? null
                  : WidgetStatePropertyAll(context.colors.fill),
              tapTargetSize: stacked
                  ? MaterialTapTargetSize.shrinkWrap
                  : MaterialTapTargetSize.padded,
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(borderRadius: corners),
              ),
            ),
            child: child,
          ),
        );
      },
      child: WholeWords(
        text,
        textAlign: TextAlign.center,
        maxLines: stacked ? 3 : 1,
      ),
    ),
  );
}
