import '../shared/rich_text.dart';

/// Of the text of one message. WhatsApp takes more, and folds it.
const int maxWhatsAppText = 4000;

const _marks = {
  TextStyleKind.bold: '*',
  TextStyleKind.italic: '_',
  TextStyleKind.strikethrough: '~',
  TextStyleKind.code: '`',
};

/// Writes [content] with the marks of WhatsApp: `*bold*`, `_italic_`,
/// `~strike~` and code in backticks.
///
/// WhatsApp shows a mark as it is when a style runs over a line, begins or ends
/// with a space, or stands within a word. So every line gets marks of its own,
/// and a style without a place for them is left out.
String whatsAppMarkup(RichText content) {
  final text = content.text;
  final code = [
    for (final span in content.spans)
      if (span.style == TextStyleKind.pre || span.style == TextStyleKind.code)
        span,
  ];
  final opens = <int, List<String>>{};
  final closes = <int, List<String>>{};
  void mark(String mark, int start, int end) {
    (opens[start] ??= []).add(mark);
    // The style that began last ends first.
    (closes[end] ??= []).insert(0, mark);
  }

  for (final span in content.spans) {
    if (span.style == TextStyleKind.pre) {
      if (!text.substring(span.start, span.end).contains('```')) {
        mark('```', span.start, span.end);
      }
      continue;
    }
    final token = _marks[span.style];
    if (token == null) continue;
    final isInCode = code.any(
      (outer) =>
          outer != span && outer.start <= span.start && outer.end >= span.end,
    );
    if (isInCode) continue;
    for (final (start, end) in _lines(text, span)) {
      final isFree = !text.substring(start, end).contains(token);
      if (isFree && !_isWord(text, start - 1) && !_isWord(text, end)) {
        mark(token, start, end);
      }
    }
  }
  final out = StringBuffer();
  for (var i = 0; i <= text.length; i++) {
    closes[i]?.forEach(out.write);
    opens[i]?.forEach(out.write);
    if (i < text.length) out.writeCharCode(text.codeUnitAt(i));
  }
  return '$out';
}

/// The parts of [span] on each line, without the spaces around them.
Iterable<(int, int)> _lines(String text, StyleSpan span) sync* {
  var start = span.start;
  for (var i = span.start; i <= span.end; i++) {
    if (i < span.end && text[i] != '\n') continue;
    var (from, to) = (start, i);
    while (from < to && text[from].trim().isEmpty) {
      from++;
    }
    while (to > from && text[to - 1].trim().isEmpty) {
      to--;
    }
    if (from < to) yield (from, to);
    start = i + 1;
  }
}

final RegExp _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

bool _isWord(String text, int at) =>
    at >= 0 && at < text.length && _letter.hasMatch(text[at]);

/// The line above an answer in the chat with oneself, where the agent writes
/// with the name and the picture of the owner. Empty without a [name].
String signatureOf(String name) {
  final plain = name
      .replaceAll(RegExp(r'[*_~`\s]+'), ' ')
      .replaceAll(RegExp(r'[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e]'), '')
      .trim();
  final short = plain.length <= 40 ? plain : plain.substring(0, 40).trim();
  return short.isEmpty ? '' : '*$short*\n';
}
