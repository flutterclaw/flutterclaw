/// The beginning of [markdown] in one line and without its signs, for a row of a
/// list. Null when nothing is left.
///
/// Whatever only looks like a sign stays: `my_file_name`, `2 * 3`.
String? plainLine(String? markdown, {int most = 200}) {
  if (markdown == null) return null;
  // Only the beginning is ever shown, so only that is cleaned.
  final line = _cut(markdown, most * 3)
      .replaceAll(_fence, ' ')
      .replaceAll(_ruler, ' ')
      .replaceAll(_start, '')
      .replaceAllMapped(_link, (match) => match[1]!)
      .replaceAllMapped(_strong, (match) => match[2]!)
      .replaceAll(_opening, '')
      .replaceAll(_closing, '')
      .replaceAll(_always, '')
      .replaceAllMapped(_escaped, (match) => match[1]!)
      .replaceAll(_space, ' ')
      .trim();
  if (line.isEmpty) return null;
  return line.length <= most ? line : '${_cut(line, most - 1).trimRight()}…';
}

/// At most [length] units of [text], and never half of an emoji.
String _cut(String text, int length) {
  if (text.length <= length) return text;
  final isInPair = text.codeUnitAt(length - 1) & 0xFC00 == 0xD800;
  return text.substring(0, isInPair ? length - 1 : length);
}

final _fence = RegExp(r'^\s{0,3}(?:```|~~~)[^\n]*$', multiLine: true);

/// A line between two parts, or below the head of a table.
final _ruler = RegExp(r'^[ \t]*[-*_=|:][-*_=|: \t]{2,}$', multiLine: true);

/// Headings, quotes, points of a list and their boxes.
final _start = RegExp(
  r'^\s{0,12}(?:(?:#{1,6}|>|[-*+]|\[[ xX]\])\s+)+',
  multiLine: true,
);
final _link = RegExp(r'!?\[([^\]\n]*)\]\([^)\n]*\)');
final _strong = RegExp(r'(\*\*|__)(?=\S)([^\n]*?\S)\1');

/// The rest of the signs, where a word begins or ends.
final _opening = RegExp(
  r'(?<![\p{L}\p{N}_*\\])(?:\*{1,3}|_{1,3})(?=[^\s*_])',
  unicode: true,
);
final _closing = RegExp(
  r'(?<=[^\s*_\\])(?:\*{1,3}|_{1,3})(?![\p{L}\p{N}_*])',
  unicode: true,
);
final _always = RegExp('`+|~~');
final _escaped = RegExp(r'\\([\\`*_{}\[\]()#+\-.!|>~])');
final _space = RegExp(r'\s+');
