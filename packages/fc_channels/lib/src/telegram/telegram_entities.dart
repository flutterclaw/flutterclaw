import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../shared/rich_text.dart';

const _linkSchemes = {'http', 'https', 'mailto', 'tg'};

/// Writes out the address behind links that Telegram would not open. Call it
/// before splitting, because the text grows.
RichText spellOutLinks(RichText content) =>
    content.withAddresses(where: (url) => !_opens(url));

bool _opens(String url) => _linkSchemes.contains(Uri.tryParse(url)?.scheme);

/// The `entities` of [content].
///
/// Telegram allows no formatting over or inside code, so other styles are cut
/// around it. A quote stays whole.
List<JsonMap> telegramEntities(RichText content) {
  final code = [
    for (final span in content.spans)
      if (span.style == TextStyleKind.code || span.style == TextStyleKind.pre)
        span,
  ]..sort((a, b) => a.start - b.start);

  List<StyleSpan> around(StyleSpan span) {
    final pieces = <StyleSpan>[];
    var start = span.start;
    for (final hole in code) {
      if (hole.end <= start || hole.start >= span.end) continue;
      if (hole.start > start) pieces.add(span.moved(start, hole.start));
      start = max(start, hole.end);
    }
    if (start < span.end) pieces.add(span.moved(start, span.end));
    return pieces;
  }

  final spans = [
    for (final span in content.spans)
      if (span.style
          case TextStyleKind.code || TextStyleKind.pre || TextStyleKind.quote)
        span
      else
        ...around(span),
  ];
  return [
    for (final span in spans)
      // Telegram refuses entities that hold only whitespace.
      if (content.text.substring(span.start, span.end).trim().isNotEmpty)
        {
          'type': switch (span.style) {
            TextStyleKind.bold => 'bold',
            TextStyleKind.italic => 'italic',
            TextStyleKind.strikethrough => 'strikethrough',
            TextStyleKind.spoiler => 'spoiler',
            TextStyleKind.code => 'code',
            TextStyleKind.pre => 'pre',
            TextStyleKind.link => 'text_link',
            TextStyleKind.quote => 'blockquote',
          },
          'offset': span.start,
          'length': span.length,
          if (span.style == TextStyleKind.link) 'url': span.detail,
          if (span.style == TextStyleKind.pre && span.detail != null)
            'language': span.detail,
        },
  ];
}
