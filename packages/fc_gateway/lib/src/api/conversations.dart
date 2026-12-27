import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'content_input.dart';
import 'session_access.dart';

/// Gives the requests of the stateless endpoints a session, which is where the
/// runtime keeps what was said.
final class Conversations {
  Conversations(this._runtime, this._access, this._clock);

  final ClawRuntime _runtime;
  final SessionAccess _access;
  final Clock _clock;

  /// The session [by] calls [name]. A new one starts with [past].
  Future<SessionRecord> named(
    String name, {
    required List<PastMessage> past,
    required Principal by,
    required String agentId,
  }) async {
    final known = _access.find(name, by: by, agentId: agentId);
    if (known != null) return known;
    final made = await _access.named(name, by: by, agentId: agentId);
    if (made.messageCount == 0) await seed(made.id, past);
    return made;
  }

  /// For a client that sends the whole conversation with each request and
  /// names no session: the one under [name] goes on while it holds what the
  /// client says was asked before. Otherwise the client edited or restarted the
  /// conversation, and [name] moves to a session that starts with [past].
  Future<SessionRecord> matching(
    String name, {
    required List<PastMessage> past,
    required Principal by,
    required String agentId,
  }) async {
    final known = _access.find(name, by: by, agentId: agentId);
    if (known == null) {
      return named(name, past: past, by: by, agentId: agentId);
    }
    if (holds(known, past)) return known;
    final made = await _access.create(
      NewSession(
        requestId: 'api-branch-${newUuidHex()}',
        agentId: agentId,
        source: SessionSource.api,
      ),
      by: by,
    );
    await seed(made.id, past);
    _access.alias(name, made.id, by: by, agentId: agentId);
    return made;
  }

  /// Whether what the user said in [session] is what [past] says they said.
  bool holds(SessionRecord session, List<PastMessage> past) {
    final asked = [
      for (final message in past)
        if (message.role == 'user') message.text.trim(),
    ];
    final stored = [
      for (final message
          in _runtime.sessions
              .messages(
                _runtime.sessions.resolve(session.id),
                const MessageQuery(limit: 1000),
              )
              .messages)
        if (message.role == 'user' && message.displayKind == null)
          message.text.trim(),
    ];
    if (asked.length != stored.length) return false;
    for (var i = 0; i < asked.length; i++) {
      if (asked[i] != stored[i]) return false;
    }
    return true;
  }

  /// Stores what was said elsewhere at the start of a new session.
  Future<void> seed(String sessionId, List<PastMessage> past) =>
      _runtime.sessions.append(sessionId, [
        for (final message in past)
          if (message.text.trim().isNotEmpty)
            MessageRecord(
              id: 0,
              sessionId: sessionId,
              role: message.role,
              text: message.text,
              at: _clock.now(),
            ),
      ]);
}
