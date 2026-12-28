import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// Stands above cards that are not rows. On iOS it looks like the header of a
/// group of rows, because both follow each other on the same page.
class GroupHeading extends StatelessWidget {
  const GroupHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final type = context.type;
    return Semantics(
      header: true,
      child: context.fc.isApple
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
              child: Text(
                text,
                style: type.headline.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            )
          : Text(text, style: type.heading),
    );
  }
}
