import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart';

import '../json.dart';
import '../redact.dart';
import 'message_socket.dart';

/// An error carried by a JSON-RPC response.
final class RpcError implements Exception {
  const RpcError(this.code, this.message, {this.data});

  factory RpcError.fromJson(JsonMap json) => RpcError(
    json.integer('code') ?? internalErrorCode,
    json.str('message') ?? 'Unknown error',
    data: json['data'],
  );

  static const int parseErrorCode = -32700;
  static const int invalidRequestCode = -32600;
  static const int methodNotFoundCode = -32601;
  static const int invalidParamsCode = -32602;
  static const int internalErrorCode = -32603;

  final int code;
  final String message;
  final Object? data;

  /// `data` as an object, or an empty map.
  JsonMap get details => asJsonMap(data) ?? const {};

  /// The machine-readable reason Hermes puts in `data.reason`.
  String? get reason => details.str('reason');

  JsonMap toJson() => {
    'code': code,
    'message': message,
    if (data != null) 'data': data,
  };

  @override
  String toString() => 'RpcError($code, ${redactSecrets(message)})';
}

/// The connection ended before the peer answered. The request may or may not
/// have been carried out.
final class RpcConnectionClosed implements Exception {
  const RpcConnectionClosed(this.close);

  final SocketClose close;

  @override
  String toString() => 'Connection closed ($close) before a response arrived';
}

/// Answers a request from the peer. The returned value becomes `result`; a
/// thrown [RpcError] becomes `error`; anything else becomes an internal error.
typedef RpcRequestHandler = FutureOr<Object?> Function(
  String method,
  JsonMap params,
);

typedef RpcNotificationHandler = void Function(String method, JsonMap params);

/// A symmetric JSON-RPC 2.0 endpoint over a [MessageSocket].
///
/// Both sides can send requests. Responses may come back in any order, request
/// ids are echoed with their original JSON type, and every request from the
/// peer is answered exactly once.
final class JsonRpcPeer {
  JsonRpcPeer(
    this.socket, {
    required this._onRequest,
    required this._onNotification,
    this.onActivity,
    this.idPrefix = 'r',
    this.defaultTimeout = const Duration(seconds: 120),
    Logger? logger,
  }) : _log = logger ?? Logger('fc.rpc') {
    _subscription = socket.messages.listen(_receive);
    unawaited(socket.done.then(_closed));
  }

  final MessageSocket socket;

  /// Called for every message received, before it is handled. Used as the sign
  /// of life by heartbeats.
  final void Function()? onActivity;

  /// Our request ids are `<prefix><n>`, so two peers sharing a socket never
  /// confuse each other's requests.
  final String idPrefix;
  final Duration defaultTimeout;
  final RpcRequestHandler _onRequest;
  final RpcNotificationHandler _onNotification;
  final Logger _log;
  final Map<String, _Pending> _pending = {};
  late final StreamSubscription<String> _subscription;
  int _nextId = 0;

  bool get isOpen => socket.isOpen;

  Future<SocketClose> get done => socket.done;

  int get pendingCount => _pending.length;

  /// Sends a request and returns its result.
  ///
  /// Throws [RpcError] if the peer refuses, [TimeoutException] if it does not
  /// answer in time, and [RpcConnectionClosed] if the connection ends first.
  Future<Object?> request(
    String method, [
    JsonMap params = const {},
    Duration? timeout,
    String? id,
  ]) {
    if (!isOpen) {
      return Future.error(const RpcConnectionClosed(SocketClose(1006)));
    }
    final requestId = id ?? '$idPrefix${++_nextId}';
    final limit = timeout ?? defaultTimeout;
    final completer = Completer<Object?>();
    final timer = Timer(limit, () {
      _pending.remove(requestId);
      completer.completeError(
        TimeoutException('No answer to $method', limit),
        StackTrace.current,
      );
    });
    _pending[requestId] = _Pending(completer, timer);
    _send({
      'jsonrpc': '2.0',
      'id': requestId,
      'method': method,
      'params': params,
    });
    return completer.future;
  }

  /// Like [request], for methods whose result is an object.
  Future<JsonMap> call(
    String method, [
    JsonMap params = const {},
    Duration? timeout,
  ]) async => asJsonMap(await request(method, params, timeout)) ?? const {};

  void notify(String method, JsonMap params) =>
      _send({'jsonrpc': '2.0', 'method': method, 'params': params});

  /// Sends an already encoded message, so a frame that goes to many
  /// connections is serialised once.
  void sendEncoded(String message) => socket.send(message);

  Future<void> close([int code = 1000, String reason = '']) =>
      socket.close(code, reason);

  void _send(JsonMap message) => socket.send(jsonEncode(message));

  void _receive(String text) {
    onActivity?.call();
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      _sendError(null, const RpcError(RpcError.parseErrorCode, 'Parse error'));
      return;
    }
    // JSON-RPC allows batches. Neither reference peer sends them, but
    // answering costs nothing.
    if (decoded is List<Object?>) {
      decoded.forEach(_dispatch);
    } else {
      _dispatch(decoded);
    }
  }

  void _dispatch(Object? decoded) {
    final message = asJsonMap(decoded);
    if (message == null) {
      _sendError(
        null,
        const RpcError(RpcError.invalidRequestCode, 'Invalid request'),
      );
      return;
    }
    final id = message['id'];
    final method = message.str('method');
    if (method != null) {
      final rawParams = message['params'];
      final params = rawParams == null
          ? <String, Object?>{}
          : asJsonMap(rawParams);
      if (id == null) {
        if (params != null) _onNotification(method, params);
      } else if (params == null) {
        _sendError(
          id,
          const RpcError(
            RpcError.invalidParamsCode,
            'params must be an object',
          ),
        );
      } else {
        unawaited(_answer(id, method, params));
      }
      return;
    }
    if (id != null) _settle('$id', message);
    // A response without an id reports that the peer could not parse one of
    // our messages. There is nothing to correlate it with.
  }

  Future<void> _answer(Object id, String method, JsonMap params) async {
    try {
      final result = await _onRequest(method, params);
      _send({'jsonrpc': '2.0', 'id': id, 'result': result});
    } on RpcError catch (error) {
      _sendError(id, error);
    } on Object catch (error, stack) {
      _log.severe('Handler for $method failed', redactSecrets('$error'), stack);
      _sendError(
        id,
        const RpcError(RpcError.internalErrorCode, 'Internal error'),
      );
    }
  }

  void _sendError(Object? id, RpcError error) =>
      _send({'jsonrpc': '2.0', 'id': id, 'error': error.toJson()});

  void _settle(String id, JsonMap message) {
    final pending = _pending.remove(id);
    if (pending == null) return;
    pending.timer.cancel();
    final error = message.object('error');
    if (error != null) {
      pending.completer.completeError(
        RpcError.fromJson(error),
        StackTrace.current,
      );
    } else {
      pending.completer.complete(message['result']);
    }
  }

  void _closed(SocketClose close) {
    unawaited(_subscription.cancel());
    final waiting = List.of(_pending.values);
    _pending.clear();
    for (final pending in waiting) {
      pending.timer.cancel();
      pending.completer.completeError(
        RpcConnectionClosed(close),
        StackTrace.current,
      );
    }
  }
}

final class _Pending {
  _Pending(this.completer, this.timer);

  final Completer<Object?> completer;
  final Timer timer;
}
