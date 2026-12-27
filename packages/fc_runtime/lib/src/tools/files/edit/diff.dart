import 'package:fc_core/fc_core.dart' show Phrases;

import '../../text_window.dart';

/// A unified diff of two texts, with three lines of context.
///
/// Returns an empty string when they are the same. After [maxLines] lines it is
/// cut, and one more line says how many are missing.
String unifiedDiff(
  String before,
  String after, {
  required String path,
  int maxLines = 400,
  Phrases say = const Phrases(),
}) {
  if (before == after) return '';
  final a = before.isEmpty ? const <String>[] : before.split('\n');
  final b = after.isEmpty ? const <String>[] : after.split('\n');
  final steps = _steps(a, b);
  final out = <String>['--- a/$path', '+++ b/$path'];
  const context = 3;
  var index = 0;
  while (index < steps.length) {
    if (steps[index].kind == ' ') {
      index++;
      continue;
    }
    // A hunk ends where more than twice the context is unchanged.
    final from = index < context ? 0 : index - context;
    var last = index;
    var end = index + 1;
    while (end < steps.length && end - last <= 2 * context) {
      if (steps[end].kind != ' ') last = end;
      end++;
    }
    final to = last + context + 1 > steps.length
        ? steps.length
        : last + context + 1;
    final hunk = steps.sublist(from, to);
    final aCount = hunk.where((step) => step.kind != '+').length;
    final bCount = hunk.where((step) => step.kind != '-').length;
    out.add(
      '@@ -${aCount == 0 ? hunk.first.a : hunk.first.a + 1},$aCount '
      '+${bCount == 0 ? hunk.first.b : hunk.first.b + 1},$bCount @@',
    );
    for (final step in hunk) {
      out.add('${step.kind}${step.kind == '+' ? b[step.b] : a[step.a]}');
    }
    index = to;
  }
  return shortDiff(out.join('\n'), maxLines: maxLines, say: say);
}

/// [diff] with at most [maxLines] lines and [maxLength] characters, and with a
/// last line that says how much is missing, which always begins with `…` or ends
/// with `… (…)`.
String shortDiff(
  String diff, {
  int maxLines = 400,
  int maxLength = 100000,
  Phrases say = const Phrases(),
}) {
  final lines = diff.split('\n');
  final kept = <String>[];
  var length = 0;
  for (final line in lines.take(maxLines)) {
    final room = maxLength - length;
    if (line.length > room) {
      // One endless line would otherwise hide all of the change.
      if (kept.length < 4 && room > 100) {
        final start = safeHead(line, room);
        kept.add(
          '$start… (${say('{count} characters left out', {'count': line.length - start.length})})',
        );
      }
      break;
    }
    kept.add(line);
    length += line.length + 1;
  }
  final missing = lines.length - kept.length;
  if (missing == 0) return kept.join('\n');
  return [
    ...kept,
    '… ${say('Lines left out: {count}', {'count': missing})}',
  ].join('\n');
}

typedef _Step = ({String kind, int a, int b});

/// Unchanged, removed and added lines in order.
List<_Step> _steps(List<String> a, List<String> b) {
  var head = 0;
  while (head < a.length && head < b.length && a[head] == b[head]) {
    head++;
  }
  var tail = 0;
  while (tail < a.length - head &&
      tail < b.length - head &&
      a[a.length - 1 - tail] == b[b.length - 1 - tail]) {
    tail++;
  }
  final rows = a.length - head - tail;
  final columns = b.length - head - tail;
  final steps = <_Step>[for (var i = 0; i < head; i++) (kind: ' ', a: i, b: i)];
  // Above this size the middle is shown as replaced as a whole.
  if (rows * columns > 4000000) {
    for (var i = 0; i < rows; i++) {
      steps.add((kind: '-', a: head + i, b: head));
    }
    for (var j = 0; j < columns; j++) {
      steps.add((kind: '+', a: head + rows, b: head + j));
    }
  } else {
    final lengths = List.generate(
      rows + 1,
      (_) => List.filled(columns + 1, 0),
      growable: false,
    );
    for (var i = rows - 1; i >= 0; i--) {
      for (var j = columns - 1; j >= 0; j--) {
        lengths[i][j] = a[head + i] == b[head + j]
            ? lengths[i + 1][j + 1] + 1
            : lengths[i + 1][j] >= lengths[i][j + 1]
            ? lengths[i + 1][j]
            : lengths[i][j + 1];
      }
    }
    var i = 0;
    var j = 0;
    while (i < rows || j < columns) {
      if (i < rows && j < columns && a[head + i] == b[head + j]) {
        steps.add((kind: ' ', a: head + i++, b: head + j++));
      } else if (i < rows &&
          (j == columns || lengths[i + 1][j] >= lengths[i][j + 1])) {
        steps.add((kind: '-', a: head + i++, b: head + j));
      } else {
        steps.add((kind: '+', a: head + i, b: head + j++));
      }
    }
  }
  for (var k = tail; k > 0; k--) {
    steps.add((kind: ' ', a: a.length - k, b: b.length - k));
  }
  return steps;
}
