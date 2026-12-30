/// [text] without what people leave out or write in another way when they search:
/// spaces, dots, hyphens, capital letters and accents. Digits and letters that
/// other keyboards have in a form of their own are the usual ones.
String squashed(String text) {
  final kept = StringBuffer();
  for (final written in text.toLowerCase().runes) {
    final rune = _usual(written);
    final letter = String.fromCharCode(rune);
    if (rune < 0x80) {
      // By far the most, so without the slower questions below.
      if (rune >= 0x30 && rune <= 0x39 || rune >= 0x61 && rune <= 0x7a) {
        kept.write(letter);
      }
      continue;
    }
    // An accent of its own is neither a letter nor a digit.
    if (_isKept.hasMatch(letter)) kept.write(_plain[letter] ?? letter);
  }
  return kept.toString();
}

final RegExp _isKept = RegExp(r'[\p{L}\p{N}]', unicode: true);

int _usual(int rune) => switch (rune) {
  // As wide as a Chinese character.
  >= 0xff01 && <= 0xff5e => rune - 0xfee0,
  // Arabic and Persian digits.
  >= 0x0660 && <= 0x0669 => rune - 0x0660 + 0x30,
  >= 0x06f0 && <= 0x06f9 => rune - 0x06f0 + 0x30,
  _ => rune,
};

final Map<String, String> _plain = {
  for (final MapEntry(key: plain, value: others) in const {
    'a': 'àáâãäåāăąǎạảấầẩẫậắằẳẵặ',
    'c': 'çćĉċč',
    'd': 'ďđ',
    'e': 'èéêëēĕėęěẹẻẽếềểễệ',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįıǐỉị',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľł',
    'n': 'ñńņňǹ',
    'o': 'òóôõöøōŏőơǒọỏốồổỗộớờởỡợ',
    'r': 'ŕŗř',
    's': 'śŝşšș',
    't': 'ţťŧț',
    'u': 'ùúûüũūŭůűųưǔụủứừửữự',
    'w': 'ŵẁẃẅ',
    'y': 'ýÿŷỳỵỷỹ',
    'z': 'źżž',
  }.entries)
    for (final other in others.split('')) other: plain,
};
