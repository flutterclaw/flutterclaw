/// [text] in the form in which words are compared: lower case, without the
/// accents people leave out when they are in a hurry.
String foldForSearch(String text) {
  final lower = text.toLowerCase();
  final out = StringBuffer();
  for (final unit in lower.codeUnits) {
    // Accents that follow their letter as characters of their own.
    if (unit >= 0x300 && unit < 0x370) continue;
    final at = unit < 0xe0 || unit > 0x17f ? -1 : _accented.indexOf(unit);
    out.writeCharCode(at < 0 ? unit : _plain.codeUnitAt(at));
  }
  return out.toString();
}

/// The words of a query, folded.
List<String> searchWords(String query) => [
  for (final word in foldForSearch(query).split(RegExp(r'\s+')))
    if (word.isNotEmpty) word,
];

const String _letters =
    'àáâãäåçèéêëìíîïñòóôõöøùúûüýÿāăąćčďđēĕėęěğģīįķĺļľłńņňōőŕŗřśşšţťūůűųźżž';
const String _plain =
    'aaaaaaceeeeiiiinoooooouuuuyyaaaccddeeeeeggiikllllnnnoorrrsssttuuuuzzz';
final List<int> _accented = _letters.codeUnits;
