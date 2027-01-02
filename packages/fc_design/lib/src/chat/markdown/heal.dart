import 'emphasis.dart';

/// The target of a link whose address has not arrived yet.
const pendingLink = 'fc:pending';

/// Completes the last block of a text that is still arriving, so that it can be
/// parsed as if it ended here: open emphasis and code are closed, a link without
/// its address becomes a link that leads nowhere yet, and what cannot be shown
/// as anything but syntax is left out until more arrives.
String healMarkdown(String source) {
  final table = _healTableHead(source);
  if (table != null) return table;
  final start = _lastParagraph(source);
  if (start == null) return source;
  return source.substring(0, start) + healInline(source.substring(start));
}

final _delimiterRow = RegExp(r'^[ |:\-]+$');
final _blockStart = RegExp(r'^\s*(?:(?:[-+*]|\d{1,9}[.)])\s|#{1,6}\s|\|)');
final _fence = RegExp(r'^\s*(?:[-+*]\s+|\d{1,9}[.)]\s+)*(`{3,}|~{3,})');

/// Shows the first line of a table as its header before the second one says so.
String? _healTableHead(String source) {
  if (!source.trimLeft().startsWith('|')) return null;
  final lines = source.split('\n');
  if (lines.length > 2 ||
      (lines.length == 2 && !_delimiterRow.hasMatch(lines[1]))) {
    return null;
  }
  final cells = _cellCount(lines.first);
  if (cells == 0) return '';
  if (lines.length == 2 && _cellCount(lines[1]) == cells) return null;
  return '${lines.first}\n|${'---|' * cells}';
}

int _cellCount(String row) {
  var text = row.trim();
  if (text.startsWith('|')) text = text.substring(1);
  if (text.endsWith('|') && !text.endsWith(r'\|')) {
    text = text.substring(0, text.length - 1);
  }
  if (text.isEmpty) return 0;
  return RegExp(r'(?<!\\)\|').allMatches(text).length + 1;
}

/// Where the paragraph, cell or item at the end of [source] begins, or null if
/// the end is inside of nested code.
int? _lastParagraph(String source) {
  var start = 0;
  var offset = 0;
  String? open;
  for (final line in source.split('\n')) {
    final fence = _fence.firstMatch(line)?[1];
    if (open != null) {
      if (fence != null && fence[0] == open[0] && fence.length >= open.length) {
        open = null;
        start = offset + line.length;
      }
    } else if (fence != null) {
      open = fence;
    } else if (line.trim().isEmpty) {
      start = offset + line.length;
    } else if (_blockStart.firstMatch(line) case final match?) {
      final row = line.trimLeft().startsWith('|');
      start = offset + (row ? line.lastIndexOf('|') + 1 : match.end);
    }
    offset += line.length + 1;
  }
  return open == null ? start.clamp(0, source.length) : null;
}

/// Does the work of [healMarkdown] for text without blocks.
String healInline(String text) {
  // Openers that wait for their closer, each with where its text begins.
  final open = <({String marker, int at})>[];
  final brackets = <int>[];
  final out = StringBuffer();
  var copied = 0;
  var i = 0;

  String finish(int end) {
    out.write(text.substring(copied, end).trimRight());
    for (final (:marker, at: _) in open.reversed) {
      out.write(marker);
    }
    return out.toString();
  }

  while (i < text.length) {
    switch (text[i]) {
      case r'\':
        if (i + 1 == text.length) return finish(i);
        final next = text[i + 1];
        if (next == '(' || next == '[') {
          final close = text.indexOf(next == '(' ? r'\)' : r'\]', i + 2);
          if (close < 0) return finish(i);
          i = close;
        }
        i += 2;
      case '`':
        final run = _run(text, i);
        final close = _closingRun(text, i + run, run);
        if (close < 0) {
          final rest = text.substring(i + run);
          if (rest.trim().isEmpty) return finish(i);
          // Part of the closing run may be here already.
          final code = rest.replaceFirst(RegExp(r'`+$'), '');
          open.add((marker: '`' * run, at: i));
          out.write(text.substring(copied, i + run));
          out.write(code);
          copied = text.length;
          return finish(text.length);
        }
        i = close + run;
      case r'$':
        final close = _closingDollar(text, i);
        if (close != null) {
          i = close;
        } else if (_looksLikeFormula(text, i)) {
          return finish(i);
        } else {
          i++;
        }
      case '*' || '_' || '~':
        final run = _run(text, i);
        final end = i + run;
        if (end == text.length) {
          // What it means depends on what follows, unless it closes exactly.
          if (!_closesAll(open, text[i], run)) return finish(i);
        }
        _emphasis(open, text, i, end);
        i = end;
      case '!' when i + 1 < text.length && text[i + 1] == '[':
        final end = _linkEnd(text, i + 1);
        if (end == null) return finish(i);
        i = end;
      case '[':
        brackets.add(i);
        i++;
      case ']':
        if (brackets.isEmpty) {
          i++;
          break;
        }
        final start = brackets.removeLast();
        if (i + 1 < text.length && text[i + 1] == '(') {
          final close = _closingParen(text, i + 1);
          if (close < 0) {
            out.write(text.substring(copied, i + 1));
            out.write('($pendingLink)');
            copied = text.length;
            return finish(text.length);
          }
          i = close + 1;
        } else if (i + 1 == text.length && _isLinkText(text, start)) {
          out.write(text.substring(copied, i + 1));
          out.write('($pendingLink)');
          copied = text.length;
          return finish(text.length);
        } else {
          i++;
        }
      case '<':
        final close = text.indexOf('>', i);
        if (close < 0 && _tagStart.hasMatch(text.substring(i))) {
          return finish(i);
        }
        i++;
      default:
        i++;
    }
  }

  for (final start in brackets.reversed) {
    if (!_isLinkText(text, start)) continue;
    if (start + 1 == text.length || text.startsWith('[^', start)) {
      return finish(start);
    }
    // Emphasis that opened inside of the link text closes before its end.
    final inner = [
      for (final entry in open)
        if (entry.at > start) entry,
    ];
    out.write(text.substring(copied).trimRight());
    for (final entry in inner.reversed) {
      out.write(entry.marker);
      open.remove(entry);
    }
    out.write(']($pendingLink)');
    copied = text.length;
    return finish(text.length);
  }
  return finish(text.length);
}

final _tagStart = RegExp(
  r'^<(?:$|/?[a-zA-Z][\w:/.@-]*$|/?[a-zA-Z][\w-]*(?:\s+[\w-]+(?:=\S*)?)+\s*$|!)',
);
final _wordBefore = RegExp(r'[\w\])]$');
final _space = RegExp(r'\s');
final _punctuation = RegExp(r'[\p{P}\p{S}]', unicode: true);

int _run(String text, int start) {
  var end = start;
  while (end < text.length && text[end] == text[start]) {
    end++;
  }
  return end - start;
}

int _closingRun(String text, int from, int length) {
  var i = text.indexOf('`', from);
  while (i >= 0) {
    final run = _run(text, i);
    if (run == length) return i;
    i = text.indexOf('`', i + run);
  }
  return -1;
}

/// Follows the rule of the parser: no space inside next to the signs, and no
/// digit after the second one, so that "$5 and $6" stays money.
int? _closingDollar(String text, int start) {
  final run = _run(text, start);
  if (run > 2 || start + run >= text.length) return null;
  final close = text.indexOf(r'$' * run, start + run);
  if (close <= start + run) return null;
  if (run == 1) {
    if (_space.hasMatch(text[start + 1]) || _space.hasMatch(text[close - 1])) {
      return null;
    }
    final after = close + 1;
    if (after < text.length && '0123456789'.contains(text[after])) return null;
  }
  return close + run;
}

bool _looksLikeFormula(String text, int start) {
  final rest = text.substring(start + 1);
  if (rest.isEmpty || rest.startsWith(r'$')) return true;
  if (_space.hasMatch(rest[0]) || rest.length > 200) return false;
  return RegExp(r'[\\^_{}]').hasMatch(rest) ||
      RegExp(r'^[a-zA-Z]?$').hasMatch(rest);
}

/// The end of `[text](address)` that begins at [start], or null if it has not
/// arrived yet.
int? _linkEnd(String text, int start) {
  final close = text.indexOf(']', start);
  if (close < 0 || close + 1 == text.length) return null;
  if (text[close + 1] != '(') return close + 1;
  final end = _closingParen(text, close + 1);
  return end < 0 ? null : end + 1;
}

int _closingParen(String text, int start) {
  var depth = 0;
  for (var i = start; i < text.length; i++) {
    switch (text[i]) {
      case r'\':
        i++;
      case '(':
        depth++;
      case ')':
        depth--;
        if (depth == 0) return i;
      case '\n':
        return -1;
    }
  }
  return -1;
}

/// Whether the bracket at [start] can open a link: not an index such as
/// `list[0`, and not followed by a space.
bool _isLinkText(String text, int start) {
  if (start > 0 && _wordBefore.hasMatch(text.substring(0, start))) return false;
  return start + 1 >= text.length || !_space.hasMatch(text[start + 1]);
}

bool _closesAll(List<({String marker, int at})> open, String char, int run) {
  var length = 0;
  for (final entry in open.reversed) {
    if (entry.marker[0] != char) return length == run;
    length += entry.marker.length;
    if (length == run) return true;
  }
  return false;
}

/// Opens or closes emphasis for the run of markers from [start] to [end], by the
/// flanking rules of CommonMark and [looseFlanks].
void _emphasis(
  List<({String marker, int at})> open,
  String text,
  int start,
  int end,
) {
  final char = text[start];
  final before = start == 0 ? ' ' : text[start - 1];
  final after = end >= text.length ? ' ' : text[end];
  final spaceBefore = _space.hasMatch(before);
  final spaceAfter = _space.hasMatch(after);
  final punctuationBefore = _punctuation.hasMatch(before);
  final punctuationAfter = _punctuation.hasMatch(after);
  final left =
      !spaceAfter && (!punctuationAfter || spaceBefore || punctuationBefore);
  final right =
      !spaceBefore && (!punctuationBefore || spaceAfter || punctuationAfter);
  final loose = char == '_'
      ? (opens: false, closes: false)
      : looseFlanks(text, start, end);
  final canOpen =
      loose.opens || left && (char != '_' || !right || punctuationBefore);
  final canClose = right && (char != '_' || !left || punctuationAfter);

  var rest = end - start;
  if (canClose || loose.closes) {
    while (rest > 0) {
      final index = open.lastIndexWhere((entry) => entry.marker[0] == char);
      if (index < 0 || open[index].marker.length > rest) break;
      // The parser does not let two signs end what one began either.
      if (!canClose && end - start == 2 && open[index].marker.length == 1) {
        break;
      }
      rest -= open[index].marker.length;
      // What opened after it and never closed was text.
      open.removeRange(index, open.length);
    }
  }
  if (!canOpen || rest == 0) return;
  if (char == '~') {
    if (rest <= 2) open.add((marker: '~' * rest, at: start));
    return;
  }
  if (rest.isOdd) open.add((marker: char, at: start));
  for (; rest >= 2; rest -= 2) {
    open.add((marker: char * 2, at: start));
  }
}
