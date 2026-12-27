import 'package:flutter/widgets.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

import '../../foundation/theme.dart';
import '../strings.dart';

/// Draws TeX. The only file that knows the package that does it.
///
/// A formula with a mistake shows its source, as code, in place of a red message.
class MarkdownFormula extends StatelessWidget {
  const MarkdownFormula(
    this.source, {
    required this.style,
    this.display = false,
    this.open = false,
    super.key,
  });

  final String source;
  final TextStyle style;

  /// On its own line, centered, with large operators.
  final bool display;

  /// More of it may arrive.
  final bool open;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Math.tex(
      source,
      displayMode: display,
      overflow: MathOverflow.scroll,
      textStyle: style,
      parseOptions: ParseOptions(streaming: open),
      onError: (context, _) => Text(
        source,
        style: style.merge(context.type.code),
        semanticsLabel: '${context.chatStrings.formula}: $source',
      ),
    ),
  );
}

/// A formula inside of a line.
InlineSpan formulaSpan(String source, TextStyle style) => WidgetSpan(
  alignment: PlaceholderAlignment.baseline,
  baseline: TextBaseline.alphabetic,
  // The paragraph scales what is inside of it, and the formula itself.
  child: MediaQuery.withNoTextScaling(
    child: MarkdownFormula(source, style: style),
  ),
);
