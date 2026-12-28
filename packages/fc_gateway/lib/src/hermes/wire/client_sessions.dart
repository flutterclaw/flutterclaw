import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'event_publisher.dart';
import 'session_feed.dart';
import 'staged_files.dart';
import 'viewer.dart';
import 'wire_frame.dart';

/// A client's place among the listeners of a session.
///
/// Events wait until the client got the answer that says where they start.
final class Subscription implements FeedListener {
  Subscription(this.feed, this.viewer);

  final SessionFeed feed;
  final Viewer viewer;
  final String id = newUuidHex();
  List<WireFrame>? _waiting = [];

  @override
  void deliver(WireFrame frame) {
    if (_waiting case final waiting?) {
      waiting.add(frame);
    } else {
      viewer.deliver(frame);
    }
  }

  /// The client has the answer.
  void begin() {
    final waiting = _waiting;
    _waiting = null;
    waiting?.forEach(viewer.deliver);
  }
}

/// Where a reader of missed events stands.
typedef _Cursor = ({String epoch, int sequence});

/// The sessions one connection has open, and what it did not send yet.
///
/// All of it ends with the connection. A client that comes back opens its
/// sessions again and asks for the events it missed.
final class ClientSessions {
  ClientSessions(this._viewer, this._publisher);

  /// A client that opens more loses the one it opened first.
  static const int maxOpen = 128;

  final Viewer _viewer;
  final EventPublisher _publisher;
  final Map<String, Subscription> _open = {};

  /// Sessions whose missed events the client read before it opened them.
  final Map<String, _Cursor> _read = {};

  final StagedFiles staged = StagedFiles();

  Iterable<String> get ids => _open.keys;

  bool isOpen(String sessionId) => _open.containsKey(sessionId);

  Subscription? operator [](String sessionId) => _open[sessionId];

  /// Starts sending the events of the session in [snapshot], from the state in
  /// it on. Both must be read in the same step of the event loop. Call
  /// [Subscription.begin] when the answer is out.
  ///
  /// A client that read what it missed but was then overtaken gets the rest
  /// first, as ordinary events.
  Subscription open(SessionSnapshot snapshot) {
    final id = snapshot.session.id;
    final feed = _publisher.open(snapshot);
    final known = _open[id];
    if (known != null && known.feed == feed) {
      feed.flush();
      return known;
    }
    if (_read.remove(id) case final cursor?) {
      _catchUp(feed, cursor);
    }
    final subscription = Subscription(feed, _viewer);
    feed.watch(subscription);
    if (known != null) known.feed.unwatch(known);
    _open[id] = subscription;
    if (_open.length > maxOpen) close(_open.keys.first);
    return subscription;
  }

  void _catchUp(SessionFeed feed, _Cursor cursor) {
    final missed = feed.since(cursor.sequence, seenEpoch: cursor.epoch);
    for (final event in missed.list('events')) {
      _viewer.deliver(WireFrame.event(jsonEncode(event)));
    }
  }

  /// The client leaves the session. With [subscriptionId] only if that is the
  /// subscription it has now.
  bool close(String sessionId, {String? subscriptionId}) {
    final subscription = _open[sessionId];
    if (subscription == null) return false;
    if (subscriptionId != null && subscription.id != subscriptionId) {
      return false;
    }
    _open.remove(sessionId);
    staged.clear(sessionId);
    subscription.feed.unwatch(subscription);
    return true;
  }

  /// Tells everybody who has the session open something that is not part of a
  /// turn.
  void publish(String sessionId, String type, JsonMap payload) {
    for (final feed in _publisher.feeds.of(sessionId).toList()) {
      feed.publish(type, payload);
    }
  }

  /// Whether the events of a session are still there. They are gone after a
  /// restart.
  bool isKept(String sessionId) => _publisher.feeds[sessionId] != null;

  /// Tells the client that nothing is left of the session it had open. Desktop
  /// opens it again then, and sees the turn that went on after a restart. From
  /// the missing events alone it does not.
  void reclaimed(String sessionId) => _viewer.deliver(
    WireFrame.event(
      jsonEncode({
        'type': 'session.reclaimed',
        'session_id': '',
        'payload': {
          'session_id': sessionId,
          'stored_session_id': sessionId,
          'reason': 'lru_evict',
        },
      }),
    ),
  );

  /// The open questions of a session that the client answers with a call.
  List<JsonMap> questionRows(String sessionId) =>
      _publisher.questions.rowsFor(_viewer, sessionId);

  /// The open questions of a session that the client answers with a response.
  List<JsonMap> questionRequests(String sessionId) =>
      _publisher.questions.requestsFor(_viewer, sessionId);

  /// The events of a session after those the client has seen, and the requests
  /// that still wait for an answer.
  JsonMap since(
    String sessionId,
    int sequence, {
    String? epoch,
    int? maxBytes,
  }) {
    final feed = _publisher.feeds[sessionId];
    final requests = _publisher.questions.requestsFor(_viewer, sessionId);
    if (feed == null) return {..._nothingKept, 'open_requests': requests};
    final window = feed.since(sequence, seenEpoch: epoch, maxBytes: maxBytes);
    if (window['snapshot_required'] != true && !isOpen(sessionId)) {
      final events = window.list('events');
      _read[sessionId] = (
        epoch: feed.epoch,
        sequence: events.isEmpty
            ? sequence
            : asJsonMap(events.last)?.integer('seq') ?? sequence,
      );
      if (_read.length > maxOpen) _read.remove(_read.keys.first);
    }
    return {...window, 'open_requests': requests};
  }

  /// The answer for a session whose events nobody kept.
  static const JsonMap _nothingKept = {
    'events': <Object?>[],
    'latest_seq': 0,
    'last_sequence': 0,
    'epoch': '',
    'replay_epoch': '',
    'truncated': true,
    'snapshot_required': true,
    'count': 0,
  };

  void closeAll() {
    for (final subscription in _open.values) {
      subscription.feed.unwatch(subscription);
    }
    _open.clear();
    _read.clear();
    staged.close();
  }
}
