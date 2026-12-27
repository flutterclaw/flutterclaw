part of 'hermes_connection.dart';

/// Bringing the open sessions up to date after a reconnect.
extension _Syncing on HermesConnection {
  HelloPositions _positions(HermesReady ready) {
    if (!ready.isCanonical) return const HelloPositions();
    final known = [
      for (final session in _sessions.inOrder(focusedSession))
        if (session.hasSnapshot && !session.hasGap && !session.isStale) session,
    ].take(HelloPositions.maxSessions);
    return HelloPositions(
      watermarks: {for (final s in known) s.liveId: s.cursor.sequence},
      epochs: {for (final s in known) s.liveId: ?s.cursor.epoch},
      profiles: {for (final s in known) s.liveId: ?s.profile},
      processEpoch: _ready?.replayEpoch,
    );
  }

  Future<void> _syncAll(
    CancelToken life,
    GatewayLink link,
    HelloResult hello,
  ) async {
    final sessions = _sessions.inOrder(focusedSession);
    final sync = _syncOn(link);
    if (sessions.isNotEmpty) {
      await _syncOne(life, sync, sessions.first, hello.replays);
      await Future.wait([
        for (final session in sessions.skip(1))
          _syncOne(life, sync, session, hello.replays),
      ]);
    }
    if (!life.isCancelled) _requests.forgetUndelivered();
  }

  SessionSync _syncOn(GatewayLink link) => SessionSync(
    link: link,
    ready: _ready!,
    sessions: _sessions,
    isCurrent: () => identical(link, _link),
    onOpenRequests: (requests) => _takeOpenRequests(link, requests),
  );

  Future<void> _syncOne(
    CancelToken life,
    SessionSync sync,
    OpenSession session, [
    Map<String, JsonMap> replays = const {},
  ]) async {
    try {
      await sync.run(session, replay: replays[session.liveId]);
    } on RpcError catch (error, stack) {
      if (life.isCancelled) return;
      if (_isPassing(error)) {
        _log.info('Could not open a session yet: $error');
        _dropLink('The server is not ready');
        return;
      }
      _loseSession(session, error.reason ?? error.message, error, stack);
    } on JsonShapeError catch (error, stack) {
      _loseSession(session, 'invalid_answer', error, stack);
    } on TimeoutException {
      if (!life.isCancelled) _dropLink('The server did not answer');
    } on CancelledException {
      // Closed in the meantime.
    } on RpcConnectionClosed {
      // The next connection starts over.
    }
  }

  void _loseSession(
    OpenSession session,
    String reason,
    Object error,
    StackTrace stack,
  ) {
    _sessions
      ..remove(session.id)
      ..emitLocal(
        session,
        SessionUnavailableEvent(reason),
        'session.unavailable',
      );
    session.fail(error, stack);
  }

  /// Refusals that end by themselves when the server is ready again.
  static bool _isPassing(RpcError error) => const {
    'storage_unavailable',
    'runtime_draining',
    'runtime_retired',
  }.contains(error.reason);

  void _resync(OpenSession session) {
    final link = _link;
    final life = _life;
    if (link == null || life == null) return;
    session
      ..hasGap = true
      ..synced = (Completer()..future.ignore());
    unawaited(_syncOne(life, _syncOn(link), session));
  }
}
