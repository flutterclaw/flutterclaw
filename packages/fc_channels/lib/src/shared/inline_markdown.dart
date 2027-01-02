import 'rich_text.dart';

/// Turns the inline Markdown of one paragraph into styled text.
///
/// Anything that does not form a complete construct stays as it was written, so
/// no input is refused and no character is lost.
RichText parseInlineMarkdown(String source, {int depth = 0}) {
  final items = <_Item>[];
  final literal = StringBuffer();
  void flush() {
    if (literal.isEmpty) return;
    items.add(_Chunk(RichText(literal.toString())));
    literal.clear();
  }

  var i = 0;
  while (i < source.length) {
    final char = source[i];
    if (char == r'\' &&
        i + 1 < source.length &&
        _punctuation.hasMatch(source[i + 1])) {
      literal.write(source[i + 1]);
      i += 2;
    } else if (char == '`') {
      final run = _runLength(source, i);
      final end = _closingBackticks(source, i + run, run);
      if (end == null) {
        literal.write(source.substring(i, i + run));
        i += run;
      } else {
        flush();
        var code = source.substring(i + run, end);
        if (code.length > 2 &&
            code.startsWith(' ') &&
            code.endsWith(' ') &&
            code.trim().isNotEmpty) {
          code = code.substring(1, code.length - 1);
        }
        items.add(
          _Chunk(
            RichText(code, [
              if (code.isNotEmpty)
                StyleSpan(TextStyleKind.code, 0, code.length),
            ]),
          ),
        );
        i = end + run;
      }
    } else if (depth < 3 &&
        (char == '[' || (char == '!' && source.startsWith('![', i)))) {
      final link = _linkAt(source, char == '!' ? i + 1 : i);
      if (link == null) {
        literal.write(char);
        i++;
      } else {
        flush();
        items.add(_Chunk(_linkText(link.label, link.url, depth)));
        i = link.end;
      }
    } else if (char == '<' && _angleLink.matchAsPrefix(source, i) != null) {
      final match = _angleLink.matchAsPrefix(source, i)!;
      flush();
      items.add(_Chunk(_linkText(match[1]!, match[1]!, 3)));
      i = match.end;
    } else if (char == '<' && _break.matchAsPrefix(source, i) != null) {
      final match = _break.matchAsPrefix(source, i)!;
      // At either end there is nothing to keep apart.
      if (i > 0 && match.end < source.length) literal.write('\n');
      i = match.end;
    } else if (char == 'h' && _bareUrl.matchAsPrefix(source, i) != null) {
      // Underscores and asterisks of an address are not formatting.
      final match = _bareUrl.matchAsPrefix(source, i)!;
      literal.write(match[0]);
      i = match.end;
    } else if (char == '*' || char == '_' || char == '~' || char == '|') {
      final run = _runLength(source, i);
      if (run < 2 && (char == '~' || char == '|')) {
        literal.write(char);
      } else {
        flush();
        items.add(_delimiter(source, i, run));
      }
      i += run;
    } else {
      literal.write(char);
      i++;
    }
  }
  flush();
  _match(items);
  return _render(items);
}

/// [source] with [by] in place of each `<br>` that is not code.
String replaceBreaks(String source, String by) {
  if (!source.contains(_break)) return source;
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    var end = i + 1;
    if (source[i] == r'\' && end < source.length) {
      end++;
    } else if (source[i] == '`') {
      final run = _runLength(source, i);
      final close = _closingBackticks(source, i + run, run);
      end = (close ?? i) + run;
    } else if (_break.matchAsPrefix(source, i) case final match?) {
      if (i > 0 && match.end < source.length) out.write(by);
      i = match.end;
      continue;
    }
    out.write(source.substring(i, end));
    i = end;
  }
  return out.toString();
}

final _punctuation = RegExp(r'[!-/:-@\[-`{-~]');
final _wordChar = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _angleLink = RegExp(r'<((?:https?://|mailto:)[^\s<>]+)>');
final _break = RegExp(r'<br[ \t]*/?>[ \t]*\n?', caseSensitive: false);
final _bareUrl = RegExp(r'https?://[^\s<>`\]\)]+[^\s<>`\]\)*_~|.,;:!?]');

int _runLength(String source, int start) {
  var end = start + 1;
  while (end < source.length && source[end] == source[start]) {
    end++;
  }
  return end - start;
}

int? _closingBackticks(String source, int from, int run) {
  var i = source.indexOf('`', from);
  while (i >= 0 && i - from < 20000) {
    final length = _runLength(source, i);
    if (length == run) return i;
    i = source.indexOf('`', i + length);
  }
  return null;
}

/// Brackets in a label or an address. Following more of them would make hostile
/// input slow.
const _maxNesting = 16;

/// The `[label](url)` that starts at [open], if it is complete.
({String label, String url, int end})? _linkAt(String source, int open) {
  var depth = 0;
  var i = open;
  for (; i < source.length && i - open < 1000; i++) {
    if (source[i] == r'\') {
      i++;
    } else if (source[i] == '[') {
      if (++depth > _maxNesting) return null;
    } else if (source[i] == ']' && --depth == 0) {
      break;
    }
  }
  if (depth != 0 || i + 1 >= source.length || source[i + 1] != '(') return null;
  final label = source.substring(open + 1, i);
  final start = i + 2;
  var parens = 1;
  var j = start;
  for (; j < source.length && j - start < 2048; j++) {
    if (source[j] == '(' && ++parens > _maxNesting) return null;
    if (source[j] == ')' && --parens == 0) break;
    if (source[j] == '\n') return null;
  }
  if (parens != 0 || j >= source.length) return null;
  var url = source.substring(start, j).trim();
  final title = url.indexOf(RegExp(r'''\s+["']'''));
  if (title > 0) url = url.substring(0, title);
  if (url.startsWith('<') && url.endsWith('>')) {
    url = url.substring(1, url.length - 1);
  }
  if (url.isEmpty || url.contains(RegExp(r'\s'))) return null;
  return (label: label, url: url, end: j + 1);
}

RichText _linkText(String label, String url, int depth) {
  final inner = label.isEmpty
      ? RichText(url)
      : depth >= 3
      ? RichText(label)
      : parseInlineMarkdown(label, depth: depth + 1);
  return RichText(inner.text, [
    if (inner.text.isNotEmpty)
      StyleSpan(TextStyleKind.link, 0, inner.length, detail: url),
    ...inner.spans.where((span) => span.style != TextStyleKind.link),
  ]);
}

sealed class _Item {}

final class _Chunk extends _Item {
  _Chunk(this.text);

  final RichText text;
}

final class _Delimiter extends _Item {
  _Delimiter(
    this.char,
    this.count, {
    required this.canOpen,
    required this.canClose,
  }) : run = count;

  final String char;

  /// How many there were.
  final int run;

  /// Characters not used by a pair yet; they are printed as they are.
  int count;
  final bool canOpen;
  final bool canClose;

  /// Whether the text between this and [closer] can be a style. Where one of
  /// them could both begin and end something, one sign does not go with two, so
  /// that `**/*.dart` stays, and bold text can stand in italic text.
  bool pairsWith(_Delimiter closer) =>
      !(canOpen && canClose || closer.canOpen && closer.canClose) ||
      run + closer.run != 3;

  /// Styles that start after this run and end before it.
  final List<TextStyleKind> opens = [];
  final List<TextStyleKind> closes = [];
}

_Delimiter _delimiter(String source, int start, int run) {
  final before = start == 0 ? ' ' : source[start - 1];
  final after = start + run >= source.length ? ' ' : source[start + run];
  bool isSpace(String c) => c.trim().isEmpty;
  bool isMark(String c) => !isSpace(c) && !_isWord(c);
  final left =
      !isSpace(after) && (!isMark(after) || isSpace(before) || isMark(before));
  final right =
      !isSpace(before) && (!isMark(before) || isSpace(after) || isMark(after));
  final underscore = source[start] == '_';
  final loose = underscore || run < 2
      ? (opens: false, closes: false)
      : _looseFlanks(before, after);
  return _Delimiter(
    source[start],
    run,
    // An underscore inside a word, as in snake_case, is not formatting.
    canOpen: underscore
        ? left && (!right || isMark(before))
        : left || loose.opens,
    canClose: underscore
        ? right && (!left || isMark(after))
        : right || loose.closes,
  );
}

/// Whether two or more signs between [before] and [after] can begin or end a
/// style although the rule of CommonMark says no.
///
/// That rule tells the beginning from the end by the spaces around words, and
/// Chinese, Japanese and Korean have none: in `**注意：**请` the second pair
/// stands between a mark and a letter, and would begin something. Between ASCII
/// characters this only changes what follows the mark at the end of a phrase, as
/// in `**Note:**text`, so that `(x+1)**2` and `f(**a)` stay what they are.
({bool opens, bool closes}) _looseFlanks(String before, String after) {
  final around = '$before$after';
  final isForeign = _foreign.hasMatch(around);
  final hasSpace = before.trim().isEmpty || after.trim().isEmpty;
  return switch ((_isWord(before), _isWord(after))) {
    (true, false) when !hasSpace => (
      opens: isForeign && !_closing.hasMatch(after),
      closes: false,
    ),
    (false, true) when !hasSpace => (
      opens: false,
      closes:
          (isForeign || _endOfPhrase.hasMatch(around)) &&
          !_opening.hasMatch(before),
    ),
    _ => (opens: false, closes: false),
  };
}

final _opening = RegExp(r'[\p{Ps}\p{Pi}]', unicode: true);
final _closing = RegExp(r'[\p{Pe}\p{Pf}]', unicode: true);
final _foreign = RegExp(r'[^\x00-\x7f]');
final _endOfPhrase = RegExp(r'^(?:[:;!?]|[.,][a-zA-Z])');

bool _isWord(String char) {
  final unit = char.codeUnitAt(0);
  // Half of a surrogate pair, mostly emoji: treated as punctuation.
  if (unit >= 0xd800 && unit <= 0xdfff) return false;
  return _wordChar.hasMatch(char);
}

/// Pairs closing runs with the nearest opening run of the same character.
void _match(List<_Item> items) {
  final open = <_Delimiter>[];
  for (final item in items) {
    if (item is! _Delimiter) continue;
    if (item.canClose) {
      // Looking further back than this would make hostile input quadratic.
      var i = open.length - 1;
      while (item.count > 0 && i >= 0 && i >= open.length - 32) {
        final opener = open[i];
        final pairs = item.char == '~' || item.char == '|' ? 2 : 1;
        if (opener.char != item.char ||
            opener.count < pairs ||
            item.count < pairs ||
            !opener.pairsWith(item)) {
          i--;
          continue;
        }
        final use = opener.count >= 2 && item.count >= 2 ? 2 : 1;
        final style = switch (item.char) {
          '~' => TextStyleKind.strikethrough,
          '|' => TextStyleKind.spoiler,
          _ when use == 2 => TextStyleKind.bold,
          _ => TextStyleKind.italic,
        };
        opener.count -= use;
        item.count -= use;
        opener.opens.add(style);
        item.closes.add(style);
        // What was opened in between can no longer be closed.
        open.length = opener.count > 0 ? i + 1 : i;
        i = open.length - 1;
      }
    }
    if (item.canOpen && item.count > 0) open.add(item);
  }
}

RichText _render(List<_Item> items) {
  final out = RichBuilder();
  final starts = <(TextStyleKind, int)>[];
  for (final item in items) {
    switch (item) {
      case _Chunk():
        out.add(item.text);
      case _Delimiter():
        for (final style in item.closes) {
          final i = starts.lastIndexWhere((open) => open.$1 == style);
          if (i >= 0) out.mark(style, starts.removeAt(i).$2);
        }
        out.write(item.char * item.count);
        // Pairs were made from the inside out.
        for (final style in item.opens.reversed) {
          starts.add((style, out.length));
        }
    }
  }
  return out.build();
}
