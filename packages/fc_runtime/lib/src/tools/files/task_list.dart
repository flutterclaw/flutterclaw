import 'dart:convert';

/// Whether [after] is [before] with nothing done to it but lines taken away or
/// ticked off, `[ ]` to `[x]`. Blank lines and blanks at the end do not count.
bool isTickedOff(String before, String after) {
  final old = _linesOf(before).iterator;
  for (final line in _linesOf(after)) {
    do {
      if (!old.moveNext()) return false;
    } while (line != old.current && !_isTicked(old.current, line));
  }
  return true;
}

Iterable<String> _linesOf(String text) => const LineSplitter()
    .convert(text)
    .map((line) => line.trimRight())
    .where((line) => line.isNotEmpty);

/// A box at the beginning of a list item.
final RegExp _open = RegExp(r'^(\s*(?:[-*+]|\d+[.)])\s+)\[ \](?=\s|$)');

bool _isTicked(String before, String after) {
  final box = _open.firstMatch(before);
  if (box == null) return false;
  final rest = before.substring(box.end);
  return after == '${box[1]}[x]$rest' || after == '${box[1]}[X]$rest';
}
