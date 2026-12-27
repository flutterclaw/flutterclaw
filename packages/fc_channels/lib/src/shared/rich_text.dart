import 'dart:math';

import 'package:meta/meta.dart';

enum TextStyleKind {
  bold,
  italic,
  strikethrough,
  spoiler,
  code,
  pre,
  link,
  quote,
}

/// A styled range of a [RichText]. Offsets are UTF-16 code units, which is what
/// Dart strings, Telegram entities and Signal styles count.
@immutable
final class StyleSpan {
  const StyleSpan(this.style, this.start, this.end, {this.detail});

  final TextStyleKind style;
  final int start;
  final int end;

  /// The URL of a link, or the language of a code block.
  final String? detail;

  int get length => end - start;

  StyleSpan moved(int from, int to) =>
      StyleSpan(style, from, to, detail: detail);

  @override
  bool operator ==(Object other) =>
      other is StyleSpan &&
      other.style == style &&
      other.start == start &&
      other.end == end &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(style, start, end, detail);

  @override
  String toString() =>
      '${style.name}($start,$end${detail == null ? '' : ',$detail'})';
}

/// Plain text with styled ranges, independent of any service.
@immutable
final class RichText {
  const RichText(this.text, [this.spans = const []]);

  final String text;
  final List<StyleSpan> spans;

  int get length => text.length;
  bool get isEmpty => text.isEmpty;

  /// The part between [start] and [end], with the spans clipped to it.
  RichText slice(int start, int end) => RichText(text.substring(start, end), [
    for (final span in spans)
      if (min(span.end, end) > max(span.start, start))
        span.moved(max(span.start, start) - start, min(span.end, end) - start),
  ]);

  /// Without blank lines at the start and whitespace at the end. Leading spaces
  /// stay, because they matter in code.
  RichText trimmed() {
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (char == '\n') {
        start = i + 1;
      } else if (char != ' ' && char != '\t' && char != '\r') {
        break;
      }
    }
    var end = text.length;
    while (end > start && ' \t\r\n'.contains(text[end - 1])) {
      end--;
    }
    if (start >= end) return const RichText('');
    return start == 0 && end == text.length ? this : slice(start, end);
  }

  /// With the address of links written behind their text, so that it is not lost
  /// where a link cannot be shown. [where] picks the links; all by default.
  RichText withAddresses({bool Function(String url)? where}) {
    final kept = <StyleSpan>[];
    final addresses = <(int, String)>[];
    for (final span in spans) {
      final url = span.detail ?? '';
      if (span.style != TextStyleKind.link || !(where?.call(url) ?? true)) {
        kept.add(span);
        continue;
      }
      final label = text.substring(span.start, span.end);
      if (label != url && 'mailto:$label' != url) {
        addresses.add((span.end, ' ($url)'));
      }
    }
    return RichText(text, kept).insert(addresses);
  }

  /// With text put at offsets, which are in ascending order. A span that ends at
  /// one of them does not grow.
  RichText insert(List<(int, String)> insertions) {
    if (insertions.isEmpty) return this;
    final out = StringBuffer();
    // How much was put before each insertion.
    final grown = [0];
    var at = 0;
    for (final (offset, inserted) in insertions) {
      out
        ..write(text.substring(at, offset))
        ..write(inserted);
      grown.add(grown.last + inserted.length);
      at = offset;
    }
    out.write(text.substring(at));
    int moved(int position, {required bool isEnd}) {
      var low = 0;
      var high = insertions.length;
      while (low < high) {
        final middle = (low + high) ~/ 2;
        final offset = insertions[middle].$1;
        final isBefore = isEnd ? offset < position : offset <= position;
        if (isBefore) {
          low = middle + 1;
        } else {
          high = middle;
        }
      }
      return position + grown[low];
    }

    return RichText('$out', [
      for (final span in spans)
        span.moved(
          moved(span.start, isEnd: false),
          moved(span.end, isEnd: true),
        ),
    ]);
  }
}

/// Collects text and spans from left to right.
final class RichBuilder {
  final StringBuffer _text = StringBuffer();
  final List<StyleSpan> _spans = [];

  int get length => _text.length;

  void write(String text) => _text.write(text);

  void add(RichText rich) {
    final offset = _text.length;
    _text.write(rich.text);
    for (final span in rich.spans) {
      _spans.add(span.moved(span.start + offset, span.end + offset));
    }
  }

  /// Styles what was written since [start].
  void mark(TextStyleKind style, int start, {String? detail}) {
    if (_text.length > start) {
      _spans.add(StyleSpan(style, start, _text.length, detail: detail));
    }
  }

  RichText build() {
    // Outer spans first, which is the order services expect them in.
    final spans = [..._spans]
      ..sort(
        (a, b) => a.start != b.start
            ? a.start.compareTo(b.start)
            : b.end.compareTo(a.end),
      );
    return RichText(_text.toString(), spans);
  }
}
