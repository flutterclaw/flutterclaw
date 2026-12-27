import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../schedule_words.dart';

/// The seven days of the week as round buttons in one row, as in the clocks of
/// both platforms. A chosen day is filled and bold, another one is a ring.
class DayButtons extends StatelessWidget {
  const DayButtons({
    required this.label,
    required this.chosen,
    required this.onChanged,
    this.title,
    super.key,
  });

  /// Above the days, where the rows before do not say what they are for.
  final String? title;

  /// What the days are for, for screen readers.
  final String label;

  /// 1 is Monday.
  final Set<int> chosen;
  final ValueChanged<Set<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcRowSurface(
      // Narrow at the sides: seven targets have to fit a small phone.
      padding: const EdgeInsets.symmetric(
        horizontal: FcSpace.x2,
        vertical: FcSpace.x2,
      ),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: label,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title case final title?)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FcSpace.x2,
                  vertical: FcSpace.x1,
                ),
                child: ExcludeSemantics(
                  child: Text(title, style: context.type.body),
                ),
              ),
            Center(
              heightFactor: 1,
              child: ConstrainedBox(
                // Not scattered over a wide window.
                constraints: const BoxConstraints(
                  maxWidth: 7 * FcSpace.x12 * 1.25,
                ),
                child: Row(
                  children: [
                    for (final day in words.week)
                      Expanded(
                        child: _DayButton(
                          letter: words.weekdayLetter(day),
                          name: words.weekdayName(day),
                          isChosen: chosen.contains(day),
                          onTap: () {
                            FcHaptics.toggled();
                            onChanged(
                              chosen.contains(day)
                                  ? chosen.difference({day})
                                  : chosen.union({day}),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayButton extends StatelessWidget {
  const _DayButton({
    required this.letter,
    required this.name,
    required this.isChosen,
    required this.onTap,
  });

  final String letter;
  final String name;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      container: true,
      button: true,
      selected: isChosen,
      label: name,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        // The whole cell takes the tap, not only the circle.
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: SizedBox(
          height: FcSpace.x12,
          child: Center(
            child: SizedBox.square(
              dimension: FcSpace.x8 + FcSpace.x2,
              child: TappableSurface(
                color: isChosen ? colors.accent : const Color(0x00000000),
                radius: FcSpace.x5,
                side: isChosen
                    ? BorderSide.none
                    : BorderSide(color: colors.textSecondary),
                onTap: onTap,
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      letter,
                      style: context.type.callout.copyWith(
                        color: isChosen ? colors.onAccent : colors.text,
                        fontWeight: isChosen ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
