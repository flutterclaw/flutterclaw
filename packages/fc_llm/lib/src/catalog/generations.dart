/// The models that a newer one has taken the place of, by id.
///
/// No provider says so, and few say when a model came out. So a model only counts
/// as older when the list has one of the same name with a higher version, such as
/// Claude Opus 5.6 for Claude Opus 5.5, and has it first: lists begin with what is
/// new. A model whose name tells nothing is never called old.
Set<String> olderModels(Iterable<({String id, String name})> models) {
  final seen = <String, List<_Version>>{};
  final older = <String>{};
  for (final (:id, :name) in models) {
    final (family, version) = _read(name);
    if (version.isEmpty) continue;
    final before = seen[family] ??= [];
    if (before.any((other) => _isHigher(other, version))) older.add(id);
    before.add(version);
  }
  return older;
}

/// The numbers in a name, each with its parts: `[[4, 1], [1214]]` for "V4.1 Flash
/// 1214".
typedef _Version = List<List<int>>;

/// What stays the same from one version of a model to the next, and the numbers
/// that change.
(String, _Version) _read(String name) {
  final words = name
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9.]+'))
      .where((word) => word.isNotEmpty && word != 'latest');
  final family = <String>[];
  final version = <List<int>>[];
  var followsNumber = false;
  for (final word in words) {
    final match = _numbered.firstMatch(word);
    if (match == null) {
      // Also a size, as in 120b: a larger model is not a newer one.
      family.add(word);
      followsNumber = false;
      continue;
    }
    final [letters!, digits!] = match.groups(const [1, 2]);
    if (letters.isNotEmpty) family.add(letters);
    final parts = digits.split('.').map(int.parse).toList();
    // "claude-opus-5-6" is version 5.6, and "1214" after it would be a day.
    if (followsNumber && letters.isEmpty && digits.length <= 2) {
      version.last.addAll(parts);
    } else {
      version.add(parts);
    }
    followsNumber = true;
  }
  return (family.join(' '), version);
}

final RegExp _numbered = RegExp(r'^([a-z]*)(\d{1,9}(?:\.\d{1,9})*)$');

/// Whether [a] is a higher version than [b]. A name that only says more, such as
/// the day after the version, is another name and not a newer model.
bool _isHigher(_Version a, _Version b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    for (var j = 0; j < a[i].length || j < b[i].length; j++) {
      final left = a[i].elementAtOrNull(j) ?? 0;
      final right = b[i].elementAtOrNull(j) ?? 0;
      if (left != right) return left > right;
    }
  }
  return false;
}
