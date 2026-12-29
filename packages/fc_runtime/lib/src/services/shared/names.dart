/// Identifiers that are used as directory names, by agents and skills.
final RegExp validId = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

/// A valid id made from a name such as `Mi cocina ñoña`, or [fallback] when
/// nothing of it can be used.
String idFromName(String name, {required String fallback, int maxLength = 40}) {
  final plain = plainLetters(name).replaceAll(RegExp('[^a-z0-9]+'), '-');
  final cut = plain.length > maxLength ? plain.substring(0, maxLength) : plain;
  final id = cut.replaceAll(RegExp(r'^-+|-+$'), '');
  return id.isEmpty ? fallback : id;
}

/// [text] in lower case, its letters without accents.
String plainLetters(String text) => text
    .toLowerCase()
    .split('')
    .map((letter) => _plain[letter] ?? letter)
    .join();

/// [id], or the first of `id-2`, `id-3`, … that [isTaken] does not know.
String uniqueId(String id, bool Function(String id) isTaken) {
  if (!isTaken(id)) return id;
  for (var n = 2; ; n++) {
    if (!isTaken('$id-$n')) return '$id-$n';
  }
}

final Map<String, String> _plain = {
  for (final MapEntry(:key, :value) in const {
    'a': 'àáâãäåāă',
    'c': 'çćč',
    'e': 'èéêëēě',
    'g': 'ğ',
    'i': 'ìíîïīı',
    'l': 'ł',
    'n': 'ñńň',
    'o': 'òóôõöøō',
    's': 'śşšș',
    't': 'țţ',
    'u': 'ùúûüūů',
    'y': 'ýÿ',
    'z': 'źżž',
    'ss': 'ß',
    'ae': 'æ',
    'oe': 'œ',
  }.entries)
    for (final letter in value.split('')) letter: key,
};
