/// The rules of one `.gitignore` file.
final class IgnoreFile {
  IgnoreFile._(this._rules);

  factory IgnoreFile.parse(String text) =>
      IgnoreFile._([for (final line in text.split('\n')) ?_parse(line)]);

  final List<({RegExp pattern, bool isNegated, bool onlyDirectories})> _rules;

  bool get isEmpty => _rules.isEmpty;

  /// Whether [path], relative to the directory of the file, is ignored, not
  /// ignored after all, or not mentioned (null). The last matching line counts.
  bool? ignores(String path, {required bool isDirectory}) {
    for (final rule in _rules.reversed) {
      if (rule.onlyDirectories && !isDirectory) continue;
      if (rule.pattern.hasMatch(path)) return !rule.isNegated;
    }
    return null;
  }

  static ({RegExp pattern, bool isNegated, bool onlyDirectories})? _parse(
    String line,
  ) {
    var text = line.endsWith('\r') ? line.substring(0, line.length - 1) : line;
    while (text.endsWith(' ') && !text.endsWith(r'\ ')) {
      text = text.substring(0, text.length - 1);
    }
    if (text.isEmpty || text.startsWith('#')) return null;
    final isNegated = text.startsWith('!');
    if (isNegated) text = text.substring(1);
    final onlyDirectories = text.endsWith('/');
    if (onlyDirectories) text = text.substring(0, text.length - 1);
    if (text.isEmpty) return null;
    // A slash anywhere but at the end ties the pattern to this directory.
    final isAnchored = text.contains('/');
    if (text.startsWith('/')) text = text.substring(1);
    return (
      pattern: globPattern(isAnchored ? text : '**/$text'),
      isNegated: isNegated,
      onlyDirectories: onlyDirectories,
    );
  }
}

/// A path pattern: `*` and `?` stay within a name, `**` crosses directories,
/// `[…]` and `{a,b}` offer choices.
///
/// The result has no nested repetition, so matching stays fast whatever the
/// pattern is.
RegExp globPattern(String glob, {bool ignoreCase = false}) {
  final out = StringBuffer('^');
  var index = 0;
  var openBraces = 0;
  while (index < glob.length) {
    final char = glob[index];
    switch (char) {
      case '*' when glob.startsWith('**/', index):
        while (glob.startsWith('**/', index)) {
          index += 3;
        }
        out.write('(?:.*/)?');
        continue;
      case '*':
        var end = index;
        while (end < glob.length && glob[end] == '*') {
          end++;
        }
        out.write(end - index > 1 ? '.*' : '[^/]*');
        index = end;
        continue;
      case '?':
        out.write('[^/]');
      case '[':
        final close = glob.indexOf(']', index + 2);
        if (close < 0) {
          out.write(r'\[');
        } else {
          var body = glob.substring(index + 1, close);
          final isNegated = body.startsWith('!') || body.startsWith('^');
          if (isNegated) body = body.substring(1);
          out.write(
            '[${isNegated ? '^' : ''}'
            '${body.replaceAllMapped(RegExp(r'[\\\]\[^]'), (m) => '\\${m[0]}')}]',
          );
          index = close;
        }
      case '{' when glob.indexOf('}', index) > 0:
        openBraces++;
        out.write('(?:');
      case '}' when openBraces > 0:
        openBraces--;
        out.write(')');
      case ',' when openBraces > 0:
        out.write('|');
      case r'\' when index + 1 < glob.length:
        index++;
        out.write(RegExp.escape(glob[index]));
      default:
        out.write(RegExp.escape(char));
    }
    index++;
  }
  out
    ..write(')' * openBraces)
    ..write(r'$');
  try {
    return RegExp(out.toString(), caseSensitive: !ignoreCase, dotAll: true);
  } on FormatException {
    return RegExp('^${RegExp.escape(glob)}\$', caseSensitive: !ignoreCase);
  }
}
