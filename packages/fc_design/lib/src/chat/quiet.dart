import 'package:flutter/widgets.dart';

import '../foundation/colors.dart';
import '../foundation/large_text.dart';
import '../foundation/palette.dart';
import '../foundation/theme.dart';

export '../foundation/large_text.dart' show symbolSize;

/// Colors for controls that stand next to text and must not compete with it.
HueColors quietTint(FcColors colors) => HueColors(
  solid: colors.textSecondary,
  onSolid: colors.page,
  container: colors.fill,
  onContainer: colors.text,
  orb: [colors.textSecondary],
);

/// The size of an arrow behind a line of text. On iOS it is a hint and no button,
/// as light as those at the end of rows.
double arrowSize(BuildContext context, {double material = 18}) =>
    symbolSize(context, context.fc.isApple ? 14 : material);

/// Lines the words of a small button without a ground up with the text above it.
class FlushText extends StatelessWidget {
  const FlushText({required this.child, this.atEnd = false, super.key});

  final Widget child;

  /// For text that ends where a bubble ends.
  final bool atEnd;

  @override
  Widget build(BuildContext context) {
    final padding = context.fc.isApple ? 8.0 : 12.0;
    final isLeft = atEnd == (Directionality.of(context) == TextDirection.rtl);
    return Transform.translate(
      offset: Offset(isLeft ? -padding : padding, 0),
      child: child,
    );
  }
}
