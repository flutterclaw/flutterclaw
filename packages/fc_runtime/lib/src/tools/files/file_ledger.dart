import 'package:crypto/crypto.dart';

/// Which files the model has seen in a session, and in which version, so that
/// it cannot overwrite something it does not know.
final class FileLedger {
  static const int _limit = 500;

  final Map<String, _Seen> _files = {};

  /// The versions that were written in the turn [_turn], by path.
  final Map<String, String> _ofTurn = {};
  String? _turn;

  /// Records that lines [first] to [last] (inclusive, from 1) of a file with
  /// [lineCount] lines were shown, [parts] of them not as a whole.
  void sawLines(
    String path,
    List<int> content, {
    required int first,
    required int last,
    required int lineCount,
    List<SeenPart> parts = const [],
  }) {
    final version = _versionOf(content);
    final known = _files.remove(path);
    final seen = known != null && known.version == version
        ? known
        : _Seen(version);
    var next = first;
    for (final part in parts) {
      seen.lines.add(next, part.line - 1);
      next = part.line + 1;
      final columns = seen.parts[part.line] ??= _Ranges();
      columns.add(part.from, part.to);
      if (!columns.covers(part.length)) continue;
      seen.lines.add(part.line, part.line);
      seen.parts.remove(part.line);
    }
    seen.lines.add(next, last);
    if (lineCount == 0) seen.lines.add(1, 1);
    seen.isComplete = seen.isComplete || seen.lines.covers(lineCount);
    _files[path] = seen;
    if (_files.length > _limit) _files.remove(_files.keys.first);
  }

  /// Records that the model wrote the whole file.
  void wrote(String path, List<int> content) {
    _files.remove(path);
    _files[path] = _Seen(_versionOf(content))..isComplete = true;
  }

  void wroteInTurn(String? turnId, String path, List<int> content) {
    if (turnId != _turn) _ofTurn.clear();
    _turn = turnId;
    _ofTurn[path] = _versionOf(content);
  }

  /// Whether the file says what was written into it earlier in the same turn.
  bool isOfTurn(String? turnId, String path, List<int> content) =>
      turnId != null && turnId == _turn && _ofTurn[path] == _versionOf(content);

  void forget(String path) => _files.remove(path);

  /// Whether the model has seen all of the file as it is now.
  bool knows(String path, List<int> content) {
    final seen = _files[path];
    return seen != null &&
        seen.isComplete &&
        seen.version == _versionOf(content);
  }

  /// Where the model has to go on reading to know all of the file, if it has
  /// begun with this version of it.
  ({int line, int column})? nextToRead(String path, List<int> content) {
    final seen = _files[path];
    if (seen == null ||
        seen.isComplete ||
        seen.version != _versionOf(content)) {
      return null;
    }
    final line = seen.lines.firstGap;
    return (line: line, column: seen.parts[line]?.firstGap ?? 1);
  }

  /// Whether the model saw an earlier version.
  bool knewOtherVersion(String path, List<int> content) {
    final seen = _files[path];
    return seen != null && seen.version != _versionOf(content);
  }

  static String _versionOf(List<int> content) =>
      sha256.convert(content).toString();
}

/// The characters [from] to [to] (inclusive, from 1) of a [line] that has
/// [length] of them.
typedef SeenPart = ({int line, int from, int to, int length});

final class _Seen {
  _Seen(this.version);

  final String version;
  bool isComplete = false;

  /// Lines that were shown as a whole.
  final _Ranges lines = _Ranges();

  /// What was shown of other lines, by line.
  final Map<int, _Ranges> parts = {};
}

/// Disjoint ranges of numbers from 1 on, sorted.
final class _Ranges {
  List<(int, int)> _ranges = [];

  /// The first number that is in none of them.
  int get firstGap =>
      _ranges.isEmpty || _ranges.first.$1 > 1 ? 1 : _ranges.first.$2 + 1;

  void add(int first, int last) {
    if (last < first) return;
    final all = [..._ranges, (first, last)]..sort((a, b) => a.$1 - b.$1);
    final merged = <(int, int)>[];
    for (final range in all) {
      if (merged.isNotEmpty && range.$1 <= merged.last.$2 + 1) {
        final previous = merged.removeLast();
        merged.add((
          previous.$1,
          range.$2 > previous.$2 ? range.$2 : previous.$2,
        ));
      } else {
        merged.add(range);
      }
    }
    _ranges = merged;
  }

  /// Whether all numbers up to [count] are in one of them.
  bool covers(int count) => _ranges.isNotEmpty && firstGap > count;
}
