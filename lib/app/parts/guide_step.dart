import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';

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
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(margin, FcSpace.x6, margin, 0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: FcSpace.form),
              child: MergeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (number case final number?) ...[
                      _Number(number),
                      const SizedBox(width: FcSpace.x3),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              title,
                              style: type.headline.copyWith(color: colors.text),
                            ),
                          ),
                          if (text case final text?) ...[
                            const SizedBox(height: FcSpace.x1),
                            Text(
                              text,
                              style: type.callout.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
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
          child: Text(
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
