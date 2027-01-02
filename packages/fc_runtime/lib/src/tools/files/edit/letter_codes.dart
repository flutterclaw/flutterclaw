/// [text] with letters in the place of codes such as `\u00e9`, which it has when
/// the arguments of a call were escaped once too often.
///
/// Codes for plain ASCII and for half a character stay, and so does one with a
/// second backslash before it, which is text about a code.
String withLetters(String text) => text.replaceAllMapped(_code, (match) {
  final units = [
    for (final code in match[0]!.split(r'\u').skip(1))
      int.parse(code, radix: 16),
  ];
  return units.length == 1 && (units.single < 0xa0 || _isHalf(units.single))
      ? match[0]!
      : String.fromCharCodes(units);
});

bool _isHalf(int unit) => unit & 0xf800 == 0xd800;

/// Two codes for one character, or one.
final RegExp _code = RegExp(
  r'(?<!\\)\\u(?:[dD][89abAB][0-9a-fA-F]{2}\\u[dD][c-fC-F][0-9a-fA-F]{2}'
  r'|[0-9a-fA-F]{4})',
);
