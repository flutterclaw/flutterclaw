import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// Remembers the ids of things that cannot be derived from the rows of the
/// machine.
///
/// Most ids follow from what the machine stores: the submission id of a message,
/// or the calls of the tools. Some do not. A turn that nobody typed is known by
/// its turn id while it runs, and by the number of its first row afterwards; a
/// page can begin in the middle of a turn, whose start is only seen later. What
/// was on the screen under one id must not come back under another, so the book
/// says which id a row had.
final class KeyBook {
  KeyBook();

  /// What [toJson] returned.
  KeyBook.fromJson(JsonMap? json) {
    for (final (name, map) in [
      ('messages', _messages),
      ('stretches', _stretches),
      ('steps', _steps),
      ('replies', _replies),
    ]) {
      for (final MapEntry(:key, :value)
          in (json?.object(name) ?? const {}).entries) {
        final row = int.tryParse(key);
        if (row != null && value is String) map[row] = value;
      }
    }
    for (final MapEntry(:key, :value)
        in (json?.object('names') ?? const {}).entries) {
      if (value is String) _names[key] = value;
    }
  }

  /// By number of the row.
  final Map<int, String> _messages = {};
  final Map<int, String> _stretches = {};
  final Map<int, String> _steps = {};
  final Map<int, String> _replies = {};

  /// Other names of a message, such as the submission id the server made up for
  /// a note, with the one it has here.
  final Map<String, String> _names = {};

  String? messageOf(int? row) => row == null ? null : _messages[row];
  String? stretchOf(int? row) => row == null ? null : _stretches[row];
  String? stepOf(int? row) => row == null ? null : _steps[row];

  /// The turn whose reply a row was.
  String? replyOf(int? row) => row == null ? null : _replies[row];

  /// The name under which [name] is shown.
  String nameOf(String name) => _names[name] ?? name;

  void setMessage(int row, String id) => _messages[row] = id;
  void setStretch(int row, String key) => _stretches[row] = key;
  void setStep(int row, String id) => _steps[row] = id;
  void setReply(int row, String turn) => _replies[row] = turn;

  void setName(String name, String id) {
    if (name != id) _names[name] = id;
  }

  /// The turn that the stretch [key] was shown as a part of.
  String? turnOf(String key) => _names['$key/'];
  void setTurn(String key, String turn) => _names['$key/'] = turn;

  /// What concerns [rows] and what comes after them, to be remembered with them.
  /// A summary has a higher number than the rows behind it.
  JsonMap toJson(List<HermesMessage> rows) {
    final first = rows.map((row) => row.rowId).nonNulls.minOrNull ?? 0;
    return {
      for (final (name, map) in [
        ('messages', _messages),
        ('stretches', _stretches),
        ('steps', _steps),
        ('replies', _replies),
      ])
        if (map.keys.any((row) => row >= first))
          name: {
            for (final MapEntry(:key, :value) in map.entries)
              if (key >= first) '$key': value,
          },
      if (_names.isNotEmpty) 'names': {..._names},
    };
  }
}
