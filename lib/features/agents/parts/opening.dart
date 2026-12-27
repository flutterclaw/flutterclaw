/// The first words of a text in Markdown, as one plain line: what somebody would
/// quote who wants to say what it is about. Headings are left out, unless there
/// is nothing else. Empty when the text says nothing.
String openingOf(String markdown, {int longest = 160}) {
  String? heading;
  final words = <String>[];
  for (final raw in markdown.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || _rule.hasMatch(line)) {
      if (words.isNotEmpty) break;
      continue;
    }
    if (line.startsWith('#')) {
      if (words.isNotEmpty) break;
      heading ??= _plain(line.replaceFirst(RegExp('^#+'), ''));
      continue;
    }
    final isPoint = _point.hasMatch(line);
    if (isPoint && words.isNotEmpty) break;
    words.add(_plain(line.replaceFirst(_point, '')));
  }
  final text = words.isEmpty ? heading ?? '' : words.join(' ');
  if (text.length <= longest) return text;
  // At the end of a word, or in the middle of a script that has no spaces.
  final end = text.lastIndexOf(' ', longest);
  final cut = String.fromCharCodes(
    text
        .substring(0, end > longest ~/ 2 ? end : longest)
        .runes
        .where(
          // Half of a character that takes two places.
          (rune) => rune < 0xD800 || rune > 0xDFFF,
        ),
  );
  return '${cut.trimRight()}…';
}

final _rule = RegExp(r'^([-*_])(\s*\1){2,}$');
final _point = RegExp(r'^(?:[-*+]|\d+[.)]|>)\s+');
final _link = RegExp(r'!?\[([^\]]*)\]\([^)]*\)');
final _sign = RegExp(r'\*\*|__|[*`]|(?<!\w)_|_(?!\w)');

String _plain(String line) => line
    .replaceAllMapped(_link, (match) => match[1]!)
    .replaceAll(_sign, '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
