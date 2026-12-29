import 'package:fc_core/fc_core.dart';

import '../api/event.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/session_store.dart';
import '../store/state_store.dart';
import 'parts.dart';
import 'recovery.dart';

/// Lets conversations go on where the messages of their chat turn out to belong.
final class ChatMoves {
  const ChatMoves(this._kernel);

  final Kernel _kernel;

  StateStore get _store => _kernel.store;

  /// See `SessionService.moveChat`.
  void move(ChatPlace from, ChatPlace to) {
    final old = _store.sessions.findByKey(from.key);
    if (old == null || from.key == to.key) return;
    final there = _store.sessions.findByKey(to.key);
    final (next, ended) = switch (there) {
      null => (old, null),
      final there when _goesOn(old, there) => (old, there),
      final there => (there, old),
    };
    final moved = _store.transaction(() {
      final moved = ended == null ? 0 : _end(ended, next);
      _store.sessions.moveChat(from, to);
      return moved;
    });
    // What the user allowed in it was not meant for the people of another chat.
    for (final session in {old, ?ended}) {
      _kernel.toolBox.forgetSession(session.id);
    }
    _kernel.changed(Catalog.sessions, agentId: from.agentId);
    if (ended != null) _kernel.turns.announce(ended.id);
    if (moved > 0) {
      _kernel.turns
        ..announce(next.id)
        ..poke();
    }
  }

  /// Whether [a] goes on rather than [b]: only one of them has something left to
  /// answer, or it was used last.
  bool _goesOn(SessionRecord a, SessionRecord b) {
    bool isAtWork(SessionRecord session) =>
        _store.admissions.open(session.id).isNotEmpty;
    return isAtWork(a) == isAtWork(b)
        ? a.lastActivityAt.isAfter(b.lastActivityAt)
        : isAtWork(a);
  }

  /// Ends [session], whose key [next] has or gets, and hands over what waits in
  /// it. Returns how much that is. A turn that runs ends where it began.
  int _end(SessionRecord session, SessionRecord next) {
    if (!_kernel.turns.isRunning(session.id)) {
      Recovery(_kernel).abandon(session.id);
    }
    _store.sessions.update(session.id, {
      ...endedBehind(
        next.id,
        lastActivityAt: session.lastActivityAt.epochSeconds,
      ),
      'queue_held': 0,
    });
    return _store.admissions.moveQueued(session.id, next.id);
  }
}
