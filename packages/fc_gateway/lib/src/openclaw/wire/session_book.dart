import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'errors.dart';
import 'session_keys.dart';

/// What a client means by a session key.
final class SessionTarget {
  const SessionTarget({
    required this.key,
    required this.agentId,
    required this.record,
  });

  /// The full key, which is what clients get back.
  final String key;
  final String agentId;

  /// Null as long as nobody wrote anything in it.
  final SessionRecord? record;

  bool get isMain => key == SessionKeys.mainOf(agentId);

  /// The conversation, or an error when there is none.
  SessionRecord get existing =>
      record ?? (throw OpenClawError.invalid('No session found: $key'));
}

/// Translates between the sessions of the runtime and their keys.
///
/// Sessions of channels and of OpenClaw clients have a key of this form. The
/// others, begun in the app or by a Hermes client, are `agent:<id>:app:` with
/// the id of the session.
final class SessionBook {
  SessionBook(this._runtime);

  final ClawRuntime _runtime;

  /// Key by session id, for sessions without a key of their own that took the
  /// place of another one. Clients know them by the key of the first.
  late final Map<String, String> _inherited = {
    for (final MapEntry(:key, :value) in _storage.readAll(_prefix).entries)
      key.substring(_prefix.length): value,
  };

  static const String _prefix = 'openclaw.session_key.';

  KeyValueStore get _storage => _runtime.storage;

  SessionTarget target(String raw, {String? agentId}) {
    final wanted = raw.trim();
    final parts = SessionKeys.parse(wanted);
    if (parts != null &&
        agentId != null &&
        agentFilter(_runtime, agentId) !=
            agentFilter(_runtime, parts.agentId)) {
      throw const OpenClawError.invalid(
        'session key agent does not match agentId',
      );
    }
    final id = switch (parts?.agentId ?? agentId) {
      null => _runtime.agents.defaultAgent.id,
      final named =>
        agentCalled(_runtime, named)?.id ??
            (throw OpenClawError.invalid('Unknown agent id "$named"')),
    };
    final rest = parts?.rest ?? wanted;
    if (rest.isEmpty) throw const OpenClawError.invalid('key required');
    final key = 'agent:$id:$rest';
    final record = _runtime.sessions.findByKey(key) ?? _byId(id, rest, key);
    return SessionTarget(
      key: record == null ? key : keyOf(record),
      agentId: id,
      record: record,
    );
  }

  /// The session with this id or, if it was reset, the one that followed.
  SessionTarget? targetOfId(String sessionId) {
    final record = _runtime.sessions.find(_runtime.sessions.resolve(sessionId));
    return record == null ? null : targetOf(record);
  }

  SessionTarget targetOf(SessionRecord record) => SessionTarget(
    key: keyOf(record),
    agentId: record.agentId,
    record: record,
  );

  SessionRecord? _byId(String agentId, String rest, String key) {
    final match = _ownForm.firstMatch(rest);
    if (match == null) return null;
    final record = _runtime.sessions.find(_runtime.sessions.resolve(match[1]!));
    if (record == null || record.agentId != agentId) return null;
    return record;
  }

  static final RegExp _ownForm = RegExp(r'^(?:app|cron|subagent):([^:]+)$');

  String keyOf(SessionRecord record) {
    final key = _keyOf(record);
    if (_told.length >= _maxTold) _told.remove(_told.keys.first);
    return _told[record.id] = key;
  }

  /// The key clients know a session by, also after it was deleted. Null when
  /// no client has heard of it.
  String? toldKeyOf(String sessionId) => _told[sessionId];

  final Map<String, String> _told = {};
  static const int _maxTold = 2000;

  String _keyOf(SessionRecord record) {
    final key = record.key;
    if (key != null && SessionKeys.parse(key)?.agentId == record.agentId) {
      return key;
    }
    if (_inherited[record.id] case final inherited?) return inherited;
    // Clients hide or group sessions by these words.
    final kind = switch (record.source) {
      SessionSource.cron => 'cron',
      SessionSource.subagent => 'subagent',
      _ => 'app',
    };
    return 'agent:${record.agentId}:$kind:${record.id}';
  }

  /// Notes that [newId] continues under the key of [old], so that clients that
  /// show the chat stay with it.
  void replaced(SessionRecord old, String newId) {
    final next = _runtime.sessions.find(newId);
    if (next == null) return;
    final key = keyOf(old);
    if (keyOf(next) == key) return;
    _inherited[newId] = key;
    _storage.write('$_prefix$newId', key);
    if (_inherited.remove(old.id) != null) {
      _storage.write('$_prefix${old.id}', null);
    }
  }

  void deleted(String sessionId) {
    _told.remove(sessionId);
    if (_inherited.remove(sessionId) != null) {
      _storage.write('$_prefix$sessionId', null);
    }
  }

  /// The conversation behind [target], created if this is its first message.
  Future<SessionRecord> open(
    SessionTarget target, {
    required Principal by,
  }) async =>
      target.record ??
      await _runtime.sessions.ofKey(
        target.key,
        ifAbsent: NewSession(
          requestId: newUuid(),
          agentId: target.agentId,
          key: target.key,
        ),
        by: by,
      );
}
