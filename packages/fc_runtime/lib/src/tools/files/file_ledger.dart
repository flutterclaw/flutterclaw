import 'package:crypto/crypto.dart';

/// Which files the model has seen in a session, and in which version, so that
/// it cannot overwrite something it does not know.
final class FileLedger {
  static const int _limit = 500;

  final Map<String, _Seen> _files = {};

  /// Records that lines [first] to [last] (inclusive, from 1) of a file with
  /// [lineCount] lines were shown.
  void sawLines(
    String path,
    List<int> content, {
    required int first,
    required int last,
    required int lineCount,
  }) {
    final version = _versionOf(content);
    final known = _files.remove(path);
    final seen = known != null && known.version == version
        ? known
        : _Seen(version);
    seen.add(first, last);
    if (lineCount == 0) seen.add(1, 1);
    seen.isComplete = seen.isComplete || seen.covers(lineCount);
    _files[path] = seen;
    if (_files.length > _limit) _files.remove(_files.keys.first);
  }

  /// Records that the model wrote the whole file.
  void wrote(String path, List<int> content) {
    _files.remove(path);
    _files[path] = _Seen(_versionOf(content))..isComplete = true;
  }

  void forget(String path) => _files.remove(path);

  /// Whether the model has seen all of the file as it is now.
  bool knows(String path, List<int> content) {
    final seen = _files[path];
    return seen != null &&
        seen.isComplete &&
        seen.version == _versionOf(content);
  }

  /// Whether the model saw an earlier version.
  bool knewOtherVersion(String path, List<int> content) {
    final seen = _files[path];
    return seen != null && seen.version != _versionOf(content);
  }

  static String _versionOf(List<int> content) =>
      sha256.convert(content).toString();
}

final class _Seen {
  _Seen(this.version);

  final String version;
  bool isComplete = false;

  /// Disjoint ranges of lines, sorted.
  List<(int, int)> _ranges = [];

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

  bool covers(int lineCount) =>
      _ranges.isNotEmpty &&
      _ranges.first.$1 <= 1 &&
      _ranges.first.$2 >= lineCount;
}
