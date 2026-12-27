import '../shared/rich_text.dart';

/// Stands between two markers that the server would otherwise read as another
/// one. It shows as nothing.
const _separator = '\u200b';

/// The markers of `text_mode: styled` of signal-cli-rest-api.
const _markers = {
  TextStyleKind.bold: '**',
  TextStyleKind.italic: '*',
  TextStyleKind.strikethrough: '~',
  TextStyleKind.spoiler: '||',
  TextStyleKind.code: '`',
  TextStyleKind.pre: '`',
};

/// Writes out what Signal has no style for: addresses stand behind their links
/// and quoted lines start with `>`. Call it before splitting, because the text
/// grows.
RichText writtenOut(RichText content) {
  final out = content.withAddresses();
  return out.insert([
    for (final span in out.spans)
      if (span.style == TextStyleKind.quote)
        for (var i = span.start; i < span.end; i++)
          if (i == span.start || out.text[i - 1] == '\n') (i, '> '),
  ]);
}

/// Writes [content] in the markup that signal-cli-rest-api turns into Signal
/// text styles.
///
/// The server removes every `*`, `~`, backtick and double `|` it finds, so the
/// ones that are part of the text are escaped.
String signalMarkup(RichText content) {
  final text = content.text;
  // The server closes a style only if it was the last one opened, and reads a
  // marker inside the same style as its end.
  final styles = <StyleSpan>[];
  for (final span in content.spans) {
    final marker = _markers[span.style];
    if (marker == null || span.length == 0) continue;
    final isInside = styles.any(
      (outer) =>
          _markers[outer.style] == marker &&
          outer.start <= span.start &&
          outer.end >= span.end,
    );
    if (!isInside) styles.add(span);
  }
  final out = StringBuffer();
  var last = '';
  void marker(String token) {
    // A marker would be read together with the same one before it, and a
    // backslash of the text would escape it.
    final joins =
        !token.startsWith(r'\') &&
        (last == r'\' ||
            (token.startsWith('*') && last == '*') ||
            (token.startsWith('|') && last == '|'));
    if (joins) out.write(_separator);
    out.write(token);
    last = token[token.length - 1];
  }

  final open = <StyleSpan>[];
  var next = 0;
  // Spans are ordered by start, longer ones first.
  for (var i = 0; i <= text.length; i++) {
    while (open.isNotEmpty && open.last.end <= i) {
      marker(_markers[open.removeLast().style]!);
    }
    while (next < styles.length && styles[next].start == i) {
      marker(_markers[styles[next].style]!);
      open.add(styles[next++]);
    }
    if (i == text.length) break;
    final char = text[i];
    if (char == '*' || char == '~' || char == '`' || char == '|') {
      marker('\\$char');
    } else {
      out.write(char);
    }
    last = char;
  }
  return out.toString();
}
