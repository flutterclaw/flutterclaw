import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'content_input.dart';
import 'past_message.dart';
import 'same_conversation.dart';
import 'session_access.dart';

/// Gives the requests of the stateless endpoints a session, which is where the
/// runtime keeps what was said.
final class Conversations {
  Conversations(this._runtime, this._access, this._clock)
    : _same = SameConversation(_runtime);

  final ClawRuntime _runtime;
  final SessionAccess _access;
  final Clock _clock;
  final SameConversation _same;

  /// Sessions given to a request whose prompt the runtime does not have yet,
  /// with the nonce of the request.
  final Map<String, String> _underway = {};

  /// The session [by] calls [name]. A new one starts with [past].
  Future<SessionRecord> named(
    String name, {
    required List<PastMessage> past,
    required Principal by,
    required String agentId,
  }) async {
    final known = _access.find(name, by: by, agentId: agentId);
    if (known != null) return known;
    // Before there is a session: whoever finds it by its name finds it whole.
    final start = await _startOf(past);
    final made = await _access.named(name, by: by, agentId: agentId);
    await _begin(made.id, start);
    return made;
  }

  /// For a client that sends the whole conversation with each request and
  /// names no session: of those that go by [name], the one that holds what the
  /// client says was said goes on. When there is none, this is another
  /// conversation, or the client edited or restarted it, and a session that
  /// starts with [past] joins them.
  ///
  /// Call [admitted] when the prompt is with the runtime, or never will be. A
  /// repeated request has the same [nonce] and gets the same session.
  Future<SessionRecord> matching(
    String name, {
    required List<PastMessage> past,
    required Principal by,
    required String agentId,
    required String nonce,
  }) async {
    SessionRecord? best;
    var bestFit = -1;
    for (final session in _access.opened(name, by: by, agentId: agentId)) {
      final owner = _underway[session.id];
      if (owner == nonce) return session;
      // Two chats that begin with the same words at the same moment.
      if (owner != null) continue;
      final fit = _same.fit(session, past);
      if (fit != null && fit > bestFit) (best, bestFit) = (session, fit);
    }
    if (best == null) {
      final start = await _startOf(past);
      best = await _access.create(
        NewSession(
          requestId: 'api-chat-$nonce',
          agentId: agentId,
          source: SessionSource.api,
        ),
        by: by,
      );
      await _begin(best.id, start);
    }
    _access.open(name, best.id, by: by, agentId: agentId);
    _underway[best.id] = nonce;
    return best;
  }

  void admitted(String sessionId) => _underway.remove(sessionId);

  /// Whether [session] holds what [past] says was said, and nothing else.
  bool holds(SessionRecord session, List<PastMessage> past) =>
      _same.fit(session, past) != null;

  /// Stores what was said elsewhere at the start of a session, unless it has
  /// begun.
  Future<void> seed(String sessionId, List<PastMessage> past) async =>
      _begin(sessionId, await _startOf(past));

  Future<void> _begin(String sessionId, List<MessageRecord> start) async {
    // A repeated request may have been faster with the same pictures.
    if (_runtime.sessions.find(sessionId)?.messageCount != 0) return;
    await _runtime.sessions.append(sessionId, start);
  }

  /// [past] as rows. Of all pictures together as many come along as one message
  /// may bring, the newest first: the model gets them again with each request.
  Future<List<MessageRecord>> _startOf(List<PastMessage> past) async {
    var room = ContentInput.maxImages;
    final rows = <MessageRecord>[];
    for (final message in past.reversed) {
      // Models do not take back pictures in their own answers.
      final images = message.isUser ? message.images : const <InlineImage>[];
      final kept = images.sublist(images.length - min(room, images.length));
      room -= kept.length;
      final text = message.textWithout(images.length - kept.length);
      if (text.trim().isEmpty && kept.isEmpty) continue;
      final files = await ContentInput('', kept).attach(_runtime.media);
      rows.add(
        MessageRecord(
          id: 0,
          sessionId: '',
          role: message.role,
          text: text,
          media: [
            for (final file in files)
              MediaPart(
                mimeType: file.mimeType,
                blob: file.blob,
                name: file.name,
              ),
          ],
          at: _clock.now(),
        ),
      );
    }
    return rows.reversed.toList();
  }
}
