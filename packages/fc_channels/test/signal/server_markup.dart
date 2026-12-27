/// The style parser of signal-cli-rest-api (`utils/textstyleparser.go`),
/// which is what reads `text_mode: styled`.
(String, List<(String, int, int)>) parseStyled(String input) {
  final runes = input.runes.toList();
  final out = StringBuffer();
  final stack = <(int, String)>[];
  final styles = <(String, int, int)>[];
  var at = 0;
  int? peek() => at < runes.length ? runes[at] : null;
  final star = '*'.codeUnitAt(0);
  final pipe = '|'.codeUnitAt(0);
  final tilde = '~'.codeUnitAt(0);
  final tick = '`'.codeUnitAt(0);
  final escape = r'\'.codeUnitAt(0);
  int? previous;

  void token(String type) {
    if (stack.isNotEmpty && stack.last.$2 == type) {
      final (begin, _) = stack.removeLast();
      final length = out.length - begin;
      for (final style in type.split('_')) {
        styles.add((style, begin, length));
      }
    } else {
      stack.add((out.length, type));
    }
  }

  while (at < runes.length) {
    final char = runes[at++];
    String? marker;
    String? type;
    if (char == star) {
      marker = '*';
      type = 'ITALIC';
      if (peek() == star) {
        at++;
        marker = '**';
        type = 'BOLD';
        if (peek() == star) {
          at++;
          marker = '***';
          type = 'BOLD_ITALIC';
        }
      }
    } else if (char == pipe && peek() == pipe) {
      at++;
      marker = '||';
      type = 'SPOILER';
    } else if (char == tilde) {
      marker = '~';
      type = 'STRIKETHROUGH';
    } else if (char == tick) {
      marker = '`';
      type = 'MONOSPACE';
    } else if (char == escape && [star, tick, pipe, tilde].contains(peek())) {
      previous = char;
      continue;
    } else {
      out.writeCharCode(char);
    }
    if (marker != null) {
      if (previous == escape) {
        out.write(marker);
      } else {
        token(type!);
      }
    }
    previous = char;
  }
  return (out.toString(), styles);
}
