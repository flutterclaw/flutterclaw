import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

/// Counts who follows a session of one connection.
///
/// [HermesConnection.closeSession] ends the subscription for everybody, while
/// an open chat and a pending request can need the same session. Whoever opens
/// a session does it here and releases its own lease.
final class SessionLeases {
  SessionLeases(this._connection);

  static final Logger _log = Logger('fc.client.hermes.sessions');

  final HermesConnection _connection;
  final Map<String, int> _holders = {};

  /// How each session that somebody holds was opened last.
  final Map<String, Future<HermesSnapshot>> _openings = {};

  /// Profiles of the sessions somebody holds, by session id.
  final Map<String, String> _profiles = {};

  /// The profile named when [sessionId] was taken, if somebody holds it.
  String? profileOf(String sessionId) => _profiles[sessionId];

  bool isHeld(String sessionId) => _holders.containsKey(sessionId);

  /// Follows [sessionId] until [SessionLease.release]. The snapshot comes
  /// without messages; page through the transcript for them.
  ///
  /// The lease counts from now on, also while the snapshot is on its way. When
  /// opening fails it releases itself.
  SessionLease hold(String sessionId, {String? profile, CancelToken? cancel}) {
    if (profile != null) _profiles[sessionId] = profile;
    final opening = _openings[sessionId] = _connection.openSession(
      sessionId,
      profile: profile,
      loadMessages: false,
      cancel: cancel,
    );
    return _lease(sessionId, opening);
  }

  /// Keeps following a session that somebody follows already, without asking
  /// the server for its state again. Null if nobody does.
  SessionLease? share(String sessionId) {
    final opening = _openings[sessionId];
    return opening == null ? null : _lease(sessionId, opening);
  }

  SessionLease _lease(String sessionId, Future<HermesSnapshot> opening) {
    _holders.update(sessionId, (n) => n + 1, ifAbsent: () => 1);
    final lease = SessionLease._(this, sessionId, _profiles[sessionId]);
    lease._snapshot = opening.then(
      (snapshot) => snapshot,
      onError: (Object error, StackTrace stack) {
        // The others go on with the session. Whoever comes next asks again.
        if (identical(_openings[sessionId], opening)) {
          _openings.remove(sessionId);
        }
        lease.release();
        Error.throwWithStackTrace(error, stack);
      },
    )..ignore();
    return lease;
  }

  void _release(String sessionId) {
    final left = (_holders[sessionId] ?? 1) - 1;
    if (left > 0) {
      _holders[sessionId] = left;
      return;
    }
    _holders.remove(sessionId);
    _openings.remove(sessionId);
    _profiles.remove(sessionId);
    _connection.closeSession(sessionId).catchError((Object error) {
      _log.info('Could not let go of a session: ${error.runtimeType}');
    });
  }

  /// Forgets the counts without closing anything, when the connection itself
  /// is closing.
  void clear() {
    _holders.clear();
    _openings.clear();
    _profiles.clear();
  }
}

/// One holder of a session.
final class SessionLease {
  SessionLease._(this._leases, this.sessionId, this.profile);

  final SessionLeases _leases;
  final String sessionId;

  /// The agent of the session, if it was said.
  final String? profile;
  late final Future<HermesSnapshot> _snapshot;
  bool _isReleased = false;

  /// The state of the session when it was opened. Errors are also shown as
  /// frames of the connection, so not awaiting this is fine.
  Future<HermesSnapshot> get snapshot => _snapshot;

  void release() {
    if (_isReleased) return;
    _isReleased = true;
    _leases._release(sessionId);
  }
}
