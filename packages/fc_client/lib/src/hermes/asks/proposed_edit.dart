import 'dart:math';

import 'package:fc_core/fc_core.dart';

/// What a Hermes server is asked to let an agent write into files, as the event
/// or the state of a chat has it in [raw]. Null when it is about no files.
({String path, String diff})? proposedEditOf(JsonMap raw) {
  final edit = raw.object('edit');
  final listed = raw['edit_changes'];
  final changes = [
    // Several files have a list of their own. Then `edit` has the patch in
    // place of their texts.
    if (listed case final List<Object?> all)
      for (final change in all)
        if (change case [
          final String path,
          final String? before,
          final String? after,
        ])
          (path: path, before: before, after: after ?? ''),
  ];
  // A list that is not understood whole would hide a change. The patch has all.
  if (listed is List && changes.length != listed.length) changes.clear();
  if (changes.isEmpty) {
    final after = edit?.str('new_text');
    if (edit == null || after == null) return null;
    final path = edit.str('path') ?? '';
    changes.add((path: path, before: edit.str('old_text'), after: after));
  }
  return (
    path:
        edit?.text('path') ??
        [for (final change in changes) change.path].join(', '),
    diff: [
      for (final (:path, :before, :after) in changes)
        _diffOf(path, before, after),
    ].join(),
  );
}

/// The change as a unified diff with one part: everything from the first to the
/// last line that differs. So nothing that is written can be missing in it.
String _diffOf(String path, String? before, String after) {
  final old = before?.split('\n') ?? const [];
  final next = after.split('\n');
  final shorter = min(old.length, next.length);
  var start = 0;
  while (start < shorter && old[start] == next[start]) {
    start++;
  }
  var end = 0;
  while (end < shorter - start &&
      old[old.length - 1 - end] == next[next.length - 1 - end]) {
    end++;
  }
  final from = max(0, start - _around);
  final rest = min(end, _around);
  final (oldEnd, nextEnd) = (old.length - end, next.length - end);
  // A line break in a name must not look like a line of the change.
  final name = path.replaceAll(RegExp(r'[\r\n]'), '⏎');
  return [
    before == null ? '--- /dev/null' : '--- a/$name',
    '+++ b/$name',
    '@@ -${_span(from, oldEnd + rest)} +${_span(from, nextEnd + rest)} @@',
    for (final line in old.getRange(from, start)) ' $line',
    for (final line in old.getRange(start, oldEnd)) '-$line',
    for (final line in next.getRange(start, nextEnd)) '+$line',
    for (final line in old.getRange(oldEnd, oldEnd + rest)) ' $line',
    '',
  ].join('\n');
}

/// How many lines around the change are shown.
const int _around = 3;

String _span(int from, int to) =>
    '${from == to ? from : from + 1},${to - from}';
