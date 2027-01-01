import 'package:fc_core/fc_core.dart' show Phrases;

/// The longest line a model is shown without asking for more of it. What is
/// longer is data or code for machines, and would fill a page by itself.
const int maxLineLength = 2000;

bool hasLongLines(String text) =>
    text.split('\n').any((line) => line.length > maxLineLength);

/// [text] with the rest of every line over [maxLineLength] on further lines, so
/// that all of it can be read in pages of lines. Nothing is left out.
String foldLongLines(String text) {
  final out = StringBuffer();
  for (final (index, line) in text.split('\n').indexed) {
    if (index > 0) out.write('\n');
    var rest = line;
    while (rest.length > maxLineLength) {
      final piece = _untilGap(safeHead(rest, maxLineLength));
      out.writeln(piece);
      rest = rest.substring(piece.length);
    }
    out.write(rest);
  }
  return out.toString();
}

/// [piece] up to the last place between two words or values near its end, if
/// there is one: a search finds only what is whole.
String _untilGap(String piece) {
  final gap = piece.lastIndexOf(RegExp(r'[\s,;}\]>]'));
  return gap < piece.length * 3 ~/ 4 ? piece : piece.substring(0, gap + 1);
}

/// Shortens text without cutting a character in two. A lone half of a surrogate
/// pair makes some providers reject the whole request.
String safeHead(String text, int maxLength) {
  if (text.length <= maxLength) return text;
  var end = maxLength;
  if (end > 0 && _isHighSurrogate(text.codeUnitAt(end - 1))) end--;
  return text.substring(0, end);
}

String safeTail(String text, int maxLength) {
  if (text.length <= maxLength) return text;
  var start = text.length - maxLength;
  if (_isLowSurrogate(text.codeUnitAt(start))) start++;
  return text.substring(start);
}

/// Keeps the beginning and the end, and says how much is missing: in English for
/// a model, and with [say] for a person.
String middleCut(
  String text,
  int maxLength, {
  double headShare = 0.7,
  Phrases say = const Phrases(),
}) {
  if (text.length <= maxLength) return text;
  final head = safeHead(text, (maxLength * headShare).round());
  final tail = safeTail(text, maxLength - head.length);
  final missing = text.length - head.length - tail.length;
  final gap = say('{count} characters left out', {'count': missing});
  return '$head\n\n[… $gap …]\n\n$tail';
}

/// [text] on one line and at most [maxLength] characters long.
String oneLine(String text, int maxLength) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length <= maxLength ? flat : '${safeHead(flat, maxLength - 1)}…';
}

/// [text] below a label: further lines are moved in, so that none of them can
/// look like a line of the app.
String movedIn(
  String text, {
  int maxLength = 2000,
  Phrases say = const Phrases(),
}) => middleCut(
  text,
  maxLength,
  say: say,
).replaceAll(RegExp('\r\n?|[\n\u0085\u2028\u2029]'), '\n    ');

bool _isHighSurrogate(int unit) => unit >= 0xd800 && unit < 0xdc00;

bool _isLowSurrogate(int unit) => unit >= 0xdc00 && unit < 0xe000;
