import 'package:flutter/widgets.dart';

import '../foundation/large_text.dart';
import '../foundation/whole_words.dart';

/// The words of a button: two lines rather than half a word, more in large text.
class ButtonLabel extends StatelessWidget {
  const ButtonLabel(this.text, {this.style, super.key});

  final String text;
  final TextStyle? style;

  /// Wider than any screen. Without an end to its room, centered text is laid out
  /// once more at its own width, which is rounded: "साफ़ करें" then took two lines.
  static const _room = BoxConstraints(maxWidth: 10000);

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: _room,
    child: WholeWords(
      text,
      style: style,
      textAlign: TextAlign.center,
      maxLines: linesFor(context, 2),
    ),
  );
}
