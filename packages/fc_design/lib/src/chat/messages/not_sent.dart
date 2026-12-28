import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';

/// Why a message has not arrived, and what can be done. The buttons go below the
/// words together when there is no room.
class NotSent extends StatelessWidget {
  const NotSent({
    required this.icon,
    required this.text,
    required this.actions,
    this.reason,
    this.failed = false,
    super.key,
  });

  final FcIcon icon;
  final String text;
  final String? reason;
  final List<(String, VoidCallback)> actions;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ink = failed ? colors.tone(FcTone.danger).ink : colors.textSecondary;
    final style = context.type.footnote.copyWith(color: ink);
    final buttons = FlushText(
      atEnd: true,
      child: Wrap(
        alignment: WrapAlignment.end,
        children: [
          for (final (label, onPressed) in actions)
            FcButton(
              label: label,
              kind: FcButtonKind.plain,
              size: FcButtonSize.small,
              tint: AgentTint.of(context),
              onPressed: onPressed,
            ),
        ],
      ),
    );
    final says = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: FcSpace.x1,
            children: [
              FcIconView(
                icon,
                size: MediaQuery.textScalerOf(context).scale(15),
                color: ink,
              ),
              Flexible(child: WholeWords(text, style: style)),
            ],
          ),
        ),
        if (reason == null) buttons,
      ],
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: switch (reason) {
        null => says,
        final reason => Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            says,
            WholeWords(
              reason,
              textAlign: TextAlign.end,
              style: style.copyWith(color: colors.text),
            ),
            buttons,
          ],
        ),
      },
    );
  }
}
