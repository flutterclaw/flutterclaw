import 'package:flutter/widgets.dart';

import '../foundation/direction.dart';
import '../foundation/text_width.dart';

/// The title in a bar of a fixed height. One that does not fit into a line stands
/// in two lower ones: what a page is about must not end in the middle.
class BarTitleText extends StatelessWidget {
  const BarTitleText(
    this.title, {
    required this.style,
    required this.lower,
    this.textAlign,
    super.key,
  });

  final String title;
  final TextStyle style;

  /// Of the two lines.
  final TextStyle lower;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final fits = widthOfText(context, title, style) <= constraints.maxWidth;
      return NaturalText.label(
        title,
        maxLines: fits ? 1 : 2,
        style: fits ? style : lower,
        textAlign: textAlign,
      );
    },
  );
}
