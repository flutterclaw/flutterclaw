import 'rich_text.dart';

const _inline = {
  TextStyleKind.bold,
  TextStyleKind.italic,
  TextStyleKind.strikethrough,
  TextStyleKind.spoiler,
  TextStyleKind.code,
  TextStyleKind.link,
};

/// Cuts [content] into parts of at most [limit] UTF-16 code units, each with at
/// most [maxSpans] styled ranges.
///
/// Parts end between paragraphs where possible, then between lines, then between
/// words. A styled word or link is kept whole, and so is a code block that fits;
/// a longer one is cut between lines and stays a code block on both sides. A
/// character is never cut in two.
List<RichText> splitRichText(
  RichText content, {
  required int limit,
  int maxSpans = 100,
}) {
  final parts = <RichText>[];
  final text = content.text;
  var start = 0;
  while (start < text.length) {
    var end = start + limit;
    final inWindow = [
      for (final span in content.spans)
        if (span.end > start && span.start < end) span,
    ];
    if (inWindow.length > maxSpans && inWindow[maxSpans].start > start) {
      end = inWindow[maxSpans].start;
    }
    var next = text.length;
    var stop = text.length;
    if (end < text.length) {
      (stop, next) = _cut(text, inWindow, start, end);
    }
    final part = content.slice(start, stop).trimmed();
    if (!part.isEmpty) parts.add(part);
    start = next;
  }
  return parts;
}

/// Where the part that begins at [start] stops and where the next one begins.
(int, int) _cut(String text, List<StyleSpan> spans, int start, int end) {
  bool breaks(int at, {required bool blocks}) => spans.any(
    (span) =>
        span.start < at &&
        at < span.end &&
        (blocks || _inline.contains(span.style)),
  );

  int? last(bool Function(int at) accepts, {required int atLeast}) {
    for (var at = end; at > start + atLeast; at--) {
      if (accepts(at)) return at;
    }
    return null;
  }

  bool newline(int at) => text[at] == '\n';
  bool space(int at) => text[at] == ' ' || text[at] == '\t' || newline(at);

  final window = end - start;
  final at =
      last(
        (i) =>
            newline(i) &&
            i + 1 < text.length &&
            newline(i + 1) &&
            !breaks(i, blocks: true),
        atLeast: window ~/ 2,
      ) ??
      last(
        (i) => newline(i) && !breaks(i, blocks: true),
        atLeast: window ~/ 4,
      ) ??
      last(
        (i) => newline(i) && !breaks(i, blocks: false),
        atLeast: window ~/ 4,
      ) ??
      last(
        (i) => space(i) && !breaks(i, blocks: false),
        atLeast: window ~/ 4,
      ) ??
      last(space, atLeast: 0);
  if (at != null) return (at, at + 1);
  final hard = characterBoundary(text, start, end);
  return (hard, hard);
}

/// The last place after [start] and up to [end] that does not split a surrogate pair or an emoji
/// made of several code points.
int characterBoundary(String text, int start, int end) {
  bool splits(int at) {
    final before = text.codeUnitAt(at - 1);
    final after = text.codeUnitAt(at);
    final highSurrogate = before >= 0xd800 && before <= 0xdbff;
    final joiner = before == 0x200d || after == 0x200d;
    final variation = after >= 0xfe00 && after <= 0xfe0f;
    // Skin tones U+1F3FB to U+1F3FF, as their surrogate pair.
    final tone =
        after == 0xd83c &&
        at + 1 < text.length &&
        text.codeUnitAt(at + 1) >= 0xdffb &&
        text.codeUnitAt(at + 1) <= 0xdfff;
    return highSurrogate || joiner || variation || tone;
  }

  for (var at = end; at > start && at > end - 32; at--) {
    if (!splits(at)) return at;
  }
  final isPair = text.codeUnitAt(end - 1) >= 0xd800;
  return isPair && end - 1 > start ? end - 1 : end;
}
