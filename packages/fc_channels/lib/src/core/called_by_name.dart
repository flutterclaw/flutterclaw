final RegExp _aroundName = RegExp(
  r'^[^\p{L}\p{N}]+|[^\p{L}\p{M}\p{N}]+$',
  unicode: true,
);

/// Scripts that put no space between words, or hang endings on a name.
final RegExp _unspaced = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}'
  r'\p{Script=Hangul}\p{Script=Thai}]',
  unicode: true,
);

/// Whether [text] has the [name] of an agent in it as a word of its own. This is
/// how people turn to it in a group where its account is that of the owner, whom
/// they would mention, or is called something else.
bool callsByName(String text, String name) {
  final words = name.replaceAll(_aroundName, '').split(RegExp(r'\s+'));
  // One letter is more often a word than somebody's name.
  if (words.join().length < 2) return false;
  final pattern = words.map(RegExp.escape).join(r'\s+');
  return RegExp(
    _unspaced.hasMatch(name)
        ? pattern
        : '(?<![\\p{L}\\p{M}\\p{N}_])$pattern(?![\\p{L}\\p{M}\\p{N}_])',
    caseSensitive: false,
    unicode: true,
  ).hasMatch(text);
}
