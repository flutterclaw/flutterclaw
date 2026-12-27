/// How much of a request is kept. A machine can send any amount, and a card has
/// to be laid out on the screen of a phone.
library;

const int _mostText = 40000;
const int _mostChange = 60000;
const int _mostName = 1000;
const int _mostNames = 100;

/// [text] whole, or its beginning and end with a note between them. The end
/// matters: that is where something would be hidden.
String boundedText(String text) {
  if (text.length <= _mostText) return text;
  final head = _head(text, _mostText * 3 ~/ 4);
  final tail = _tail(text, _mostText ~/ 4);
  return '$head${_note(text.length - head.length - tail.length)}$tail';
}

/// [diff], or its first lines and a last one that says how much is missing.
String? boundedChange(String? diff) {
  if (diff == null || diff.length <= _mostChange) return diff;
  final head = _head(diff, _mostChange);
  return '$head${_note(diff.length - head.length).trimRight()}';
}

/// A path, a site or a place. Null for nothing.
String? boundedName(String? name) {
  if (name == null || name.trim().isEmpty) return null;
  if (name.length <= _mostName) return name;
  // The end of a path says most about it.
  final head = _head(name, _mostName ~/ 2);
  return '$head … ${_tail(name, _mostName ~/ 2)}';
}

List<String> boundedNames(List<String> names) => [
  for (final name in names.take(_mostNames)) ?boundedName(name),
  if (names.length > _mostNames) '… +${names.length - _mostNames}',
];

String _note(int missing) => '\n\n[… $missing characters are not shown …]\n\n';

/// Neither half of a character that needs two units is left alone.
String _head(String text, int length) {
  final isBetween = _isHigh(text.codeUnitAt(length - 1));
  return text.substring(0, isBetween ? length - 1 : length);
}

String _tail(String text, int length) {
  final start = text.length - length;
  return text.substring(
    _isHigh(text.codeUnitAt(start - 1)) ? start + 1 : start,
  );
}

bool _isHigh(int unit) => unit >= 0xd800 && unit < 0xdc00;
