import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'api_error.dart';

/// Which sessions a caller of the API may see, and the ids it calls them by.
///
/// A client with a key of its owner sees every session of an agent. A peer sees
/// only those it started. Hermes lets a client name a new session itself; the
/// runtime names them, so the name of the client is kept as an alias.
final class SessionAccess {
  SessionAccess(this._runtime) {
    _events = _runtime.events.listen((event) {
      if (event is SessionMutated) event.receipt.deletedIds.forEach(_forget);
    });
  }

  static const String _ownerPrefix = 'api.owner.';

  final ClawRuntime _runtime;
  late final StreamSubscription<RuntimeEvent> _events;

  static bool _isPeer(Principal by) => by.surface == Surface.peer;

  /// Who started [session] over this API, if anybody did.
  String? ownerOf(SessionRecord session) {
    final own = _runtime.storage.read('$_ownerPrefix${session.id}');
    if (own != null) return own;
    final parent = session.parentId;
    return parent == null || session.source == SessionSource.subagent
        ? null
        : _runtime.storage.read('$_ownerPrefix$parent');
  }

  void claim(String sessionId, Principal by) =>
      _runtime.storage.write('$_ownerPrefix$sessionId', by.id);

  /// Drops what was noted about a deleted session, whoever deleted it.
  void _forget(String sessionId) {
    _runtime.storage.write('$_ownerPrefix$sessionId', null);
    final aliases = _runtime.storage.readAll(_aliasPrefix);
    for (final MapEntry(:key, value: named) in aliases.entries) {
      if (named == sessionId) _runtime.storage.write(key, null);
    }
  }

  Future<void> close() => _events.cancel();

  bool maySee(SessionRecord session, Principal by) =>
      !_isPeer(by) || ownerOf(session) == by.id;

  static const String _aliasPrefix = 'api.alias.';

  final Map<String, Future<SessionRecord>> _creating = {};

  String _aliasKey(Principal by, String agentId, String name) =>
      '$_aliasPrefix${by.id}\n$agentId\n$name';

  /// Makes [name] mean [sessionId] when [by] says it.
  void alias(
    String name,
    String sessionId, {
    required Principal by,
    required String agentId,
  }) => _runtime.storage.write(_aliasKey(by, agentId, name), sessionId);

  /// The session of [agentId] that [by] means by [id], or null when there is
  /// none it may see.
  SessionRecord? find(
    String id, {
    required Principal by,
    required String agentId,
  }) {
    var session = _runtime.sessions.find(id);
    if (session == null) {
      final named =
          _runtime.storage.read(_aliasKey(by, agentId, id)) ??
          // A name of version 1, which had one key for everybody.
          (_isPeer(by)
              ? null
              : _runtime.storage.read('$_aliasPrefix\n$agentId\n$id'));
      if (named != null) session = _runtime.sessions.find(named);
    }
    return session != null && session.agentId == agentId && maySee(session, by)
        ? session
        : null;
  }

  SessionRecord require(
    String id, {
    required Principal by,
    required String agentId,
  }) =>
      find(id, by: by, agentId: agentId) ??
      (throw ApiError(
        404,
        'Session not found: $id',
        code: 'session_not_found',
      ));

  /// Creates a session that belongs to [by].
  Future<SessionRecord> create(
    NewSession session, {
    required Principal by,
  }) async {
    final made = await _runtime.sessions.create(session, by: by);
    claim(made.id, by);
    return made;
  }

  /// The session [by] calls [name], created on first use. Requests that name it
  /// at the same moment get the same one.
  Future<SessionRecord> named(
    String name, {
    required Principal by,
    required String agentId,
  }) {
    final known = find(name, by: by, agentId: agentId);
    if (known != null) return Future.value(known);
    final key = _aliasKey(by, agentId, name);
    return _creating[key] ??=
        create(
              NewSession(
                requestId: 'api-named-${newUuidHex()}',
                agentId: agentId,
                source: SessionSource.api,
              ),
              by: by,
            )
            .then((made) {
              alias(name, made.id, by: by, agentId: agentId);
              return made;
            })
            .whenComplete(() => _creating.remove(key)?.ignore());
  }
}
