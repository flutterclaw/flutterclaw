import 'dart:async';

import 'package:fc_core/fc_core.dart'
    show CancelToken, CancelledException, Clock;

import '../api/closed.dart';
import '../crypto/primitives.dart';
import '../wire/node.dart';
import 'stanzas.dart';

/// The server refused a query.
final class WaRefused implements Exception {
  const WaRefused(this.code);

  /// Like the numbers of HTTP: 404 for what is not there, 429 for too many.
  final int code;

  @override
  String toString() => 'WaRefused: $code';
}

/// Brings questions to the server and its answers together, by their ids.
final class Queries {
  Queries(this._clock, this._send);

  static const patience = Duration(seconds: 60);

  final Clock _clock;
  final void Function(WaNode stanza) _send;
  final Map<String, _Query> _waiting = {};
  final String _prefix = _newPrefix();
  int _count = 0;

  /// An id for a stanza. Two connections never use the same.
  String nextId() => '$_prefix${++_count}';

  /// Sends [stanza], with an id if it has none, and gives what the server says to
  /// it: the result of an `iq`, or the `ack` of anything else.
  ///
  /// Throws a [WaRefused] for the error to an `iq`, a [TimeoutException], a
  /// [WaClosed] when the connection ended before, and a [CancelledException]. An
  /// `ack` with an error is given back, because it can say more.
  Future<WaNode> ask(
    WaNode stanza, {
    Duration limit = patience,
    CancelToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final id = stanza['id'] ?? nextId();
    if (_waiting.containsKey(id)) throw StateError('Two questions, one id');
    final query = _waiting[id] = _Query(
      stanza.tag,
      limit,
      overdueAt: _clock.elapsed() + limit,
    );
    // Not `timeout`, whose timer would go on when nobody waits any more.
    final timer = Timer(limit, query.giveUp);
    try {
      _send(stanza['id'] == null ? _withId(stanza, id) : stanza);
      final answer = query.answer.future;
      return await (cancel == null ? answer : cancel.race(answer));
    } finally {
      timer.cancel();
      _waiting.remove(id);
    }
  }

  /// Whether [stanza] was the answer to a question.
  bool take(WaNode stanza) {
    // People choose the ids of their messages. So only what the server itself
    // writes counts, and only as an answer to that kind of question.
    if (stanza.tag != 'iq' && stanza.tag != 'ack') return false;
    final query = _waiting[stanza['id']];
    if (query == null || query.answer.isCompleted) return false;
    if (stanza.tag == 'ack') {
      if (stanza['class'] != query.tag) return false;
      query.answer.complete(stanza);
      return true;
    }
    if (query.tag != 'iq') return false;
    switch (stanza['type']) {
      case 'result':
        query.answer.complete(stanza);
      case 'error':
        final code = stanza.child('error')?.number('code');
        query.answer.completeError(WaRefused(code ?? 500));
      default:
        return false;
    }
    return true;
  }

  /// Ends the questions whose time ran out while the phone slept. Call it when
  /// everything that had arrived was read, or an answer could be among it.
  void giveUpOverdue() {
    final now = _clock.elapsed();
    for (final query in _waiting.values.toList()) {
      if (now >= query.overdueAt) query.giveUp();
    }
  }

  /// Ends all questions: no answer will come any more.
  void fail(WaClosed closed) {
    for (final query in _waiting.values.toList()) {
      if (!query.answer.isCompleted) query.answer.completeError(closed);
    }
  }

  static WaNode _withId(WaNode stanza, String id) {
    final attributes = {'id': id, ...stanza.attributes};
    return switch (stanza.content) {
      final List<WaNode> children => WaNode(
        stanza.tag,
        attributes: attributes,
        children: children,
      ),
      null => WaNode(stanza.tag, attributes: attributes),
      _ => throw ArgumentError('A question has children'),
    };
  }

  /// Two numbers, as WhatsApp Web begins the ids of a connection.
  static String _newPrefix() {
    final bytes = randomBytes(4);
    return '${readBigEndian(bytes.sublist(0, 2))}.'
        '${readBigEndian(bytes.sublist(2))}-';
  }
}

final class _Query {
  _Query(this.tag, this._limit, {required this.overdueAt}) {
    // The question may have been given up when the connection ends.
    answer.future.ignore();
  }

  /// The tag of the question.
  final String tag;
  final Duration _limit;

  /// In the time of [Clock.elapsed].
  final Duration overdueAt;
  final Completer<WaNode> answer = Completer();

  void giveUp() {
    if (answer.isCompleted) return;
    answer.completeError(TimeoutException('No answer', _limit));
  }
}
