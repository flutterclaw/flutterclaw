/// [text] in a language written from right to left, with the signs of its names,
/// numbers and commands where they belong.
///
/// A sign has no direction of its own. At the edge of a name in Latin letters it
/// takes the one of the sentence and moves to the other side: "@molty_bot" looks like
/// "molty_bot@", "-1009911" like "1009911-" and "1×" like "×1". Invisible marks at
/// both sides of the name prevent that. They are only for the eye. Text that needs
/// none is returned as it is.
String withNamesInOrder(String text) {
  if (!_hasSign(text)) return text;
  final shown = text.replaceAllMapped(_name, (match) {
    final before = match[1]!;
    final name = match[2]!;
    return _turns.hasMatch(name) ? '$before$_mark$name$_mark' : match[0]!;
  });
  return shown == text ? text : shown;
}

const String _mark = '\u200E';

/// Whether there is a sign that could move. This runs for every text of a page.
bool _hasSign(String text) {
  for (var index = 0; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    // The letters of these languages come after the last sign but one.
    if (unit > 0xD7 && unit != 0x2026) continue;
    if (_signs.contains(unit)) return true;
  }
  return false;
}

final Set<int> _signs = r'-@/#~+*$._\=:…×'.codeUnits.toSet();

/// What stands between spaces, without the marks of the sentence around it, or a
/// telephone number.
final RegExp _name = RegExp(
  r'''(^|[\s("'“«\[])([+]\d[\d ()-]{5,}\d|(?![("'\[])[!-~×…]*[A-Za-z0-9*/×+#~$…-])''',
);

/// Whether a name comes apart: a sign at its beginning or its end, or numbers with
/// a sign before the first letter, as in "123456789:AAE".
final RegExp _turns = RegExp(
  r'^[-@/#~+*$._\\].*[A-Za-z0-9*]|[A-Za-z0-9].*[-/×+#*~=]$|[-:/@_=.].*…$'
  r'|^\d.*[-:/@_=.].*[A-Za-z]',
);
