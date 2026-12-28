import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../line.dart';

/// Events that a server repeats, up to the one with the number [last].
typedef RepeatedEvents = ({List<HermesFrame> frames, int last});

/// The latest events of a session, which a server keeps for clients that were
/// away for a moment.
final class EventLog {
  EventLog(this._line, {required this.sessionId, required this._profile});

  /// How much is sent in one answer, so that other frames are not held up.
  static const int _pageBytes = 262144;

  /// How many events are asked for first when going back. Pieces of text count
  /// one by one.
  static const int _firstReach = 400;
  static const int _maxTries = 6;

  final HermesLine _line;
  final String sessionId;
  final String _profile;

  /// The events after number [sequence] of the numbering [epoch]. Null when the
  /// server does not have all of them any more, or keeps none.
  ///
  /// Like [settle], this takes until everything has arrived that was sent
  /// before.
  Future<RepeatedEvents?> after(int sequence, {String? epoch}) async {
    final frames = <HermesFrame>[];
    var last = sequence;
    var hasMore = true;
    while (hasMore) {
      final page = await _ask(last, epoch);
      if (page == null || page.flag('truncated')) return null;
      final before = last;
      for (final item in page.objects('events')) {
        final frame = HermesFrame.decode({
          ...item,
          'session_id': sessionId,
        }, isReplayed: true);
        if (frame == null) continue;
        frames.add(frame);
        last = frame.sequence ?? last;
      }
      hasMore = page.flag('more') && last > before;
      if (hasMore) continue;
      // The last numbers can belong to events that were joined or left out.
      final newest =
          page.integer('last_sequence') ?? page.integer('latest_seq') ?? last;
      if (newest > last) last = newest;
    }
    return (frames: frames, last: last);
  }

  /// The events from before [position] on, as far back as [isEnough] asks for
  /// and the server can. No server says how far that is, so it is tried.
  Future<RepeatedEvents?> around(
    int position, {
    required String? epoch,
    required bool Function(List<HermesFrame> frames) isEnough,
  }) async {
    RepeatedEvents? best;
    var reach = min(_firstReach, position);
    for (var tries = 0; tries < _maxTries; tries++) {
      final events = await after(position - reach, epoch: epoch);
      if (events == null) {
        if (best != null || reach == 0) return best;
        reach ~/= 4;
        continue;
      }
      best = events;
      if (reach == position || isEnough(events.frames)) return best;
      reach = min(reach * 8, position);
    }
    return best;
  }

  /// Completes when everything has arrived that the server sent before it was
  /// asked. Its answer comes on the way that events take.
  Future<void> settle() => _ask(_neverReached, null);

  /// Nothing is repeated after an event that does not exist yet.
  static const int _neverReached = 1 << 50;

  Future<JsonMap?> _ask(int sequence, String? epoch) async {
    final connection = _line.connection;
    // Older servers refuse names they do not know.
    final isCanonical = connection.isCanonical;
    final isPaged = isCanonical && connection.ready!.supportsReplayPaging;
    JsonMap? page;
    try {
      page = await connection.callSession(
        'session.events.since',
        sessionId,
        profile: _profile,
        build: (_) => {
          'profile': _profile,
          'last_seen': sequence,
          if (isCanonical) 'replay_epoch': ?epoch,
          if (isPaged) 'max_bytes': _pageBytes,
        },
      );
    } on RpcError {
      // A refusal is an answer as well.
    }
    await connection.eventsArrived(sessionId);
    // They are handed out one microtask after the other.
    await Future<void>.delayed(Duration.zero);
    return page;
  }
}
