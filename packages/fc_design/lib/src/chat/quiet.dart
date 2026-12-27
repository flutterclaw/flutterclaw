import 'package:flutter/widgets.dart';

import '../foundation/colors.dart';
import '../foundation/palette.dart';
import '../foundation/theme.dart';

/// Colors for controls that stand next to text and must not compete with it.
HueColors quietTint(FcColors colors) => HueColors(
  solid: colors.textSecondary,
  onSolid: colors.page,
  container: colors.fill,
  onContainer: colors.text,
  orb: [colors.textSecondary],
);

/// The size of a symbol next to text. It grows with the text, but not as much:
/// a symbol is recognized before a word can be read.
double symbolSize(BuildContext context, double size) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6).scale(size);

/// Lines the words of a small button without a ground up with the text above it.
class FlushStart extends StatelessWidget {
  const FlushStart({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final padding = context.fc.isApple ? 8.0 : 12.0;
    return Transform.translate(
      offset: Offset(
        Directionality.of(context) == TextDirection.ltr ? -padding : padding,
        0,
      ),
      child: child,
    );
  }
}
