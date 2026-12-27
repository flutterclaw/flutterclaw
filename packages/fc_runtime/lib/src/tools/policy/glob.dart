/// A simple pattern where `*` stands for any text and `?` for one character.
/// Everything else is literal. Matches the whole text, ignoring case.
RegExp wildcard(String pattern) => RegExp(
  '^${pattern.split('').map((char) => switch (char) {
    '*' => '.*',
    '?' => '.',
    _ => RegExp.escape(char),
  }).join()}\$',
  caseSensitive: false,
  dotAll: true,
);
