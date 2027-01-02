import 'match_strategies.dart';

/// Whether [region], lines of a file that resemble [oldText], are the lines that
/// [newText] is about.
///
/// What is alike says where a change belongs, and not which entry of a list is
/// meant: another date, amount or name is another entry. So the numbers are the
/// same, and so is every line that [newText] does not repeat.
bool isMeantBlock(String region, String oldText, String newText) {
  if (_figuresOf(region) != _figuresOf(oldText)) return false;
  final there = region.split('\n');
  final repeated = _repeatedLines(oldText, newText);
  return oldText
      .split('\n')
      .indexed
      .every(
        (line) =>
            repeated.containsKey(line.$1) ||
            _wordsOf(there[line.$1]) == _wordsOf(line.$2),
      );
}

/// [fitted], which is [newText] as it is going to be written over [region], with
/// the lines it repeats from [oldText] as the file has them.
String withLinesOfFile(
  String region,
  String oldText,
  String newText,
  String fitted,
) {
  final there = region.split('\n');
  final lines = fitted.split('\n');
  _repeatedLines(oldText, newText).forEach((old, place) {
    lines[place] = there[old];
  });
  return lines.join('\n');
}

/// The lines of [oldText] that [newText] repeats, which only say where the change
/// is, with their places there.
Map<int, int> _repeatedLines(String oldText, String newText) {
  final after = newText.split('\n');
  final places = <int, int>{};
  var next = 0;
  for (final (index, line) in oldText.split('\n').indexed) {
    // A blank line is everywhere.
    final place = line.trim().isEmpty ? -1 : after.indexOf(line, next);
    if (place < 0) continue;
    places[index] = place;
    next = place + 1;
  }
  return places;
}

String _wordsOf(String line) =>
    plainPunctuation(line).text.trim().replaceAll(RegExp(r'\s+'), ' ');

/// The numbers, in the digits of any script.
String _figuresOf(String text) =>
    _figures.allMatches(text).map((match) => match[0]).join(' ');

final RegExp _figures = RegExp(r'\p{Nd}+', unicode: true);
