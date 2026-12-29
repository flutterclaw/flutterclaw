/// The longest description of a change a model gets.
const int maxChangeLength = 8000;

/// The lines of [text] that say something, without the space around them.
String readableLines(String text) => [
  for (final line in text.split('\n'))
    if (line.trim() case final line when line.isNotEmpty) line,
].join('\n');

/// What is new in [after] and what is gone from [before], line by line, or null
/// when a reader would see no difference: the same lines in another order are
/// none. With [filter] only new lines count that contain it, in any capitals.
///
/// Both come from [readableLines].
String? textChanges(String before, String after, {String? filter}) {
  final left = <String, int>{};
  for (final line in _lines(before)) {
    left[line] = (left[line] ?? 0) + 1;
  }
  final added = <String>[];
  for (final line in _lines(after)) {
    final count = left[line] ?? 0;
    if (count > 0) {
      left[line] = count - 1;
    } else {
      added.add(line);
    }
  }
  final gone = <String>[];
  for (final line in _lines(before)) {
    final count = left[line] ?? 0;
    if (count == 0) continue;
    left[line] = count - 1;
    gone.add(line);
  }
  final needle = filter?.toLowerCase();
  if (needle != null) {
    added.retainWhere((line) => line.toLowerCase().contains(needle));
    gone.clear();
  }
  if (added.isEmpty && gone.isEmpty) return null;
  return [
    if (added.isNotEmpty) _part('New:', added),
    if (gone.isNotEmpty) _part('Gone:', gone),
  ].join('\n');
}

List<String> _lines(String text) => text.isEmpty ? const [] : text.split('\n');

/// Half of the room for each part, so that a long one does not hide the other.
String _part(String title, List<String> lines) {
  final out = StringBuffer(title);
  for (final (index, line) in lines.indexed) {
    final room = maxChangeLength ~/ 2 - out.length;
    if (line.length + 3 > room) {
      if (index == 0) out.write('\n${line.substring(0, room - 3)}…');
      out.write('\n(${lines.length - index} more lines)');
      break;
    }
    out.write('\n$line');
  }
  return '$out';
}
