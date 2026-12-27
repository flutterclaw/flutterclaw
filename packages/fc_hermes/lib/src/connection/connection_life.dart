part of 'hermes_connection.dart';

/// Connecting, losing and retrying.
extension _Life on HermesConnection {
  void _connect() {
    if (!_wanted) return;
    _retry?.cancel();
    _retry = null;
    if (needsNetwork && !_online) {
      _setState(const HermesWaitingForNetwork());
      return;
    }
    final life = _life = CancelToken();
    _setState(HermesConnecting(lastFailure: _lastFailure));
    unawaited(_attempt(life));
  }

  Future<void> _attempt(CancelToken life) async {
    GatewayLink? link;
    try {
      final socket = await _dial(life);
      if (life.isCancelled) {
        await socket.close();
        return;
      }
      link = GatewayLink(
        socket,
        identity: identity,
        onEvent: (params) => _receiveEvent(life, params),
        onRequest: (id, method, params) =>
            _receiveRequest(life, id, method, params),
        onActivity: _heartbeat.sign,
        logger: _log,
      );
      final ready = await life.race(link.waitUntilReady());
      final hello = await life.race(link.greet(ready, _positions(ready)));
      _establish(life, link, ready, hello);
    } on CancelledException {
      await link?.close();
      // Without effect if this attempt was the one that was given up. The
      // other case is a server on this phone that is closing.
      _fail(life, const HermesFailure(HermesFailureKind.unreachable));
    } on HermesFailure catch (failure) {
      await link?.close();
      _fail(life, failure);
    } on RpcConnectionClosed catch (error) {
      _fail(life, _failureOf(error.close));
    } on TimeoutException {
      await link?.close();
      _fail(
        life,
        const HermesFailure(
          HermesFailureKind.protocolError,
          detail: 'The server did not answer the greeting',
        ),
      );
    } on Object catch (error, stack) {
      // Also a programming error must not leave the app connecting for ever.
      await link?.close();
      _log.warning('Could not connect', redactSecrets('$error'), stack);
      _fail(
        life,
        HermesFailure(
          HermesFailureKind.unreachable,
          detail: redactSecrets('$error'),
        ),
      );
    }
  }

  void _establish(
    CancelToken life,
    GatewayLink link,
    HermesReady ready,
    HelloResult hello,
  ) {
    if (life.isCancelled) return;
    _openedAt = _clock.elapsed();
    if (ready.replayEpoch != _ready?.replayEpoch) {
      for (final session in _sessions.all) {
        // Numbered by the process that is gone.
        if (session.cursor.epoch == null) session.hasGap = true;
      }
    }
    _ready = ready;
    _features = hello.features;
    _link = link;
    _lastFailure = null;
    _startHeartbeat();
    _setState(HermesConnected(ready: ready, features: hello.features));
    device?.connected(
      hello.features,
      (descriptor) => _declareDevice(link, descriptor),
    );
    _takeOpenRequests(link, hello.openRequests);
    final early = _early;
    _early = [];
    for (final receive in early) {
      receive();
    }
    unawaited(_syncAll(life, link, hello));
    unawaited(link.done.then((close) => _fail(life, _failureOf(close))));
  }

  HermesFailure _failureOf(SocketClose close) =>
      GatewayLink.closeFailure(close) ??
      HermesFailure(
        HermesFailureKind.connectionLost,
        closeCode: close.code,
        detail: close.reason.isEmpty ? null : close.reason,
      );

  /// Ends the attempt or connection [life] and decides what comes next.
  void _fail(CancelToken life, HermesFailure failure) {
    if (life.isCancelled || !identical(life, _life)) return;
    _abandon('Lost');
    _lastFailure = failure;
    if (!_wanted) return;
    if (needsNetwork && !_online) {
      _setState(const HermesWaitingForNetwork());
    } else if (failure.closeCode == 4401 && !_retriedSignedOut) {
      // The ticket was refused or the session ended. A new attempt gets a new
      // ticket, or learns that signing in is needed.
      _retriedSignedOut = true;
      _connect();
    } else if (failure.closeCode == 4401) {
      _setState(
        const HermesBlocked(
          HermesFailure(HermesFailureKind.signInNeeded, closeCode: 4401),
        ),
      );
    } else if (failure.isTransient) {
      final delay = _policy.next();
      _setState(HermesRetrying(failure: failure, retryIn: delay));
      _retry = Timer(delay, _connect);
    } else {
      _setState(HermesBlocked(failure));
    }
  }

  /// Forgets the current attempt or connection. Returns its link for closing.
  GatewayLink? _abandon(String reason) {
    _retry?.cancel();
    _retry = null;
    _heartbeat.stop();
    _early = [];
    final link = _link;
    _link = null;
    final life = _life;
    _life = null;
    life?.cancel(reason);
    if (link != null) {
      final lifetime = _clock.elapsed() - _openedAt;
      _policy.connectionClosed(lifetime);
      if (lifetime >= HermesConnection._provenAfter) _retriedSignedOut = false;
      _sessions.connectionLost();
      _requests.connectionLost();
      device?.disconnected();
    }
    return link;
  }

  /// Gives up a socket that looks open but is not.
  void _dropLink(String reason) {
    final link = _link;
    final life = _life;
    if (link == null || life == null) return;
    _fail(
      life,
      HermesFailure(HermesFailureKind.connectionLost, detail: reason),
    );
    unawaited(link.close());
  }

  /// Asks for one sign of life. Servers without a heartbeat refuse the ping,
  /// which is a sign as well.
  Future<void> _verify() async {
    final link = _link;
    if (link == null) return;
    final isAlive = await link.isAlive(HermesConnection.probeTimeout);
    if (isAlive || !identical(link, _link)) return;
    _policy.reset();
    _dropLink('No sign of life after a pause');
  }

  void _startHeartbeat() {
    if (_attentive && _ready?.hasHeartbeat == true) _heartbeat.start();
  }

  void _setState(HermesConnectionState state) {
    _state = state;
    if (!_states.isClosed) _states.add(state);
  }
}
