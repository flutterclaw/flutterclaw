import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/named_button.dart';

/// A rule with the button that ends it: beside the words or, where letters are
/// large, below them.
class RuleRow extends StatelessWidget {
  const RuleRow({
    required this.title,
    required this.subtitle,
    required this.button,
    required this.isBusy,
    required this.onPressed,
    this.about,
    super.key,
  });

  final String title;
  final String subtitle;

  /// What the button is about, where several rules have the same [title].
  final String? about;

  /// What the button says.
  final String button;
  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isLarge = hasLargeText(context);
    final end = NamedButton(
      about: about ?? title,
      child: FcButton(
        label: button,
        kind: isLarge ? FcButtonKind.secondary : FcButtonKind.plain,
        size: FcButtonSize.small,
        busy: isBusy,
        onPressed: onPressed,
      ),
    );
    if (!isLarge) return FcRow(title: title, subtitle: subtitle, trailing: end);
    final FcType(:body, :callout) = context.type;
    return FcRowSurface(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: FcSpace.x1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: FcSpace.x2,
          children: [
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: FcSpace.x1,
                children: [
                  WholeWords(title, style: body),
                  WholeWords(
                    subtitle,
                    style: callout.copyWith(
                      color: context.colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            end,
          ],
        ),
      ),
    );
  }
}
