/// What a line of a patch does.
enum DiffKind { same, added, removed, place }

typedef DiffLine = ({DiffKind kind, String text});

/// The changes to one file.
final class DiffFile {
  DiffFile(this.name);

  /// Empty if the patch does not say it.
  final String name;
  final lines = <DiffLine>[];
  var added = 0;
  var removed = 0;

  void _add(DiffKind kind, String text) {
    lines.add((kind: kind, text: text));
    if (kind == DiffKind.added) added++;
    if (kind == DiffKind.removed) removed++;
  }
}

final _place = RegExp(r'^@@+ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@+ ?(.*)$');

/// Reads a unified patch, with or without the headers of git. Text that is none
/// is taken as lines without a change.
List<DiffFile> readDiff(String patch) {
  final files = <DiffFile>[];
  String? before;
  // How many lines the current part still has. Inside of it a line that begins
  // with "---" is a removed line, not a header.
  var old = 0;
  var fresh = 0;
  var counted = false;

  DiffFile file() {
    if (files.isEmpty) files.add(DiffFile(''));
    return files.last;
  }

  final lines = patch.split(RegExp('\r?\n'));
  if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
  for (final line in lines) {
    final inside = !counted || old > 0 || fresh > 0;
    if (old <= 0 && fresh <= 0) {
      if (line.startsWith('--- ')) {
        before = _name(line);
        continue;
      }
      if (line.startsWith('+++ ')) {
        final name = _name(line);
        files.add(DiffFile(name == '/dev/null' ? before ?? '' : name));
        counted = true;
        continue;
      }
      if (_isHeader(line)) continue;
    }
    if (_place.firstMatch(line) case final match?) {
      counted = true;
      old = int.parse(match[2] ?? '1');
      fresh = int.parse(match[4] ?? '1');
      final current = file();
      final where = match[5]!.trim();
      if (current.lines.isNotEmpty || where.isNotEmpty) {
        current._add(DiffKind.place, where);
      }
      continue;
    }
    if (!inside || line.startsWith(r'\ No newline')) continue;
    if (line.startsWith('+')) {
      fresh--;
      file()._add(DiffKind.added, line.substring(1));
    } else if (line.startsWith('-')) {
      old--;
      file()._add(DiffKind.removed, line.substring(1));
    } else {
      old--;
      fresh--;
      file()._add(
        DiffKind.same,
        line.startsWith(' ') ? line.substring(1) : line,
      );
    }
  }
  return files;
}

bool _isHeader(String line) => const [
  'diff --git ',
  'index ',
  'new file mode ',
  'deleted file mode ',
  'old mode ',
  'new mode ',
  'similarity index ',
  'rename from ',
  'rename to ',
  'Binary files ',
].any(line.startsWith);

String _name(String header) {
  // A time may follow after a tab.
  final name = header.substring(4).split('\t').first.trim();
  return name.startsWith('a/') || name.startsWith('b/')
      ? name.substring(2)
      : name;
}
