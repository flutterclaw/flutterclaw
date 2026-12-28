import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import 'numbered.dart';

/// One step of a guide on a grouped page: what to do, and the rows it is done
/// with.
class GuideStep extends StatelessWidget {
  const GuideStep({
    required this.title,
    this.number,
    this.text,
    this.footer,
    this.children = const [],
    super.key,
  });

  /// From 1. Null where there is only one thing to do.
  final int? number;
  final String title;
  final String? text;

  /// Below [children].
  final String? footer;

  /// Rows, as in an `FcSection`.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    final margin = FcWidth.of(context).margin;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: WholeWords(
            title,
            style: type.headline.copyWith(color: colors.text),
          ),
        ),
        if (text case final text?) ...[
          const SizedBox(height: FcSpace.x1),
          WholeWords(
            text,
            style: type.callout.copyWith(color: colors.textSecondary),
          ),
        ],
      ],
    );
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(margin, FcSpace.x6, margin, 0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: FcSpace.form),
              child: MergeSemantics(
                child: switch (number) {
                  final number? => Numbered(
                    number: _Number(number),
                    child: words,
                  ),
                  null => SizedBox(width: double.infinity, child: words),
                },
              ),
            ),
          ),
        ),
        if (children.isNotEmpty)
          FcSection(
            margin: EdgeInsets.fromLTRB(margin, FcSpace.x3, margin, 0),
            footer: footer,
            children: children,
          ),
      ],
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.number);

  final int number;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // As large as the number in it needs.
    final size = MediaQuery.textScalerOf(context).scale(FcSpace.x6);
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.accentContainer,
          shape: const CircleBorder(),
        ),
        child: Center(
          child: WholeWords(
            context.words.number(number),
            style: context.type.caption.copyWith(
              color: colors.onAccentContainer,
            ),
          ),
        ),
      ),
    );
  }
}
