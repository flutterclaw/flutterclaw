import 'dart:convert';

/// Whether [after] is [before] with nothing done to it but tasks taken away or
/// ticked off, `[ ]` to `[x]`. Blank lines and blanks at the end do not count.
///
/// Whatever stands below a line goes only together with it: a task that stays
/// must not lose a condition such as "but ask me first", nor get what belonged to
/// another one or to a heading. Only a task with a box of its own may leave the
/// line above it. What begins or ends a comment stays, because it keeps the text
/// inside from being a task.
bool isTickedOff(String before, String after) {
  final old = _linesOf(before);
  final isGone = List.filled(old.length, true);
  var at = 0;
  for (final line in _linesOf(after)) {
    while (at < old.length &&
        line.text != old[at].text &&
        !_isTicked(old[at].text, line.text)) {
      at++;
    }
    if (at == old.length) return false;
    isGone[at++] = false;
  }
  // The lines that the next one can stand below.
  final above = <int>[];
  for (final (index, line) in old.indexed) {
    while (above.isNotEmpty && old[above.last].depth >= line.depth) {
      above.removeLast();
    }
    if (above.lastOrNull case final parent?) {
      if (isGone[parent] && !isGone[index]) return false;
      if (isGone[index] &&
          !isGone[parent] &&
          old[parent].depth >= 0 &&
          !_box.hasMatch(line.text)) {
        return false;
      }
    }
    if (isGone[index] && _isMark(line.text)) return false;
    above.add(index);
  }
  return true;
}

/// A line, and how far it stands inside of others. Headings, and lines that
/// introduce what follows, have less than nothing: whatever comes after them is
/// below them.
typedef _Line = ({String text, int depth});

List<_Line> _linesOf(String text) {
  final lines = <_Line>[];
  int? item;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trimRight();
    if (line.isEmpty) {
      item = null;
      continue;
    }
    final indent = _indentOf(line);
    if (_isMark(line)) {
      item = null;
      lines.add((text: line, depth: indent));
      continue;
    }
    if (_item.hasMatch(line)) {
      lines.add((text: line, depth: item = indent));
      continue;
    }
    final heading = _heading.firstMatch(line)?[1]!.length;
    if (heading != null) item = null;
    lines.add((
      text: line,
      depth: switch (item) {
        _ when heading != null => heading - 10,
        // It goes on with the item, also when nobody has moved it in.
        final item? when indent <= item => item + 1,
        null when indent == 0 && line.endsWith(':') => -1,
        _ => indent,
      },
    ));
  }
  return lines;
}

int _indentOf(String line) {
  var width = 0;
  for (final unit in line.codeUnits) {
    if (unit == 0x20) {
      width++;
    } else if (unit == 0x09) {
      width += 4 - width % 4;
    } else {
      break;
    }
  }
  return width;
}

/// Whether [line] begins or ends something that goes over several lines.
bool _isMark(String line) =>
    _fence.hasMatch(line) || line.replaceAll(_comment, '').contains(_open);

final RegExp _heading = RegExp(r'^(#{1,6})(?=\s|$)');
final RegExp _item = RegExp(r'^\s*(?:[-*+]|\d+[.)])(?=\s|$)');
final RegExp _fence = RegExp(r'^\s*(?:```|~~~)');
final RegExp _comment = RegExp('<!--.*?-->');
final RegExp _open = RegExp('<!--|-->');

/// A box at the beginning of a list item, empty or not.
final RegExp _box = RegExp(r'^(\s*(?:[-*+]|\d+[.)])\s+)\[([ xX])\](?=\s|$)');

bool _isTicked(String before, String after) {
  final box = _box.firstMatch(before);
  if (box == null || box[2] != ' ') return false;
  final rest = before.substring(box.end);
  return after == '${box[1]}[x]$rest' || after == '${box[1]}[X]$rest';
}
