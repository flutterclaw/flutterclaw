import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// The title of a page of the first start. Somebody who needs large text can read
/// a smaller one just as well, and sees more than the title then.
TextStyle heroOf(BuildContext context) {
  final type = context.type;
  final isLarge = MediaQuery.textScalerOf(context).scale(1) > 1.5;
  return (isLarge ? type.title : type.hero).copyWith(
    color: context.colors.text,
  );
}

/// A large text whose lines are about equally long, so that no word stands alone
/// in the last one.
class BalancedText extends StatelessWidget {
  const BalancedText(this.text, {required this.style, super.key});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Center(
      child: SizedBox(
        width: _width(context, constraints.maxWidth),
        child: Text(text, textAlign: TextAlign.center, style: style),
      ),
    ),
  );

  /// The narrowest width with as few lines as the whole one.
  double _width(BuildContext context, double most) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textAlign: TextAlign.center,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );
    int linesAt(double width) =>
        (painter..layout(maxWidth: width)).computeLineMetrics().length;
    final lines = linesAt(most);
    var low = most / 2;
    var high = most;
    if (lines > 1) {
      // Below the longest word, a word would be broken.
      low = low < painter.minIntrinsicWidth ? painter.minIntrinsicWidth : low;
      while (high - low > _precision) {
        final middle = (low + high) / 2;
        linesAt(middle) > lines ? low = middle : high = middle;
      }
    }
    painter.dispose();
    return high;
  }

  static const double _precision = 4;
}
