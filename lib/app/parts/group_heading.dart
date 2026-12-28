import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// Stands above cards that are not rows. It looks like the header of a group of
/// rows, because both follow each other on the same page.
class GroupHeading extends StatelessWidget {
  const GroupHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
        child: WholeWords(
          text,
          style: fc.isApple
              ? fc.type.headline.copyWith(color: fc.colors.textSecondary)
              : fc.type.button.copyWith(color: fc.colors.accent),
        ),
      ),
    );
  }
}
