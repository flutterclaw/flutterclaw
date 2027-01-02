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
    String? callId,
  }) {
    final version = _versionOf(content);
    final known = _files.remove(path);
    final seen = known != null && known.version == version
        ? known
        : _Seen(version);
    seen.add((
      callId: callId,
      first: first,
      last: last,
      lineCount: lineCount,
      parts: parts,
    ));
    _files[path] = seen;
    if (_files.length > _limit) _files.remove(_files.keys.first);
  }

  /// Records that the model wrote the whole file, or changed one that it knew.
  void wrote(
    String path,
    List<int> content, {
    String? callId,
    bool isChange = false,
  }) {
    final before = _files.remove(path);
    _files[path] = _Seen(_versionOf(content))
      ..isComplete = true
      ..from = {callId, if (isChange) ...?before?.from};
  }

  /// Forgets what the model saw in calls whose results it cannot read any more.
  /// That it knew a version stays, to tell it of changes.
  void keepOnly(bool Function(String? callId) isWhole) {
    for (final MapEntry(key: path, value: seen) in _files.entries.toList()) {
      if (seen.from.every(isWhole)) continue;
      final rest = _Seen(seen.version);
      seen.views.where((view) => isWhole(view.callId)).forEach(rest.add);
      _files[path] = rest;
    }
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
    final column = seen.parts[line]?.firstGap ?? 1;
    return line == 1 && column == 1 ? null : (line: line, column: column);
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

typedef _View = ({
  String? callId,
  int first,
  int last,
  int lineCount,
  List<SeenPart> parts,
});

final class _Seen {
  _Seen(this.version);

  final String version;
  bool isComplete = false;

  /// The calls it is known from.
  Set<String?> from = {};
  final List<_View> views = [];

  void add(_View view) {
    final (:callId, :first, :last, :lineCount, parts: shown) = view;
    // The result of a repeated call only says that it is the same, so the model
    // knows these lines from the first one alone.
    if (views.any((other) => _isSame(other, view))) return;
    views.add(view);
    from.add(callId);
    var next = first;
    for (final part in shown) {
      lines.add(next, part.line - 1);
      next = part.line + 1;
      final columns = parts[part.line] ??= _Ranges();
      columns.add(part.from, part.to);
      if (!columns.covers(part.length)) continue;
      lines.add(part.line, part.line);
      parts.remove(part.line);
    }
    lines.add(next, last);
    if (lineCount == 0) lines.add(1, 1);
    isComplete = isComplete || lines.covers(lineCount);
  }

  static bool _isSame(_View a, _View b) =>
      a.first == b.first &&
      a.last == b.last &&
      a.parts.length == b.parts.length &&
      a.parts.indexed.every((part) => part.$2 == b.parts[part.$1]);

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
