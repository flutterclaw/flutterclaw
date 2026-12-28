import 'package:flutter/widgets.dart';

import '../../controls/tappable.dart';
import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import '../strings.dart';

/// The time between messages that are far apart: "Today 14:02".
class FcTimeMark extends StatelessWidget {
  const FcTimeMark(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: FcSpace.x1),
    child: WholeWords(
      text,
      textAlign: TextAlign.center,
      style: context.type.footnote.copyWith(
        color: context.colors.textSecondary,
      ),
    ),
  );
}

/// The line above the first unread message.
class FcUnreadMark extends StatelessWidget {
  const FcUnreadMark({this.label, super.key});

  /// Defaults to "New".
  final String? label;

  @override
  Widget build(BuildContext context) {
    final tint = AgentTint.of(context);
    final line = Expanded(
      child: ColoredBox(
        color: tint.solid.withValues(alpha: 0.35),
        child: const SizedBox(height: 1),
      ),
    );
    return Semantics(
      container: true,
      header: true,
      child: Row(
        spacing: FcSpace.x3,
        children: [
          line,
          WholeWords(
            label ?? context.chatStrings.unread,
            style: context.type.footnote.copyWith(
              color: tint.solid,
              fontWeight: context.type.headline.fontWeight,
            ),
          ),
          line,
        ],
      ),
    );
  }
}

/// The line that stays when something has been decided: "You allowed: message to
/// Ana · 14:02".
class FcReceipt extends StatelessWidget {
  const FcReceipt({
    required this.text,
    required this.icon,
    this.time,
    this.tone = FcTone.neutral,
    this.onTap,
    super.key,
  });

  final String text;
  final FcIcon icon;
  final String? time;

  /// Colors the symbol only.
  final FcTone tone;

  /// Opens what it is about.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.type.callout.copyWith(color: colors.textSecondary);
    final line = MediaQuery.textScalerOf(context)
        .scale(style.fontSize! * style.height!);
    return MergeSemantics(
      child: Semantics(
        container: true,
        button: onTap != null ? true : null,
        onTap: onTap,
        child: TappableSurface(
          color: colors.page.withValues(alpha: 0),
          radius: FcSpace.x2,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: onTap == null
                  ? 2
                  : ((context.fc.target - line) / 2).clamp(2, FcSpace.x3),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: symbolSize(context, 20),
                  height: line,
                  child: FcIconView(
                    icon,
                    size: symbolSize(context, 18),
                    color: tone == FcTone.neutral
                        ? colors.textSecondary
                        : colors.tone(tone).ink,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: NaturalText.label(
                    time == null ? text : '$text · $time',
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
