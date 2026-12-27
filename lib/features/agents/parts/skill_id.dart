/// The name of a skill as programs want it: "Büro-Briefe" is "buro-briefe". Empty
/// when [title] has nothing that can be used, as in Chinese.
String skillIdOf(String title) {
  final id = title
      .toLowerCase()
      .split('')
      .map((letter) => _plain[letter] ?? letter)
      .join()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return id.length <= 64
      ? id
      : id.substring(0, 64).replaceAll(RegExp(r'-+$'), '');
}

/// The plain letters for those of the languages that write with Latin ones.
final Map<String, String> _plain = {
  for (final MapEntry(key: plain, value: letters) in const {
    'a': 'àáâãäåāăąạảấầẩẫậắằẳẵặ',
    'ae': 'æ',
    'c': 'çćĉċč',
    'd': 'ďđð',
    'e': 'èéêëēĕėęěẹẻẽếềểễệə',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįıỉị',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľŀł',
    'n': 'ñńņňŋ',
    'o': 'òóôõöøōŏőơọỏốồổỗộớờởỡợ',
    'oe': 'œ',
    'r': 'ŕŗř',
    's': 'śŝşšșſ',
    'ss': 'ß',
    't': 'ţťŧț',
    'th': 'þ',
    'u': 'ùúûüũūŭůűųưụủứừửữự',
    'w': 'ŵẁẃẅ',
    'y': 'ýÿŷỳỵỷỹ',
    'z': 'źżž',
  }.entries)
    for (final letter in letters.split('')) letter: plain,
  // The dot of a Turkish İ, which stays behind when the letter gets small.
  '\u0307': '',
};
