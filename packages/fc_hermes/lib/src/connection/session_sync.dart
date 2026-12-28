import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../wire/events/event.dart';
import '../wire/frame.dart';
import '../wire/server_info.dart';
import '../wire/values/session.dart';
import 'gateway_link.dart';
import 'open_session.dart';

/// Brings sessions up to date on a new connection.
///
/// A socket gets live events of a session only after `session.resume`, and the
/// answer to that says how far the server is. So each session is held, resumed
/// and then given what lies between its last event and the snapshot, in this
/// order, before live events flow again.
final class SessionSync {
  SessionSync({
    required this._link,
    required this._ready,
    required this._sessions,
    required this._isCurrent,
    required this._onOpenRequests,
  });

  /// Size of one page when the greeting could not carry everything.
  static const int pageBytes = 262144;

  final GatewayLink _link;
  final HermesReady _ready;
  final OpenSessions _sessions;
  final bool Function() _isCurrent;
  final void Function(List<JsonMap> requests) _onOpenRequests;

  /// Synchronises [session]. [replay] is its window from the greeting, if any;
  /// [refresh] asks for a complete snapshot although nothing was missed.
  ///
  /// Throws what the server answered if the session cannot be opened.
  Future<HermesSnapshot> run(
    OpenSession session, {
    JsonMap? replay,
    bool refresh = false,
  }) => session.syncing.run(() async {
    try {
      return await _run(session, replay, refresh: refresh || session.isStale);
    } on Object {
      // The session is followed as before; only the refreshing failed.
      if (refresh && session.synced.isCompleted && _isCurrent()) {
        _sessions.release(session);
      }
      rethrow;
    }
  });

  Future<HermesSnapshot> _run(
    OpenSession session,
    JsonMap? replay, {
    required bool refresh,
  }) async {
    session.hold();
    final isFirst = !session.hasSnapshot;
    if (!isFirst && replay != null && !session.hasGap) {
      if (await _applyWindows(session, replay) == _Replay.gap) {
        session.hasGap = true;
      }
    }
    var snapshot = await _resume(
      session,
      withMessages: isFirst || refresh || session.hasGap,
    );
    if (!isFirst && _isOtherEpoch(session, snapshot.replayEpoch)) {
      session.hasGap = true;
    }
    if (!isFirst && !session.hasGap && _isBehind(session, snapshot)) {
      final page = await _nextPage(session);
      final replay = page == null
          ? _Replay.gap
          : await _applyWindows(session, page, until: snapshot.lastSequence);
      if (replay == _Replay.gap || _isBehind(session, snapshot)) {
        session.hasGap = true;
      }
    }
    if (session.hasGap && !isFirst) {
      _sessions.emitLocal(
        session,
        SessionReplayGapEvent(
          latestSequence: snapshot.lastSequence,
          replayEpoch: snapshot.replayEpoch,
        ),
        'session.replay_gap',
      );
      if (session.loadMessages && !snapshot.hasMessages) {
        snapshot = await _resume(session, withMessages: true);
      }
      session.cursor.restart(epoch: snapshot.replayEpoch);
    }
    final isContinuation = !isFirst && !refresh && !session.hasGap;
    _sessions
      ..take(session, snapshot)
      ..emitLocal(
        session,
        SessionSnapshotEvent(snapshot, isContinuation: isContinuation),
        'session.snapshot',
      );
    _onOpenRequests(snapshot.openRequests);
    if (!session.firstSnapshot.isCompleted) {
      session.firstSnapshot.complete(snapshot);
    }
    if (!session.synced.isCompleted) session.synced.complete();
    // Last, because a frame of yet another numbering starts over from here.
    _sessions.release(session);
    return snapshot;
  }

  Future<HermesSnapshot> _resume(
    OpenSession session, {
    required bool withMessages,
  }) async {
    final held = session.heldCount;
    final omit = !(withMessages && session.loadMessages);
    final answer = await _call('session.resume', {
      'session_id': session.id,
      'profile': ?session.profile,
      if (omit) ...{'defer_history': true, 'omit_messages': true},
      if (!omit && _ready.isCanonical) 'display_projection': true,
      if (!_ready.isCanonical) 'source': 'gui',
    });
    final snapshot = HermesSnapshot.fromJson({
      ...answer,
      if (omit) 'messages_omitted': true,
    }, sessionId: session.id);
    if (!identical(_sessions[session.id], session)) {
      // Closed while the server was answering.
      if (snapshot.subscriptionId case final String subscription) {
        _link.call('session.detach', {
          'session_id': snapshot.liveId,
          'subscription_id': subscription,
        }).ignore();
      }
      throw const CancelledException('The session was closed');
    }
    if (snapshot.replayEpoch case final epoch?) {
      session.forgetOthers(held, epoch);
    }
    // Frames can already carry the new live id.
    _sessions.relabel(session, snapshot.liveId);
    return snapshot;
  }

  /// An answer that comes in after the connection was given up must not touch
  /// the sessions, which already wait for the next one.
  Future<JsonMap> _call(String method, JsonMap params) async {
    final answer = await _link.call(method, params);
    if (!_isCurrent()) throw const RpcConnectionClosed(SocketClose(1006));
    return answer;
  }

  bool _isOtherEpoch(OpenSession session, String? epoch) {
    final known = session.cursor.epoch;
    return known != null && epoch != null && known != epoch;
  }

  bool _isBehind(OpenSession session, HermesSnapshot snapshot) =>
      (snapshot.lastSequence ?? 0) > session.cursor.sequence;

  /// Applies [window] and the pages after it. Events after the number [until]
  /// wait for the snapshot, which does not know of them: it would undo them.
  Future<_Replay> _applyWindows(
    OpenSession session,
    JsonMap window, {
    int? until,
  }) async {
    JsonMap? current = window;
    while (current != null) {
      // A refusal here says nothing about the session: resuming will.
      if (current['error'] != null) return _Replay.complete;
      if (current.flag('truncated') || current.flag('snapshot_required')) {
        return _Replay.gap;
      }
      _onOpenRequests(current.objects('open_requests'));
      final before = session.cursor.sequence;
      final later = <HermesFrame>[];
      for (final item in current.objects('events')) {
        final frame = HermesFrame.decode({
          ...item,
          'session_id': session.id,
        }, isReplayed: true);
        if (frame == null) continue;
        if (_isOtherEpoch(session, frame.replayEpoch)) return _Replay.gap;
        if (until != null && (frame.sequence ?? 0) > until) {
          later.add(frame);
        } else {
          _sessions.apply(session, frame);
        }
      }
      if (later.isNotEmpty) {
        session
          ..cursor.sequence = max(session.cursor.sequence, until!)
          ..keepFirst(later);
        return _Replay.complete;
      }
      if (!current.flag('more')) {
        // The last numbers can belong to events that were joined or dropped.
        final latest =
            current.integer('last_sequence') ?? current.integer('latest_seq');
        if (latest != null) {
          session.cursor.sequence = max(
            session.cursor.sequence,
            until == null ? latest : min(latest, until),
          );
        }
        return _Replay.complete;
      }
      // The server promises more but moves nowhere: do not ask for ever.
      if (session.cursor.sequence <= before) return _Replay.gap;
      current = await _nextPage(session);
      if (current == null) return _Replay.gap;
    }
    return _Replay.complete;
  }

  /// Asks for the events after the cursor. Null if the server cannot say.
  Future<JsonMap?> _nextPage(OpenSession session) async {
    try {
      return await _call('session.events.since', {
        'session_id': session.liveId,
        'profile': ?session.profile,
        'last_seen': session.cursor.sequence,
        // Older servers refuse keys they do not know.
        if (_ready.isCanonical) 'replay_epoch': ?session.cursor.epoch,
        if (_ready.isCanonical && _ready.supportsReplayPaging)
          'max_bytes': pageBytes,
      });
    } on RpcError {
      return null;
    }
  }
}

enum _Replay { complete, gap }
