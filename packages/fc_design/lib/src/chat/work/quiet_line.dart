import 'package:flutter/widgets.dart';

import '../../app/strings.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import 'foldable.dart';

/// The one line that something long folds into.
class QuietLine extends StatelessWidget {
  const QuietLine({
    required this.label,
    required this.open,
    required this.onTap,
    this.time,
    this.failed = false,
    super.key,
  });

  final String label;

  /// A counting time after the label.
  final Widget Function(TextStyle style)? time;

  final bool open;
  final VoidCallback onTap;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.type.callout.copyWith(color: colors.textSecondary);
    // Outside of the semantics: what is announced is as wide as what can be tapped.
    return Align(
      alignment: AlignmentDirectional.centerStart,
      heightFactor: 1,
      child: MergeSemantics(
        child: Semantics(
          container: true,
          button: true,
          expanded: open,
          onTap: onTap,
          onTapHint: open ? context.strings.collapse : context.strings.expand,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: context.fc.target),
            child: TappableSurface(
              color: colors.page.withValues(alpha: 0),
              radius: FcSpace.x2,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (failed) ...[
                      FcIconView(
                        FcIcon.failed,
                        size: symbolSize(context, 18),
                        color: colors.tone(FcTone.danger).ink,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Flexible(child: WholeWords(label, style: style)),
                    ?time?.call(style),
                    const SizedBox(width: 2),
                    FoldArrow(open: open),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
