import 'replace_text.dart';
import 'text_file.dart';

/// One file operation of a patch.
sealed class PatchStep {
  const PatchStep(this.path);

  final String path;
}

final class AddFile extends PatchStep {
  const AddFile(super.path, this.text);

  final String text;
}

final class UpdateFile extends PatchStep {
  const UpdateFile(super.path, this.hunks, {this.moveTo});

  final List<PatchHunk> hunks;
  final String? moveTo;
}

final class DeleteFile extends PatchStep {
  const DeleteFile(super.path);
}

final class MoveFile extends PatchStep {
  const MoveFile(super.path, this.destination);

  final String destination;
}

final class PatchHunk {
  const PatchHunk(this.lines, {this.hint});

  /// Kind (space, minus or plus) and text of each line.
  final List<(String, String)> lines;

  /// A line above the change, from `@@ … @@`.
  final String? hint;

  String get before => [
    for (final (kind, text) in lines)
      if (kind != '+') text,
  ].join('\n');

  String get after => [
    for (final (kind, text) in lines)
      if (kind != '-') text,
  ].join('\n');

  bool get isInsertion => lines.every((line) => line.$1 == '+');

  bool get changesNothing => before == after;
}

/// A patch that cannot be read or applied.
final class PatchException implements Exception {
  const PatchException(this.message);

  final String message;

  @override
  String toString() => message;
}

final RegExp _begin = RegExp(r'^\*\*\*\s*Begin\s+Patch\s*$');
final RegExp _end = RegExp(r'^\*\*\*\s*End\s+Patch\s*$');
final RegExp _header = RegExp(
  r'^\*\*\*\s*(Update|Add|Delete|Move)\s+File:\s*(.*)$',
);
final RegExp _moveTo = RegExp(r'^\*\*\*\s*Move\s+to:\s*(.+)$');
final RegExp _hint = RegExp(r'^@@\s*(.*?)\s*(?:@@.*)?$');

/// Reads a patch in the V4A format. Markers count only at the start of a line,
/// so text that mentions them does no harm.
List<PatchStep> parseV4a(String patch) {
  final all = patch.replaceAll('\r\n', '\n').split('\n');
  final start = all.indexWhere(_begin.hasMatch) + 1;
  final stop = all.indexWhere(_end.hasMatch, start);
  final lines = all.sublist(start, stop < 0 ? all.length : stop);

  final steps = <PatchStep>[];
  var index = 0;
  while (index < lines.length) {
    final header = _header.firstMatch(lines[index]);
    if (header == null) {
      if (lines[index].trim().isNotEmpty) {
        throw PatchException(
          'Line ${index + 1} of the patch belongs to no file. Start each file '
          'with "*** Update File: path", "*** Add File: path", '
          '"*** Delete File: path" or "*** Move File: from -> to".',
        );
      }
      index++;
      continue;
    }
    index++;
    final path = header[2]!.trim();
    if (path.isEmpty) throw const PatchException('A file has no path.');
    final body = <String>[];
    while (index < lines.length && !_header.hasMatch(lines[index])) {
      body.add(lines[index++]);
    }
    steps.add(switch (header[1]) {
      'Add' => AddFile(path, _addedText(path, body)),
      'Delete' => DeleteFile(path),
      'Move' => _move(path),
      _ => _update(path, body),
    });
  }
  if (steps.isEmpty) {
    throw const PatchException(
      'The patch changes no file. Use the form:\n*** Begin Patch\n'
      '*** Update File: path\n@@ a line above the change @@\n unchanged line\n'
      '-old line\n+new line\n*** End Patch',
    );
  }
  return steps;
}

String _addedText(String path, List<String> body) {
  final lines = <String>[];
  for (final line in body) {
    if (line.startsWith('+')) {
      lines.add(line.substring(1));
    } else if (line.trim().isNotEmpty && !line.startsWith('@@')) {
      throw PatchException(
        'Every line of the new file $path must start with "+".',
      );
    }
  }
  return lines.isEmpty ? '' : '${lines.join('\n')}\n';
}

MoveFile _move(String paths) {
  final arrow = paths.indexOf('->');
  final from = arrow < 0 ? '' : paths.substring(0, arrow).trim();
  final to = arrow < 0 ? '' : paths.substring(arrow + 2).trim();
  if (from.isEmpty || to.isEmpty) {
    throw const PatchException('A move needs "*** Move File: from -> to".');
  }
  return MoveFile(from, to);
}

UpdateFile _update(String path, List<String> body) {
  final hunks = <PatchHunk>[];
  String? moveTo;
  String? hint;
  var lines = <(String, String)>[];
  void finish() {
    // Blank lines before the next header are not part of the file.
    while (lines.isNotEmpty && lines.last == (' ', '')) {
      lines.removeLast();
    }
    if (lines.isNotEmpty) hunks.add(PatchHunk(lines, hint: hint));
    lines = [];
  }

  for (final line in body) {
    final move = _moveTo.firstMatch(line);
    if (move != null) {
      moveTo = move[1]!.trim();
    } else if (line.startsWith('@@')) {
      finish();
      final text = _hint.firstMatch(line)?[1]?.trim() ?? '';
      // Models also write the numbers of a unified diff, which say nothing.
      hint = text.isEmpty || RegExp(r'^-\d+(,\d+)? \+\d+').hasMatch(text)
          ? null
          : text;
    } else if (line.isEmpty) {
      lines.add((' ', ''));
    } else if ('+- '.contains(line[0])) {
      lines.add((line[0], line.substring(1)));
    } else if (!line.startsWith(r'\') && !line.startsWith('***')) {
      lines.add((' ', line));
    }
  }
  finish();
  if (hunks.isEmpty && moveTo == null) {
    throw PatchException('The update of $path has no changes.');
  }
  return UpdateFile(path, hunks, moveTo: moveTo);
}

/// Applies [hunks] in order. Hunks that are already there are skipped. Throws a
/// [PatchException] that names the hunk which does not fit.
TextFile applyHunks(
  TextFile file,
  List<PatchHunk> hunks, {
  required String path,
  void Function(String note)? onNote,
}) {
  var current = file;
  for (final (index, hunk) in hunks.indexed) {
    if (hunk.changesNothing) continue;
    current = hunk.isInsertion
        ? _insert(current, hunk, path)
        : _replace(current, hunk, '$path, change ${index + 1}', onNote);
  }
  return current;
}

TextFile _insert(TextFile file, PatchHunk hunk, String path) {
  final text = file.text;
  final hint = hunk.hint;
  final int at;
  if (hint == null) {
    at = text.length;
  } else {
    final count = hint.allMatches(text).length;
    if (count != 1) {
      throw PatchException(
        '$path: the line "$hint" ${count == 0 ? 'was not found' : 'occurs $count times'}'
        '. Add unchanged lines around the new ones instead.',
      );
    }
    final lineEnd = text.indexOf('\n', text.indexOf(hint));
    at = lineEnd < 0 ? text.length : lineEnd + 1;
  }
  final needsBreak = at > 0 && text[at - 1] != '\n';
  return file.apply([
    TextEdit(at, at, '${needsBreak ? '\n' : ''}${hunk.after}\n'),
  ]);
}

TextFile _replace(
  TextFile file,
  PatchHunk hunk,
  String label,
  void Function(String note)? onNote,
) {
  var outcome = replaceText(file.text, hunk.before, hunk.after);
  if (outcome is NotReplaced && hunk.hint != null) {
    // The hint tells equal places apart.
    final hint = hunk.hint!;
    final at = file.text.indexOf(hint);
    if (at >= 0 && file.text.indexOf(hint, at + 1) < 0) {
      final below = replaceText(
        file.text.substring(at),
        hunk.before,
        hunk.after,
      );
      final first = _firstBelow(file.text, at, hunk, below);
      if (first != null) outcome = first;
    }
  }
  switch (outcome) {
    case Replaced(:final edits, :final notes):
      for (final note in notes) {
        onNote?.call('$label: $note');
      }
      // Deleting whole lines takes their line break along.
      return file.apply([
        for (final edit in edits)
          hunk.after.isEmpty && !hunk.lines.any((line) => line.$1 == '+')
              ? _withBreak(file.text, edit)
              : edit,
      ]);
    case AlreadyReplaced():
      onNote?.call('$label: the new text is there already, nothing changed.');
      return file;
    case NotReplaced(:final reason):
      throw PatchException(
        '$label: ${reason.replaceAll('old_string', 'the text of the change')}',
      );
  }
}

/// The first place below the hint, also when more follow.
Replaced? _firstBelow(
  String text,
  int at,
  PatchHunk hunk,
  ReplaceOutcome below,
) {
  final Replaced? found;
  if (below is Replaced) {
    found = below;
  } else {
    final all = replaceText(
      text.substring(at),
      hunk.before,
      hunk.after,
      replaceAll: true,
    );
    found = all is Replaced ? all : null;
  }
  if (found == null) return null;
  final edit = found.edits.first;
  return Replaced(
    [TextEdit(edit.start + at, edit.end + at, edit.text)],
    strategy: found.strategy,
    notes: found.notes,
  );
}

TextEdit _withBreak(String text, TextEdit edit) {
  if (edit.end < text.length && text[edit.end] == '\n') {
    return TextEdit(edit.start, edit.end + 1, '');
  }
  return edit.start > 0 && text[edit.start - 1] == '\n'
      ? TextEdit(edit.start - 1, edit.end, '')
      : edit;
}
