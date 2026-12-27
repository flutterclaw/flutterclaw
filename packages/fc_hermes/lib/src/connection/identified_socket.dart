import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// Remembers the message being delivered, to find out the id of a request.
///
/// `JsonRpcPeer` hands a request to its handler without the id, but Hermes
/// withdraws and repeats requests by id. The peer calls its handler while it
/// processes the message, so at that moment [currentRequestId] is the right
/// one.
final class IdentifiedSocket implements MessageSocket {
  IdentifiedSocket(this._inner);

  final MessageSocket _inner;
  String _current = '';

  /// The id of the request being delivered, with its original JSON type.
  /// Decodes the message again, which only happens for the rare requests of a
  /// server.
  Object? get currentRequestId => tryDecodeJsonObject(_current)?['id'];

  @override
  late final Stream<String> messages = _inner.messages.map(
    (message) => _current = message,
  );

  @override
  Future<SocketClose> get done => _inner.done;

  @override
  bool get isOpen => _inner.isOpen;

  @override
  String? get protocol => _inner.protocol;

  @override
  void send(String message) => _inner.send(message);

  @override
  Future<void> close([int code = 1000, String reason = '']) =>
      _inner.close(code, reason);

  void respond(Object id, JsonMap result) =>
      send(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));

  void refuse(Object id, RpcError error) =>
      send(jsonEncode({'jsonrpc': '2.0', 'id': id, 'error': error.toJson()}));
}
