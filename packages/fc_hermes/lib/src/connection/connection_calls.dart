part of 'hermes_connection.dart';

/// Requests to the server.
extension HermesCalls on HermesConnection {
  /// Opens a session and follows it until [closeSession].
  ///
  /// The returned snapshot also comes through [HermesConnection.frames], in
  /// its place among the events. Works while disconnected: it then completes
  /// after the next connection. Opening an open session refreshes it.
  ///
  /// With [loadMessages] off the snapshot has no messages, for chats that are
  /// loaded page by page.
  Future<HermesSnapshot> openSession(
    String sessionId, {
    String? profile,
    bool loadMessages = true,
    CancelToken? cancel,
  }) async {
    if (_state is HermesClosed) throw const CancelledException('Closed');
    var session = _sessions[sessionId];
    if (session != null && session.firstSnapshot.isCompleted) {
      final open = session;
      return _guard(() => _refresh(open), cancel);
    }
    if (session == null) {
      final link = _link;
      final life = _life;
      session = OpenSession(
        id: sessionId,
        profile: profile,
        loadMessages: loadMessages,
      )..hold();
      _sessions.add(session);
      if (link != null && life != null) {
        unawaited(_syncOne(life, _syncOn(link), session));
      }
    }
    final snapshot = session.firstSnapshot.future;
    session.waiting++;
    try {
      return await (cancel?.race(snapshot) ?? snapshot);
    } on CancelledException {
      if (session.waiting == 1 && identical(_sessions[sessionId], session)) {
        unawaited(closeSession(sessionId));
      }
      rethrow;
    } finally {
      session.waiting--;
    }
  }

  Future<HermesSnapshot> _refresh(OpenSession session) async {
    await session.synced.future;
    return _syncOn(_requireLink()).run(session, refresh: true);
  }

  /// Fetches the transcript again after a change that has rewritten it.
  ///
  /// Never fails, because the change itself has succeeded: if it does not work
  /// now, the complete transcript comes with the next connection.
  Future<void> reloadSession(String sessionId) async {
    final session = _sessions[sessionId];
    if (session == null) return;
    try {
      await _syncOn(_requireLink()).run(session, refresh: true);
    } on Exception catch (error) {
      session.isStale = true;
      _log.info('The transcript will be loaded later: ${error.runtimeType}');
    }
  }

  /// Runs `session.create` with [params] and follows the new session. For
  /// [loadMessages] see [openSession].
  Future<HermesSnapshot> createSession(
    JsonMap params, {
    bool loadMessages = true,
    CancelToken? cancel,
  }) => _guard(() async {
    final link = _requireLink();
    _sessions.beginCreating();
    try {
      final answer = await link.call('session.create', params);
      final snapshot = HermesSnapshot.fromJson(answer);
      if (cancel != null && cancel.isCancelled) {
        // Nobody will ever close it.
        _detach(link, snapshot.liveId, snapshot.subscriptionId).ignore();
        throw CancelledException(cancel.reason);
      }
      final session = OpenSession(
        id: snapshot.sessionId,
        profile: params.text('profile'),
        loadMessages: loadMessages,
        liveId: snapshot.liveId,
      );
      _sessions
        ..add(session)
        ..take(session, snapshot)
        ..emitLocal(
          session,
          SessionSnapshotEvent(snapshot, isContinuation: false),
          'session.snapshot',
        );
      session.firstSnapshot.complete(snapshot);
      session.synced.complete();
      // Created, but the connection is already gone: catch up on the next one.
      if (!identical(link, _link)) session.connectionLost();
      return snapshot;
    } finally {
      if (identical(link, _link)) _sessions.endCreating();
    }
  }, cancel);

  /// Stops following a session. The server keeps it, and a running turn
  /// continues.
  Future<void> closeSession(String sessionId) async {
    final session = _sessions[sessionId];
    if (session == null) return;
    _sessions.remove(sessionId);
    session.fail(
      const CancelledException('The session was closed'),
      StackTrace.current,
    );
    final link = _link;
    if (link == null) return;
    try {
      await _detach(link, session.liveId, session.subscriptionId);
    } on RpcError catch (error) {
      _log.info('The server did not let go of a session: $error');
    } on RpcConnectionClosed {
      // Closing the socket ended the subscription as well.
    } on TimeoutException catch (error) {
      _log.info('$error');
    }
  }

  /// Older servers have no subscriptions, and their `session.close` would stop
  /// a running turn. They let go of idle sessions by themselves.
  Future<void> _detach(
    GatewayLink link,
    String liveId,
    String? subscriptionId,
  ) async {
    if (subscriptionId == null) return;
    await link.call('session.detach', {
      'session_id': liveId,
      'subscription_id': subscriptionId,
    });
  }

  /// The id of a session in requests, for the methods that take a session only
  /// as a hint. Differs from [sessionId] on servers with the older protocol.
  String wireIdOf(String sessionId) =>
      _sessions[sessionId]?.liveId ?? sessionId;

  bool isSessionOpen(String sessionId) => _sessions[sessionId] != null;

  /// Sends a request that is not about a session that is open here.
  ///
  /// Throws [RpcError] if the server refuses, [TimeoutException] if it does
  /// not answer, and [HermesFailure] if there is no connection or it ends
  /// first; the request may then have been carried out.
  Future<JsonMap> call(
    String method, {
    JsonMap params = const {},
    Duration? timeout,
    CancelToken? cancel,
  }) => _guard(() => _requireLink().call(method, params, timeout), cancel);

  /// Sends a request about a session. [build] gets the numbers it may need and
  /// returns the parameters without `session_id`.
  ///
  /// Waits until the session has caught up after a reconnect. The current
  /// protocol only accepts such requests from clients that follow the session;
  /// one that is not open here is followed for the length of the request, for
  /// which [profile] is needed unless it belongs to the default one.
  Future<JsonMap> callSession(
    String method,
    String sessionId, {
    JsonMap Function(SessionPosition position)? build,
    String? profile,
    Duration? timeout,
    CancelToken? cancel,
  }) => _guard(() async {
    var link = _requireLink();
    final session = _sessions[sessionId];
    Future<JsonMap> send(String wireId, SessionPosition at) =>
        link.call(method, {'session_id': wireId, ...?build?.call(at)}, timeout);

    if (session != null) {
      await session.synced.future;
      // Catching up can take more than one connection.
      link = _requireLink();
      return send(
        session.liveId,
        SessionPosition._(session.revision, session.generation),
      );
    }
    if (!isCanonical) return send(sessionId, const SessionPosition._(null, 0));
    final visit = HermesSnapshot.fromJson(
      await link.call('session.resume', {
        'session_id': sessionId,
        'profile': ?profile,
        'defer_history': true,
        'omit_messages': true,
      }),
    );
    try {
      return await send(
        visit.liveId,
        SessionPosition._(visit.revision, visit.executionGeneration ?? 0),
      );
    } finally {
      if (link.isOpen && _sessions[sessionId] == null) {
        _detach(link, visit.liveId, visit.subscriptionId).ignore();
      }
    }
  }, cancel);

  /// Whether events of the session [sessionId] that have arrived are kept back,
  /// because it is being brought up to date.
  bool isCatchingUp(String sessionId) => _sessions[sessionId]?.isHeld ?? false;

  /// Completes when every event of the session [sessionId] that has arrived is in
  /// [HermesConnection.frames]. While the session is brought up to date they are
  /// kept back, and the answer to a request can get ahead of them.
  Future<void> eventsArrived(String sessionId) async =>
      await _sessions[sessionId]?.whenReleased();

  /// The version of the session [sessionId] that is known now, if it is open.
  /// Everything it has is in what is read from the server after this.
  SessionPosition? positionOf(String sessionId) =>
      switch (_sessions[sessionId]) {
        null => null,
        final session => SessionPosition._(
          session.revision,
          session.generation,
        ),
      };

  /// Tells the connection what a change returned, before its event arrives, so
  /// that the next change is based on it.
  void noteMutation(HermesMutation mutation) =>
      _sessions[_sessions.idOf(mutation.sessionId)]?.noteRevision(
        mutation.revision,
        mutation.executionGeneration,
      );

  /// The server has closed request [requestId] because of another call.
  void settleRequest(String requestId) => _requests.withdraw(requestId);

  ServerRequest? findRequest(String requestId) => _requests.find(requestId);

  GatewayLink _requireLink() =>
      _link ??
      (throw switch (_state) {
        HermesBlocked(:final failure) ||
        HermesRetrying(:final failure) => failure,
        HermesWaitingForNetwork() => const HermesFailure(
          HermesFailureKind.offline,
        ),
        _ => const HermesFailure(
          HermesFailureKind.connectionLost,
          detail: 'Not connected',
        ),
      });

  Future<T> _guard<T>(Future<T> Function() work, CancelToken? cancel) async {
    try {
      cancel?.throwIfCancelled();
      final result = work();
      return await (cancel?.race(result) ?? result);
    } on RpcConnectionClosed catch (error) {
      throw _failureOf(error.close);
    }
  }
}

/// The version of a session a request is based on.
final class SessionPosition {
  const SessionPosition._(this.revision, this.generation);

  /// Null on servers without revisions.
  final int? revision;
  final int generation;
}
