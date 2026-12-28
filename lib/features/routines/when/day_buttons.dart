import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';
import '../schedule_words.dart';
import 'round_button.dart';

/// The seven days of the week as round buttons in one row, as in the clocks of
/// both platforms.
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
                  child: WholeWords(title, style: context.type.body),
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
                        child: RoundButton(
                          label: words.weekdayLetter(day),
                          name: words.begin(words.weekdayName(day)),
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
