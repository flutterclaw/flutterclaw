part of 'hermes_connection.dart';

/// Requests and events that come from the server.
extension _ServerSide on HermesConnection {
  void _receiveEvent(CancelToken life, JsonMap params) {
    if (life.isCancelled) return;
    if (params.str('type') == 'request.cancel') {
      final id = params.object('payload')?.str('id');
      if (id != null) {
        _requests.withdraw(id);
        device?.withdrawn(id);
      }
    }
    _sessions.receive(params);
  }

  void _receiveRequest(
    CancelToken life,
    Object id,
    String method,
    JsonMap params,
  ) {
    // It may have been withdrawn while it waited for the greeting.
    if (life.isCancelled || _requests.isWithdrawn('$id')) return;
    final link = _link;
    if (link == null) {
      _early.add(() => _receiveRequest(life, id, method, params));
      return;
    }
    if (method.startsWith('device.')) {
      unawaited(_answerDevice(link, id, method, params));
      return;
    }
    if (!_takeRequest(link, id, method, params)) {
      link.refuse(id, _unknownMethod(method));
    }
  }

  bool _takeRequest(
    GatewayLink link,
    Object id,
    String method,
    JsonMap params,
  ) {
    final sessionId = _sessions.idOf(params.str('session_id') ?? '');
    return _requests.receive(
      id: '$id',
      method: method,
      params: params,
      sessionId: sessionId,
      respond: (result) => link.respond(id, result),
      refuse: (error) => link.refuse(id, error),
      onAdded: () => _sessions.placeRequest(sessionId, '$id'),
    );
  }

  /// Takes the requests a server lists as open after a reconnect. They are not
  /// addressed to us alone, so one we cannot show is left to others.
  void _takeOpenRequests(GatewayLink link, List<JsonMap> requests) {
    for (final request in requests) {
      final id = request['id'];
      final method = request.str('method');
      if (id == null || method == null || method.startsWith('device.')) {
        continue;
      }
      _takeRequest(link, id, method, request.object('params') ?? const {});
    }
  }

  Future<void> _answerDevice(
    GatewayLink link,
    Object id,
    String method,
    JsonMap params,
  ) async {
    final port = device;
    if (port == null) {
      link.refuse(id, _unknownMethod(method));
      return;
    }
    try {
      link.respond(id, await port.handle('$id', method, params));
    } on RpcError catch (error) {
      link.refuse(id, error);
    } on JsonShapeError catch (error) {
      link.refuse(id, RpcError(RpcError.invalidParamsCode, error.message));
    } on CancelledException {
      // Withdrawn: the server wants no answer.
    } on Object catch (error, stack) {
      _log.severe('$method failed', redactSecrets('$error'), stack);
      link.refuse(
        id,
        const RpcError(RpcError.internalErrorCode, 'Internal error'),
      );
    }
  }

  Future<void> _declareDevice(GatewayLink link, JsonMap descriptor) =>
      link.call('client.capabilities', {'device': descriptor});

  RpcError _unknownMethod(String method) => RpcError(
    RpcError.methodNotFoundCode,
    'unknown method: $method',
    data: const {'reason': 'unknown_method'},
  );
}
