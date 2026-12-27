import 'similarity.dart';

/// Start and end of a match in the original text; the end is exclusive.
typedef Span = (int, int);

/// One way of finding text that may differ slightly from what is in the file.
final class MatchStrategy {
  const MatchStrategy(this.name, this.find, {this.isApproximate = false});

  final String name;
  final List<Span> Function(String content, String pattern) find;

  /// Matches only resemble the pattern. Good for one unique match, never for
  /// replacing all.
  final bool isApproximate;
}

/// The ladder, from precise to permissive. The first strategy that finds
/// something decides. All texts use LF line breaks.
const List<MatchStrategy> matchStrategies = [
  MatchStrategy('exact', findExact),
  MatchStrategy('line_trimmed', _lineTrimmed),
  MatchStrategy('whitespace_normalized', _whitespaceNormalized),
  MatchStrategy('indentation_flexible', _indentationFlexible),
  MatchStrategy('escape_normalized', _escapeNormalized),
  MatchStrategy('trimmed_boundary', _trimmedBoundary),
  MatchStrategy('unicode_normalized', _unicodeNormalized),
  MatchStrategy('whitespace_collapsed', _whitespaceCollapsed),
  MatchStrategy('block_anchor', _blockAnchor, isApproximate: true),
  MatchStrategy('context_aware', _contextAware, isApproximate: true),
];

List<Span> findExact(String content, String pattern) {
  final spans = <Span>[];
  for (
    var at = content.indexOf(pattern);
    at >= 0;
    at = content.indexOf(pattern, at + pattern.length)
  ) {
    spans.add((at, at + pattern.length));
  }
  return spans;
}

/// Spans of all blocks of [count] lines that [accept] takes, given the index of
/// their first line. Overlapping blocks are skipped.
List<Span> _blocks(
  List<String> lines,
  int count,
  bool Function(int first) accept,
) {
  final spans = <Span>[];
  var offset = 0;
  final starts = <int>[];
  for (final line in lines) {
    starts.add(offset);
    offset += line.length + 1;
  }
  for (var i = 0; i + count <= lines.length; i++) {
    if (!accept(i)) continue;
    final last = i + count - 1;
    if (spans.isNotEmpty && starts[i] < spans.last.$2) continue;
    spans.add((starts[i], starts[last] + lines[last].length));
  }
  return spans;
}

List<Span> _byLine(
  String content,
  String pattern,
  String Function(String line) normalize,
) {
  final lines = content.split('\n');
  final normal = [for (final line in lines) normalize(line)];
  final wanted = [for (final line in pattern.split('\n')) normalize(line)];
  return _blocks(lines, wanted.length, (first) {
    for (var k = 0; k < wanted.length; k++) {
      if (normal[first + k] != wanted[k]) return false;
    }
    return true;
  });
}

List<Span> _lineTrimmed(String content, String pattern) =>
    _byLine(content, pattern, (line) => line.trim());

List<Span> _indentationFlexible(String content, String pattern) =>
    _byLine(content, pattern, (line) => line.trimLeft());

List<Span> _trimmedBoundary(String content, String pattern) {
  final lines = content.split('\n');
  final wanted = pattern.split('\n');
  return _blocks(lines, wanted.length, (first) {
    for (var k = 0; k < wanted.length; k++) {
      final isBoundary = k == 0 || k == wanted.length - 1;
      final line = lines[first + k];
      if (isBoundary ? line.trim() != wanted[k].trim() : line != wanted[k]) {
        return false;
      }
    }
    return true;
  });
}

List<Span> _escapeNormalized(String content, String pattern) {
  final plain = pattern
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\t', '\t')
      .replaceAll(r'\r', '');
  return plain == pattern || plain.trim().isEmpty
      ? const []
      : findExact(content, plain);
}

/// A text after a replacement of characters, with the way back.
final class MappedText {
  MappedText._(
    this.text,
    this._starts,
    this._ends,
    this._isFirst,
    this._isLast,
  );

  /// Replaces every match of [pattern] by [replacement] of it.
  factory MappedText.replacing(
    String original,
    RegExp pattern,
    String Function(String match) replacement,
  ) {
    final text = StringBuffer();
    final starts = <int>[];
    final ends = <int>[];
    final isFirst = <bool>[];
    final isLast = <bool>[];
    void copy(int from, int to) {
      text.write(original.substring(from, to));
      for (var i = from; i < to; i++) {
        starts.add(i);
        ends.add(i + 1);
        isFirst.add(true);
        isLast.add(true);
      }
    }

    var position = 0;
    for (final match in pattern.allMatches(original)) {
      copy(position, match.start);
      final by = replacement(match[0]!);
      text.write(by);
      for (var i = 0; i < by.length; i++) {
        starts.add(match.start);
        ends.add(match.end);
        isFirst.add(i == 0);
        isLast.add(i == by.length - 1);
      }
      position = match.end;
    }
    copy(position, original.length);
    return MappedText._(text.toString(), starts, ends, isFirst, isLast);
  }

  final String text;
  final List<int> _starts;
  final List<int> _ends;
  final List<bool> _isFirst;
  final List<bool> _isLast;

  /// The original span of a span in [text], or null when it cuts through a
  /// character that was replaced by several.
  Span? original(Span span) {
    final (start, end) = span;
    if (end <= start || !_isFirst[start] || !_isLast[end - 1]) return null;
    return (_starts[start], _ends[end - 1]);
  }

  List<Span> originals(List<Span> spans) => [
    for (final span in spans) ?original(span),
  ];
}

final RegExp _blanks = RegExp(r'[ \t]+');
final RegExp _anySpace = RegExp(r'\s+');

List<Span> _whitespaceNormalized(String content, String pattern) {
  final wanted = pattern.replaceAll(_blanks, ' ');
  if (!content.replaceAll(_blanks, ' ').contains(wanted)) return const [];
  final mapped = MappedText.replacing(content, _blanks, (_) => ' ');
  return mapped.originals(findExact(mapped.text, wanted));
}

/// Text that was wrapped differently. A pattern with blank ends is declined,
/// because it would swallow the indentation of the next line.
List<Span> _whitespaceCollapsed(String content, String pattern) {
  if (pattern != pattern.trim()) return const [];
  final wanted = pattern.replaceAll(_anySpace, ' ');
  if (!content.replaceAll(_anySpace, ' ').contains(wanted)) return const [];
  final mapped = MappedText.replacing(content, _anySpace, (_) => ' ');
  return mapped.originals(findExact(mapped.text, wanted));
}

/// Typographic characters that models write as plain ones, or the other way
/// round.
const Map<String, String> _plain = {
  '\u201c': '"', '\u201d': '"', '\u2018': "'", '\u2019': "'", //
  '\u2014': '--', '\u2013': '-', '\u2026': '...', '\u2212': '-',
};
final RegExp _typographic = RegExp(
  '[\u201c\u201d\u2018\u2019\u2014\u2013\u2026\u2212'
  '\u00a0\u2000-\u200a\u202f\u205f\u3000]',
);

MappedText plainPunctuation(String text) =>
    MappedText.replacing(text, _typographic, (char) => _plain[char] ?? ' ');

List<Span> _unicodeNormalized(String content, String pattern) {
  final wanted = plainPunctuation(pattern).text;
  final mapped = plainPunctuation(content);
  if (mapped.text == content && wanted == pattern) return const [];
  final exact = findExact(mapped.text, wanted);
  return mapped.originals(
    exact.isNotEmpty ? exact : _lineTrimmed(mapped.text, wanted),
  );
}

/// The first and last lines match, and what lies between is similar. Lower
/// limits than these matched unrelated blocks.
List<Span> _blockAnchor(String content, String pattern) {
  final wanted = plainPunctuation(pattern).text.split('\n');
  if (wanted.length < 2) return const [];
  final lines = content.split('\n');
  final normal = plainPunctuation(content).text.split('\n');
  final first = wanted.first.trim();
  final last = wanted.last.trim();
  final candidates = {
    for (var i = 0; i + wanted.length <= normal.length; i++)
      if (normal[i].trim() == first &&
          normal[i + wanted.length - 1].trim() == last)
        i,
  };
  // Too many anchors, such as closing brackets, say nothing.
  if (candidates.length > 200) return const [];
  final threshold = candidates.length == 1 ? 0.5 : 0.7;
  final middle = wanted.sublist(1, wanted.length - 1).join('\n');
  return _blocks(lines, wanted.length, (i) {
    if (!candidates.contains(i)) return false;
    if (wanted.length <= 2) return true;
    final block = normal.sublist(i + 1, i + wanted.length - 1).join('\n');
    return similarity(block, middle) >= threshold;
  });
}

/// Every line resembles its counterpart.
List<Span> _contextAware(String content, String pattern) {
  final lines = content.split('\n');
  final wanted = [for (final line in pattern.split('\n')) line.trim()];
  if (wanted.length > lines.length) return const [];
  bool isLike(String a, String b) =>
      3 * (a.length < b.length ? a.length : b.length) >=
          2 * (a.length > b.length ? a.length : b.length) &&
      similarity(a, b) >= 0.8;
  return _blocks(lines, wanted.length, (i) {
    if (!isLike(lines[i].trim(), wanted.first)) return false;
    if (!isLike(lines[i + wanted.length - 1].trim(), wanted.last)) return false;
    for (var k = 0; k < wanted.length; k++) {
      if (wanted[k].isNotEmpty && !isLike(lines[i + k].trim(), wanted[k])) {
        return false;
      }
    }
    return true;
  });
}
