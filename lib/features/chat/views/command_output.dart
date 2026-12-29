import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// What a command answered. A long output is folded, and what is said before and
/// after it stays in sight.
class CommandOutput extends StatelessWidget {
  const CommandOutput(this.text, {required this.id, super.key});

  final String text;

  /// Remembers in the conversation whether all of it is shown.
  final String id;

  /// A remark, one block that takes nearly everything, and a remark.
  static final RegExp _parts = RegExp(
    r'^(?:([^\n]*)\n)?(`{4,})\n([\s\S]*)\n\2(?:\n([\s\S]*))?$',
  );

  @override
  Widget build(BuildContext context) {
    final parts = _parts.firstMatch(text);
    if (parts == null) return FcCard(child: FcMarkdown(text: text));
    return FcCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FcSpace.x2,
        children: [
          if (parts[1] case final before? when before.isNotEmpty)
            FcMarkdown(text: before),
          FcOutput(text: parts[3]!, id: id),
          if (parts[4] case final after? when after.isNotEmpty)
            FcMarkdown(text: after),
        ],
      ),
    );
  }
}
