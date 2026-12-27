import 'package:fc_core/fc_core.dart';

import 'session_feed.dart';

/// The feeds of the sessions that clients opened since the app started.
///
/// A feed goes on recording while nobody watches, because a phone in a pocket
/// loses its connections all the time and the clients come back. All of them
/// together are bounded.
final class SessionFeeds {
  SessionFeeds({
    this._veil = _unchanged,
    this._window = SessionFeed.usualWindow,
    this.maxFeeds = 64,
    this.maxBytes = 8 << 20,
  });

  static String _unchanged(String json) => json;

  /// Applied to everything that is sent.
  final String Function(String json) _veil;

  /// How long text is collected before it is sent.
  final Duration Function() _window;

  final int maxFeeds;
  final int maxBytes;

  /// The one used longest ago first.
  final Map<String, SessionFeed> _feeds = {};

  int get bytes => _feeds.values.fold(0, (sum, feed) => sum + feed.bytes);

  /// Sessions that were started over, by the id of the one that took their
  /// place.
  final Map<String, Set<String>> _origins = {};

  /// Null while no client has opened the session.
  SessionFeed? operator [](String sessionId) => _feeds[sessionId];

  /// Everybody who gets the events of a session: its own feed and those of the
  /// sessions it continues, whose clients go on using the old id.
  Iterable<SessionFeed> of(String sessionId) => [
    ?_feeds[sessionId],
    for (final origin in _origins[sessionId] ?? const <String>{})
      ?_feeds[origin],
  ];

  /// The session [from] was started over as [to].
  void moved({required String from, required String to}) {
    final origins = {...?_origins.remove(from), from}
      ..removeWhere((id) => !_feeds.containsKey(id));
    if (origins.isNotEmpty) (_origins[to] ??= {}).addAll(origins);
  }

  /// The feed of a session, started if necessary.
  SessionFeed open(String sessionId) {
    final feed =
        _feeds.remove(sessionId) ??
        SessionFeed(
          sessionId: sessionId,
          epoch: newUuidHex(),
          veil: _veil,
          window: _window,
        );
    _feeds[sessionId] = feed;
    if (_feeds.length > maxFeeds) {
      final idle = _feeds.values
          .where((other) => !other.isWatched && other != feed)
          .firstOrNull;
      if (idle != null) remove(idle.sessionId);
    }
    return feed;
  }

  void remove(String sessionId) {
    _feeds.remove(sessionId)?.close();
    _origins
      ..remove(sessionId)
      ..removeWhere((_, origins) => (origins..remove(sessionId)).isEmpty);
  }

  /// Makes room after events were added: feeds nobody watches lose their
  /// oldest events first.
  void trim() {
    var total = bytes;
    if (total <= maxBytes) return;
    for (final isWatched in const [false, true]) {
      for (final feed in _feeds.values.where((f) => f.isWatched == isWatched)) {
        while (total > maxBytes) {
          final before = feed.bytes;
          if (!feed.dropOldest()) break;
          total -= before - feed.bytes;
        }
      }
    }
  }

  void close() {
    for (final feed in _feeds.values) {
      feed.close();
    }
    _feeds.clear();
    _origins.clear();
  }
}
