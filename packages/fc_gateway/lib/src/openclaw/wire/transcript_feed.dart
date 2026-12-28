import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/messages.dart';
import '../encode/sessions.dart';
import 'connection.dart';
import 'hub.dart';
import 'session_book.dart';

/// What one operator wants to hear about conversations.
final class Listening {
  /// Every change of the list of sessions, and every stored message.
  bool toAll = false;

  /// Keys of the chats it shows.
  final Set<String> chats = {};

  /// Those of [chats] in which it shows what the agent asks permission for.
  final Set<String> approvals = {};

  void leave(String key) {
    chats.remove(key);
    approvals.remove(key);
  }
}

/// Tells operators about stored messages and changes in the list of sessions.
final class TranscriptFeed {
  TranscriptFeed(this._runtime, this._book, this._rows, this._scrub);

  final ClawRuntime _runtime;
  final SessionBook _book;
  final SessionRows _rows;
  final Scrub _scrub;
  final Map<OpenClawConnection, Listening> _listeners = {};

  /// Id of the last message told, or skipped, by session. Null before the
  /// first message.
  final Map<String, int?> _tails = {};

  /// More conversations than anybody has open at once.
  static const int _maxTails = 200;

  /// A turn stores a few messages at a time. Of more, only the last are told;
  /// clients load the rest when they see the gap in the positions.
  static const int _maxNews = 200;

  void add(OpenClawConnection connection) =>
      _listeners[connection] = Listening();

  void remove(OpenClawConnection connection) => _listeners.remove(connection);

  Listening of(OpenClawConnection connection) =>
      _listeners[connection] ?? Listening();

  bool _wantsMessages(Listening listening, String key) =>
      listening.toAll || listening.chats.contains(key);

  /// Starts listening to the chat of [target].
  void open(
    OpenClawConnection connection,
    SessionTarget target, {
    bool withApprovals = false,
  }) {
    final listening = of(connection)..chats.add(target.key);
    if (withApprovals) listening.approvals.add(target.key);
    // What is there already is in the history the client loads next.
    if (target.record case final session?) {
      _tails.putIfAbsent(session.id, () => _lastIdOf(session.id));
    }
  }

  void started(TurnStarted event) {
    final session = _runtime.sessions.find(event.sessionId);
    if (session == null) return;
    if (_tails.length >= _maxTails) _tails.remove(_tails.keys.first);
    _tails.putIfAbsent(
      session.id,
      () => _lastIdOf(session.id, before: event.userMessageId),
    );
    tell(session);
  }

  /// Sends the messages of [session] that were stored since the last time, and
  /// returns them.
  List<MessageRecord> tell(SessionRecord session, {String? runId}) {
    if (!_tails.containsKey(session.id)) return const [];
    final key = _book.keyOf(session);
    final to = _listOf((listening) => _wantsMessages(listening, key));
    if (to.isEmpty) {
      // Nobody loaded anything they could miss.
      _tails.remove(session.id);
      return const [];
    }
    var page = _runtime.sessions.messages(
      session.id,
      MessageQuery(
        afterId: _tails[session.id],
        newestFirstPage: false,
        limit: _maxNews,
      ),
    );
    if (page.messages.isEmpty) return const [];
    if (page.hasMore) {
      page = _runtime.sessions.messages(
        session.id,
        const MessageQuery(limit: _maxNews),
      );
    }
    _tails[session.id] = page.messages.last.id;
    // Both pages end where the conversation ends.
    final first = page.total - page.messages.length + 1;
    var run = runId;
    for (final (index, message) in page.messages.indexed) {
      if (startsRun(message)) run = message.submissionId;
      if (!isShown(message)) continue;
      _message(to, session, message, seq: first + index, runId: run);
    }
    return page.messages;
  }

  /// Sends a message once more that has changed after it was told, in the run
  /// [runId]. As in OpenClaw, it keeps its id and its position.
  void tellAgain(String sessionId, int messageId, {required String runId}) {
    final session = _runtime.sessions.find(sessionId);
    if (session == null || (_tails[sessionId] ?? 0) < messageId) return;
    final key = _book.keyOf(session);
    final to = _listOf((listening) => _wantsMessages(listening, key));
    if (to.isEmpty) return;
    final page = _runtime.sessions.messages(
      sessionId,
      const MessageQuery(limit: _maxNews),
    );
    final index = page.messages.indexWhere((row) => row.id == messageId);
    if (index < 0 || !isShown(page.messages[index])) return;
    final message = page.messages[index];
    _message(
      to,
      session,
      message,
      seq: page.total - page.messages.length + 1 + index,
      runId: startsRun(message) ? message.submissionId : runId,
    );
  }

  void _message(
    List<OpenClawConnection> to,
    SessionRecord session,
    MessageRecord message, {
    required int seq,
    required String? runId,
  }) => _send(to, 'session.message', {
    'sessionKey': _book.keyOf(session),
    'agentId': session.agentId,
    'sessionId': session.id,
    'messageId': '${message.id}',
    'messageSeq': seq,
    'updatedAt': message.at.millisecondsSinceEpoch,
    'message': transcriptRow(message, seq: seq, runId: runId, scrub: _scrub),
  });

  /// Announces a change of the list. [what] says which: `reason`, or `phase`
  /// and `runId` for the course of a run.
  void changed(SessionRecord session, JsonMap what, {required int ts}) {
    final to = _listOf((l) => l.toAll);
    if (to.isEmpty) return;
    final row = _rows.row(session);
    _send(to, 'sessions.changed', {
      ...{...row}..remove('key'),
      'sessionKey': row['key'],
      ...what,
      'ts': ts,
      'session': row,
    });
  }

  void deleted(String key, String agentId, String id, {required int ts}) {
    _tails.remove(id);
    _send(_listOf((l) => l.toAll), 'sessions.changed', {
      'sessionKey': key,
      'agentId': agentId,
      'sessionId': id,
      'reason': 'delete',
      'ts': ts,
    });
  }

  List<OpenClawConnection> _listOf(bool Function(Listening) test) => [
    for (final MapEntry(key: connection, value: listening)
        in _listeners.entries)
      if (test(listening)) connection,
  ];

  void _send(List<OpenClawConnection> to, String event, JsonMap payload) {
    if (to.isEmpty) return;
    final encoded = OutgoingEvent(event, payload);
    for (final connection in to) {
      connection.sendEncoded(encoded);
    }
  }

  int? _lastIdOf(String sessionId, {int? before}) => _runtime.sessions
      .messages(sessionId, MessageQuery(limit: 1, beforeId: before))
      .messages
      .lastOrNull
      ?.id;
}
