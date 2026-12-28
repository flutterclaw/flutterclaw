import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import 'matching.dart';

/// Something that was found, with the words marked where they are.
class HitRow extends StatelessWidget {
  const HitRow({
    required this.words,
    required this.leading,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.meta,
    this.selected = false,
    super.key,
  });

  final SearchWords words;
  final Widget leading;
  final String title;
  final String? subtitle;

  /// Short, at the end of the first line: a time.
  final String? meta;
  final bool selected;
  final VoidCallback onTap;

  /// Icons and orbs share it, so that all texts begin at the same line.
  static const double leadingSize = 32;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final isLarge = hasLargeText(context);
    final meta = this.meta;
    final time = meta == null
        ? null
        : WholeWords(
            meta,
            style: fc.type.footnote.copyWith(color: fc.colors.textSecondary),
          );
    final mark = SizedBox.square(
      dimension: leadingSize,
      child: Center(child: leading),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: FcSpace.x2,
          children: [
            Expanded(
              child: Marked(
                title,
                words: words,
                maxLines: linesFor(context, 1),
                style: fc.type.body.copyWith(color: fc.colors.text),
              ),
            ),
            if (!isLarge) ?time,
          ],
        ),
        if (subtitle case final subtitle? when subtitle.isNotEmpty)
          Marked(
            subtitle,
            words: words,
            maxLines: linesFor(context, 2),
            style: fc.type.callout.copyWith(color: fc.colors.textSecondary),
          ),
        if (isLarge) ?time,
      ],
    );
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected ? true : null,
        onTap: onTap,
        child: FcRowSurface(
          onTap: onTap,
          selected: selected,
          separatorInset: FcSpace.x4 + leadingSize + FcSpace.x3,
          // One word can need the whole width, as in other rows.
          child: hasHugeText(context)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: FcSpace.x2,
                  children: [mark, text],
                )
              : Row(
                  spacing: FcSpace.x3,
                  children: [
                    mark,
                    Expanded(child: text),
                  ],
                ),
        ),
      ),
    );
  }
}

/// A text with the found words in the accent color and heavier.
class Marked extends StatelessWidget {
  const Marked(
    this.text, {
    required this.words,
    required this.style,
    this.maxLines,
    super.key,
  });

  final String text;
  final SearchWords words;
  final TextStyle style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final mark = TextStyle(
      color: context.colors.accent,
      fontWeight: FontWeight.w600,
    );
    final around = Directionality.of(context);
    var at = 0;
    return Text.rich(
      TextSpan(
        children: [
          for (final range in words.rangesIn(text)) ...[
            TextSpan(text: text.substring(at, range.start)),
            TextSpan(
              text: text.substring(range.start, at = range.end),
              style: mark,
            ),
          ],
          TextSpan(text: text.substring(at)),
        ],
      ),
      style: style,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      // In its own order, and at the edge where the other rows begin.
      textDirection: labelDirectionOf(text, around),
      textAlign: around == TextDirection.ltr ? TextAlign.left : TextAlign.right,
      // One sentence for screen readers, not one per span.
      semanticsLabel: text,
    );
  }
}
