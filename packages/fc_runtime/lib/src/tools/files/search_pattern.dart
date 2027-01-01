/// Turns [pattern], written the way ripgrep takes it, into one of this
/// language: options at the beginning such as `(?i)`, named groups as
/// `(?P<name>…)`, and classes such as `[[:space:]]`, which would otherwise be
/// read as something else without a word. Throws a [FormatException].
RegExp searchPattern(String pattern, {bool ignoreCase = false}) {
  var rest = pattern;
  final on = <String>{};
  for (
    var match = _options.firstMatch(rest);
    match != null;
    match = _options.firstMatch(rest)
  ) {
    for (final option in match[1]!.split('')) {
      if (!'imsu'.contains(option)) {
        throw FormatException(
          'The option "$option" in "${match[0]}" is not known here. Use i, m '
          'or s.',
        );
      }
      on.add(option);
    }
    on.removeAll((match[2] ?? '').split(''));
    rest = rest.substring(match.end);
  }
  // `\p{…}` needs the Unicode mode, which on the other hand rejects escapes
  // that are harmless otherwise.
  final isUnicode = rest.contains(r'\p{');
  final translated = _withClasses(
    rest,
    isUnicode: isUnicode,
  ).replaceAll(_namedGroup, '(?<');
  try {
    return RegExp(
      translated,
      caseSensitive: !ignoreCase && !on.contains('i'),
      multiLine: on.contains('m'),
      dotAll: on.contains('s'),
      unicode: isUnicode,
    );
  } on FormatException catch (error) {
    throw FormatException('${error.message}. ${_adviceFor(rest)}');
  }
}

/// What to do about a pattern that cannot be read. To put a backslash in front
/// of something that was meant as an operator would change what is searched for.
String _adviceFor(String pattern) {
  if (_laterOptions.firstMatch(pattern) case final match?) {
    return 'Options such as ${match[0]} only work at the beginning; for a part '
        'of the pattern write (?i:…).';
  }
  return _possessive.hasMatch(pattern)
      ? 'Possessive quantifiers such as *+ and groups such as (?>…) are not '
            'known here; use * and (?:…).'
      : 'To find characters such as ( [ { themselves, put a backslash in front '
            'of them.';
}

final RegExp _options = RegExp(
  r'^\(\?(?=[A-Za-z-])([A-Za-z]*)(?:-([A-Za-z]+))?\)',
);
final RegExp _laterOptions = RegExp(r'\(\?[A-Za-z]+(?:-[A-Za-z]+)?\)');
final RegExp _possessive = RegExp(r'[*+?}]\+|\(\?>');
final RegExp _namedGroup = RegExp(r'(?<!\\)\(\?P<');

/// Puts what the POSIX classes stand for inside of brackets.
String _withClasses(String pattern, {required bool isUnicode}) {
  if (!pattern.contains('[:')) return pattern;
  final out = StringBuffer();
  var isInside = false;
  for (var i = 0; i < pattern.length; i++) {
    final char = pattern[i];
    if (char == r'\' && i + 1 < pattern.length) {
      out.write(pattern.substring(i, i + 2));
      i++;
      continue;
    }
    if (isInside && char == '[') {
      if (_class.matchAsPrefix(pattern, i) case final match?) {
        out.write(
          _classes(isUnicode: isUnicode)[match[1]!] ??
              (throw FormatException(
                'The class ${match[0]} is not known here. Use alpha, digit, '
                'alnum, upper, lower, space or punct.',
              )),
        );
        i = match.end - 1;
        continue;
      }
    }
    if (char == '[') isInside = true;
    if (char == ']') isInside = false;
    out.write(char);
  }
  return '$out';
}

final RegExp _class = RegExp(r'\[:(\^?\w+):\]');

Map<String, String> _classes({required bool isUnicode}) => {
  'alpha': isUnicode ? r'\p{L}' : 'a-zA-Z',
  'alnum': isUnicode ? r'\p{L}\p{N}' : 'a-zA-Z0-9',
  'upper': isUnicode ? r'\p{Lu}' : 'A-Z',
  'lower': isUnicode ? r'\p{Ll}' : 'a-z',
  'digit': '0-9',
  '^digit': r'\D',
  'space': r'\s',
  '^space': r'\S',
  'xdigit': '0-9a-fA-F',
  'blank': r' \t',
  'word': r'\w',
  'punct': r'!-\/:-@\[-`{-~',
};

/// What a pattern may have been meant as. It is only looked at while nothing
/// matches, so that a search that finds something takes no longer.
final class PatternGuesses {
  PatternGuesses(this._written, RegExp pattern)
    : _anyCase = pattern.isCaseSensitive
          ? searchPattern(_written, ignoreCase: true)
          : null,
      _isPlain = RegExp.escape(_written) == _written;

  final String _written;
  final RegExp? _anyCase;

  /// The pattern has no characters that mean something else than themselves.
  final bool _isPlain;

  int _inAnyCase = 0;
  int _asText = 0;
  String? _first;

  void look(String line, String path) {
    if (_anyCase?.hasMatch(line) ?? false) {
      _inAnyCase++;
    } else if (!_isPlain && line.contains(_written)) {
      _asText++;
    } else {
      return;
    }
    _first ??= path;
  }

  String? get hint => _inAnyCase > 0
      ? 'Lines that match when upper and lower case are ignored: $_inAnyCase, '
            'the first in $_first. Begin the pattern with (?i) to find them.'
      : _asText > 0
      ? 'Lines that have the pattern as plain text: $_asText, the first in '
            '$_first. Put a backslash in front of characters such as ( [ . to '
            'find them.'
      : null;
}
