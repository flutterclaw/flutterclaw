import 'dart:math';

import '../shared/text.dart';

/// Below this a line says nothing any more.
const int _shortest = 40;

/// What begins an item of a list, or a heading.
final RegExp _itemStart = RegExp(r'([-*•–+]|\d+[.)]|#{1,6})\s|\*\*|__');

/// [text] in at most [room] characters, with the beginning of each line instead
/// of the beginning of the whole: what was told is mostly a list, and whoever
/// must not repeat it needs all headings more than the first story.
String startsOfLines(String text, int room) {
  if (charCount(text) <= room) return text;
  final lines = <String>[];
  final starts = <String>[];
  var isAfterGap = true;
  for (final line in text.split('\n').map((line) => line.trim())) {
    if (line.isNotEmpty) {
      lines.add(line);
      if (isAfterGap || line.startsWith(_itemStart)) starts.add(line);
    }
    isAfterGap = line.isEmpty;
  }
  final most = max(1, room ~/ _shortest);
  final wanted = lines.length <= most ? lines : starts;
  final kept = [
    ...wanted.take(most),
    if (wanted.length > most) '… (${wanted.length - most} more)',
  ];
  // Short lines leave their room to the long ones.
  var left = room - kept.length;
  var longest = left;
  final byLength = [...kept]..sort((a, b) => a.length.compareTo(b.length));
  for (final (index, line) in byLength.indexed) {
    longest = left ~/ (kept.length - index);
    if (line.length > longest) break;
    left -= line.length;
  }
  return [for (final line in kept) shorten(line, longest)].join('\n');
}
