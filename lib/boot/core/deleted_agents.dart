import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart';

import '../../app/state/preferences.dart';
import '../../local/this_phone.dart';

final Logger _log = Logger('app.agents');

/// What is needed to find what an agent left.
typedef AgentTrace = ({String id, String workspace});

/// Ends and forgets what this phone has of agents outside of their own files,
/// once they are deleted: their commands, and the sign-ins of their web pages.
///
/// What did not work is written down and tried again when the agents change, and
/// after the next start. An agent that was deleted a moment before the app ended
/// is noticed then as well.
final class DeletedAgents {
  DeletedAgents(this._phone, {required this._forget, required this._notes});

  static const String setting = 'boot.agents';

  final ThisPhone _phone;
  final Future<void> Function(AgentTrace agent) _forget;
  final Preference<String?> _notes;

  /// Workspaces by agent.
  Map<String, String> _known = {};
  Map<String, String> _owed = {};
  final Set<String> _inWork = {};
  late final StreamSubscription<Object?> _news;

  void start() {
    _read();
    _news = _phone.agents.all.changes.listen((_) => _review());
    _review();
  }

  void _review() {
    final now = {
      for (final agent in _phone.agents.all.value) agent.id: agent.workspace,
    };
    // There is always one, so an empty list is one that is not known.
    if (now.isEmpty) return;
    for (final MapEntry(key: id, value: workspace) in _known.entries) {
      if (!now.containsKey(id)) _owed[id] = workspace;
    }
    _known = now;
    _write();
    for (final MapEntry(key: id, value: workspace) in _owed.entries) {
      if (_inWork.add(id)) unawaited(_settle((id: id, workspace: workspace)));
    }
  }

  /// All of them are deleted, and none may be seen again. What does not work is
  /// tried again as well.
  Future<void> forgetAll() {
    _owed.addAll(_known);
    _known = {};
    return Future.wait([
      for (final MapEntry(key: id, value: workspace) in _owed.entries.toList())
        _settle((id: id, workspace: workspace)),
    ]);
  }

  Future<void> _settle(AgentTrace gone) async {
    try {
      await _forget(gone);
      _owed.remove(gone.id);
      _write();
    } on Exception catch (error) {
      _log.warning('Something stays for now: ${error.runtimeType}');
    } finally {
      _inWork.remove(gone.id);
    }
  }

  void _read() {
    final written = _notes.value;
    if (written == null) return;
    try {
      if (jsonDecode(written) case {
        'known': final Map<String, Object?> known,
        'owed': final Map<String, Object?> owed,
      }) {
        _known = _texts(known);
        _owed = _texts(owed);
      }
    } on FormatException {
      // As on the first start.
      return;
    }
  }

  static Map<String, String> _texts(Map<String, Object?> all) => {
    for (final MapEntry(:key, :value) in all.entries)
      if (value is String) key: value,
  };

  void _write() {
    final text = jsonEncode({'known': _known, 'owed': _owed});
    if (text != _notes.value) _notes.value = text;
  }

  Future<void> close() => _news.cancel();
}
