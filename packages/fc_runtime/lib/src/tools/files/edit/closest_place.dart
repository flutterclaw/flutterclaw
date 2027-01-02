import 'match_strategies.dart';
import 'similarity.dart';

/// The lines at which [spans] begin.
String locations(String content, List<Span> spans) {
  final out = [
    for (final (start, _) in spans.take(5))
      '  line ${_lineAt(content, start)}: ${_lineText(content, start)}',
    if (spans.length > 5) '  and ${spans.length - 5} more',
  ];
  return out.join('\n');
}

int _lineAt(String content, int offset) =>
    '\n'.allMatches(content.substring(0, offset)).length + 1;

String _lineText(String content, int offset) {
  final start = offset == 0 ? 0 : content.lastIndexOf('\n', offset - 1) + 1;
  final end = content.indexOf('\n', offset);
  final line = content.substring(start, end < 0 ? content.length : end).trim();
  return line.length <= 80 ? line : '${line.substring(0, 80)}…';
}

/// Says that [oldText] is not there, and points to the lines that the model
/// probably meant.
String notFound(String content, String oldText) {
  const message = 'old_string was not found in the file.';
  final wanted = oldText
      .split('\n')
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => '');
  final lines = content.split('\n');
  var best = -1;
  var bestScore = 0.6;
  final work = SimilarityWork();
  if (wanted.length <= 400 && lines.length <= 5000) {
    for (final (index, line) in lines.indexed) {
      final text = line.trim();
      if (text.length < 3 || text.length > 400) continue;
      final score = similarity(text, wanted, work: work);
      if (score > bestScore) {
        best = index;
        bestScore = score;
      }
    }
  }
  if (best < 0) {
    return '$message Read the file again and copy the text from it.';
  }
  final from = best < 2 ? 0 : best - 2;
  final height = oldText.split('\n').length.clamp(1, 12);
  final to = best + height + 2 > lines.length
      ? lines.length
      : best + height + 2;
  return [
    '$message The closest place is:',
    for (var i = from; i < to; i++) '${i + 1}|${lines[i]}',
    'If this is what you want to change, copy the text from the file, without '
        'the line numbers.',
  ].join('\n');
}
