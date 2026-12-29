import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart';

import '../../app/state/preferences.dart';
import '../../device/error_kind.dart';
import '../../local/this_phone.dart';

final Logger _log = Logger('app.agents');

/// Ends and forgets what this phone has of agents outside of their own folder,
/// once they are deleted: their commands with their home in Linux. None of it is
/// part of a backup, and an agent that is taken back begins without it. The browser
/// belongs to all agents, so its sign-ins stay.
///
/// What did not work is written down and tried again when the agents change, and
/// after the next start. An agent that was deleted a moment before the app ended
/// is noticed then as well.
///
/// An agent can have the id of a deleted one: it is the same, taken back, or a new
/// one with the same name. What holds its work is tried once more when it appears.
/// Later it would be its own work that is lost.
final class DeletedAgents {
  DeletedAgents(
    this._phone, {
    required this._forget,
    required this._notes,
    this._holdsWork = const {},
  });

  static const String setting = 'boot.agents';

  final ThisPhone _phone;

  /// By the name of what is forgotten. Each is done once for an agent, whatever
  /// happens to the others: a new one with the same id must not lose its own.
  final Map<String, Future<void> Function(String agentId)> _forget;

  /// Those of [_forget] with things that nobody can bring back.
  final Set<String> _holdsWork;
  final Preference<String?> _notes;

  /// The ids of all agents.
  Set<String> _known = {};

  /// What is still to be forgotten, by agent.
  final Map<String, Set<String>> _owed = {};
  final Set<String> _inWork = {};
  late final StreamSubscription<Object?> _news;

  void start() {
    _read();
    _news = _phone.agents.all.changes.listen((_) => _review());
    _review();
  }

  void _review() {
    final now = {for (final agent in _phone.agents.all.value) agent.id};
    // There is always one, so an empty list is one that is not known.
    if (now.isEmpty) return;
    _owe(_known.difference(now));
    for (final id in _known.intersection(now)) {
      _owed[id]?.removeAll(_holdsWork);
    }
    _known = now;
    _write();
    for (final id in _owed.keys.toList()) {
      if (_inWork.add(id)) unawaited(_settle(id));
    }
  }

  void _owe(Set<String> ids) {
    for (final id in ids) {
      _owed[id] = _forget.keys.toSet();
    }
  }

  /// All of them are deleted, and none may be seen again. What does not work is
  /// tried again as well.
  Future<void> forgetAll() {
    _owe(_known);
    _known = {};
    return Future.wait([for (final id in _owed.keys.toList()) _settle(id)]);
  }

  Future<void> _settle(String id) async {
    final owed = _owed[id]!;
    try {
      await Future.wait([
        for (final part in owed.toList()) _settlePart(id, part, owed),
      ]);
    } finally {
      _inWork.remove(id);
      if (owed.isEmpty && identical(_owed[id], owed)) _owed.remove(id);
      _write();
    }
  }

  Future<void> _settlePart(String id, String part, Set<String> owed) async {
    try {
      await _forget[part]?.call(id);
      owed.remove(part);
    } on Exception catch (error) {
      _log.warning('Something stays for now: $part, ${kindOf(error)}');
    }
  }

  void _read() {
    final written = _notes.value;
    if (written == null) return;
    try {
      if (jsonDecode(written) case {
        'known': final List<Object?> known,
        'owed': final Map<String, Object?> owed,
      }) {
        _known = known.whereType<String>().toSet();
        for (final MapEntry(key: id, value: parts) in owed.entries) {
          if (parts is List) _owed[id] = parts.whereType<String>().toSet();
        }
      }
    } on FormatException {
      // As on the first start.
      return;
    }
  }

  void _write() {
    final text = jsonEncode({
      'known': [..._known],
      'owed': {
        for (final MapEntry(:key, :value) in _owed.entries) key: [...value],
      },
    });
    if (text != _notes.value) _notes.value = text;
  }

  Future<void> close() => _news.cancel();
}
