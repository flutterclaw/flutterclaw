/// Splits [markdown] into parts that a voice can read, without the signs that
/// only make sense to the eye. Code is left out: nobody understands it by ear.
List<String> spokenParts(String markdown, {int longest = 400}) {
  final parts = <String>[];
  for (final paragraph in _withoutCode(markdown).split(RegExp(r'\n+'))) {
    if (_ruler.hasMatch(paragraph)) continue;
    final text = _plain(paragraph.replaceFirst(_lead, ''));
    if (!_hasWords.hasMatch(text)) continue;
    parts.addAll(_split(text, longest));
  }
  return parts;
}

/// Many times faster than one expression for the whole block, and an unfinished
/// block does not swallow time.
String _withoutCode(String markdown) {
  final kept = <String>[];
  String? fence;
  for (final line in markdown.split('\n')) {
    final mark = _fence.firstMatch(line)?[1];
    if (fence != null) {
      if (mark != null && mark.startsWith(fence)) fence = null;
      continue;
    }
    if (mark != null) {
      fence = mark;
      continue;
    }
    kept.add(line);
  }
  return kept.join('\n');
}

final _fence = RegExp(r'^\s{0,3}(`{3,}|~{3,})');
final _ruler = RegExp(r'^\s*(?:[-*_=]\s*){3,}$');
final _lead = RegExp(r'^\s*(?:>\s*)*(?:#{1,6}\s+|[-*+]\s+(?:\[[ xX]\]\s+)?)?');
final _hasWords = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _image = RegExp(r'!\[([^\[\]]*)\]\([^()]*\)');
final _link = RegExp(r'\[([^\[\]]*)\]\([^()]*\)');
final _address = RegExp(r'<?\bhttps?://(?:www\.)?([^\s/<>)]+)[^\s<>)]*>?');
final _tag = RegExp(r'</?[a-zA-Z][^<>]*>');
final _marks = RegExp(
  r'\*+|~~|`+|(?<![\p{L}\p{N}])_+|_+(?![\p{L}\p{N}])',
  unicode: true,
);
final _pictures = RegExp(
  r'[\p{Extended_Pictographic}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\uFE0F\u200D]',
  unicode: true,
);
final _spaces = RegExp(r'\s+');

String _plain(String line) => line
    .replaceAllMapped(_image, (match) => match[1]!)
    .replaceAllMapped(_link, (match) => match[1]!)
    .replaceAllMapped(_address, (match) => match[1]!)
    .replaceAll(_tag, ' ')
    .replaceAll('|', ', ')
    .replaceAll(_marks, '')
    .replaceAll(_pictures, '')
    .replaceAll(_spaces, ' ')
    .trim();

final _stop = RegExp(r'''[.!?…]["'”’»)]*\s+|[。！？]+''');

/// Whole sentences where that is possible, so that the voice keeps its melody.
Iterable<String> _split(String text, int longest) sync* {
  var rest = text;
  while (rest.length > longest) {
    final head = rest.substring(0, longest);
    var at = 0;
    for (final match in _stop.allMatches(head)) {
      at = match.end;
    }
    if (at == 0) at = head.lastIndexOf(' ') + 1;
    if (at == 0) at = longest;
    // Not between the halves of one character.
    if ((rest.codeUnitAt(at - 1) & 0xFC00) == 0xD800) at--;
    yield rest.substring(0, at).trim();
    rest = rest.substring(at).trimLeft();
  }
  if (rest.isNotEmpty) yield rest;
}
