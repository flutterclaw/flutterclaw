import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'direction.dart';
import 'view.dart';

/// Words of somebody else, behind a line at their start.
class MarkdownQuote extends StatelessWidget {
  const MarkdownQuote({
    required this.text,
    required this.child,
    this.color,
    super.key,
  });

  /// Decides on which side the line stands.
  final String text;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: textDirectionOf(text, Directionality.of(context)),
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(color: color ?? context.colors.line, width: 3),
        ),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: FcSpace.x3),
        child: child,
      ),
    ),
  );
}

/// `> [!NOTE]` and its relatives.
class MarkdownNote extends StatelessWidget {
  const MarkdownNote(
    this.node, {
    required this.depth,
    required this.style,
    super.key,
  });

  final md.Element node;
  final int depth;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final type = node.attributes['class']?.split('-').last;
    final (title, icon, tone) = switch (type) {
      'tip' => (words.tip, FcIcon.star, FcTone.success),
      'important' => (words.important, FcIcon.info, FcTone.info),
      'warning' => (words.warning, FcIcon.warning, FcTone.danger),
      'caution' => (words.caution, FcIcon.warning, FcTone.danger),
      _ => (words.note, FcIcon.info, FcTone.info),
    };
    final ink = context.colors.tone(tone).ink;
    final look = context.type.callout.copyWith(
      color: ink,
      fontWeight: context.type.headline.fontWeight,
    );
    return MarkdownQuote(
      text: node.textContent,
      color: ink,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: FcSpace.x1,
        children: [
          Row(
            spacing: 6,
            children: [
              FcIconView(
                icon,
                color: ink,
                size: MediaQuery.textScalerOf(context).scale(look.fontSize!),
              ),
              Expanded(child: Text(title, style: look)),
            ],
          ),
          MarkdownNodes(node.children!.sublist(1), depth: depth, style: style),
        ],
      ),
    );
  }
}
