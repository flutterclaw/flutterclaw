import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../wire/server_info.dart';
import 'client_identity.dart';
import 'failure.dart';
import 'identified_socket.dart';

/// What the client remembers about its sessions when it greets the server.
final class HelloPositions {
  const HelloPositions({
    this.watermarks = const {},
    this.epochs = const {},
    this.profiles = const {},
    this.processEpoch,
  });

  /// The last applied sequence by session id, at most [maxSessions].
  final Map<String, int> watermarks;
  final Map<String, String> epochs;
  final Map<String, String> profiles;
  final String? processEpoch;

  /// More are refused by the server.
  static const int maxSessions = 256;
}

/// What the server answered to the greeting.
final class HelloResult {
  const HelloResult({
    required this.features,
    this.replays = const {},
    this.openRequests = const [],
  });

  final HermesServerFeatures features;

  /// Undecoded replay windows by session id. Empty from servers that do not
  /// combine the greeting with the replay.
  final Map<String, JsonMap> replays;

  /// Requests that still wait for an answer.
  final List<JsonMap> openRequests;
}

typedef EventSink = void Function(JsonMap params);
typedef ServerRequestSink = void Function(
  Object id,
  String method,
  JsonMap params,
);

/// One socket to a server, from the first frame to the close.
final class GatewayLink {
  GatewayLink(
    MessageSocket socket, {
    required this._identity,
    required this._onEvent,
    required this._onRequest,
    required void Function() onActivity,
    Logger? logger,
  }) : _socket = IdentifiedSocket(socket),
       _log = logger ?? Logger('fc.hermes.link') {
    _peer = JsonRpcPeer(
      _socket,
      onRequest: _receiveRequest,
      onNotification: _receiveNotification,
      onActivity: onActivity,
      logger: _log,
    );
    unawaited(_peer.done.then(_failReady));
  }

  /// The server speaks first; silence means that it is no Hermes gateway.
  static const Duration readyTimeout = Duration(seconds: 15);
  static const Duration helloTimeout = Duration(seconds: 10);

  /// How much replay the greeting may carry. The rest comes in pages.
  static const int helloReplayBytes = 65536;

  final IdentifiedSocket _socket;
  final HermesClientIdentity _identity;
  final EventSink _onEvent;
  final ServerRequestSink _onRequest;
  final Logger _log;
  late final JsonRpcPeer _peer;
  final Completer<HermesReady> _ready = Completer();
  int _pings = 0;

  Future<SocketClose> get done => _peer.done;

  bool get isOpen => _peer.isOpen;

  /// Waits for the first frame. Only the first one counts: a later one cannot
  /// change the protocol of a connection.
  Future<HermesReady> waitUntilReady() => _ready.future.timeout(
    readyTimeout,
    onTimeout: () => throw const HermesFailure(
      HermesFailureKind.protocolError,
      detail: 'The server did not introduce itself',
    ),
  );

  /// Introduces the client and asks for what it missed.
  Future<HelloResult> greet(HermesReady ready, HelloPositions positions) async {
    if (ready.supportsHello) {
      try {
        final answer = await _peer.call(
          'client.hello',
          _helloParams(ready, positions),
          helloTimeout,
        );
        final result = HelloResult(
          features: HermesServerFeatures.fromJson(
            answer.object('capabilities_result') ?? const {},
          ),
          replays: {
            for (final window in answer.objects('per_session_replay'))
              ?window.str('session_id'): window,
          },
          openRequests: answer.objects('open_requests'),
        );
        await _introduce();
        return result;
      } on RpcError catch (error) {
        _log.info('client.hello refused, using the older greeting: $error');
      } on TimeoutException {
        _log.info('client.hello timed out, using the older greeting');
      }
    }
    return _greetLegacy();
  }

  Future<HelloResult> _greetLegacy() async {
    var features = const HermesServerFeatures();
    try {
      features = HermesServerFeatures.fromJson(
        await _peer.call('client.capabilities', {
          'server_requests': true,
        }, helloTimeout),
      );
    } on RpcError catch (error) {
      // Servers from before capabilities still chat; they only cannot ask.
      _log.info('client.capabilities refused: $error');
    }
    await _introduce();
    return HelloResult(features: features);
  }

  /// In a call of its own, because a server that does not know the label
  /// refuses the whole call that carries it.
  Future<void> _introduce() async {
    try {
      await _peer.call('client.capabilities', {
        'client': _identity.toJson(),
      }, helloTimeout);
    } on RpcError catch (error) {
      _log.info('The server does not take a client name: $error');
    }
  }

  JsonMap _helloParams(HermesReady ready, HelloPositions positions) => {
    'capabilities': {'server_requests': true, 'client': _identity.toJson()},
    'watermarks': positions.watermarks,
    if (positions.epochs.isNotEmpty) 'session_epochs': positions.epochs,
    if (positions.profiles.isNotEmpty) 'session_profiles': positions.profiles,
    if (positions.watermarks.isNotEmpty)
      'replay_epoch': ?positions.processEpoch,
    if (ready.supportsReplayPaging && positions.watermarks.isNotEmpty)
      'replay_budget_bytes': helloReplayBytes,
  };

  Future<JsonMap> call(String method, JsonMap params, [Duration? timeout]) =>
      _peer.call(method, params, timeout);

  /// Asks for a sign of life. Its answer counts as one like any other frame,
  /// so nobody waits for it.
  void ping() => _peer
      .request('gateway.ping', const {}, const Duration(seconds: 45), _pingId())
      .ignore();

  /// Completes when the server has answered a ping within [limit].
  Future<bool> isAlive(Duration limit) async {
    try {
      await _peer.request('gateway.ping', const {}, limit, _pingId());
      return true;
    } on RpcError {
      // A refusal is an answer.
      return true;
    } on TimeoutException {
      return false;
    } on RpcConnectionClosed {
      return false;
    }
  }

  String _pingId() => 'heartbeat-${++_pings}';

  void respond(Object id, JsonMap result) => _socket.respond(id, result);

  void refuse(Object id, RpcError error) => _socket.refuse(id, error);

  Future<void> close([int code = 1000, String reason = '']) =>
      _peer.close(code, reason);

  void _receiveNotification(String method, JsonMap params) {
    if (method != 'event') return;
    if (!_ready.isCompleted && params.str('type') == 'gateway.ready') {
      _ready.complete(
        HermesReady.fromJson(params.object('payload') ?? const {}),
      );
    }
    _onEvent(params);
  }

  /// The answer is sent by whoever owns the request, once it is known, or
  /// never if the server withdraws it. The peer therefore gets a future that
  /// does not complete.
  Future<Object?> _receiveRequest(String method, JsonMap params) {
    final id = _socket.currentRequestId;
    if (id != null) _onRequest(id, method, params);
    return Completer<Object?>().future;
  }

  void _failReady(SocketClose close) {
    if (_ready.isCompleted) return;
    _ready.future.ignore();
    _ready.completeError(
      closeFailure(close) ??
          HermesFailure(
            HermesFailureKind.connectionLost,
            closeCode: close.code,
            detail: close.reason.isEmpty ? null : close.reason,
          ),
      StackTrace.current,
    );
  }

  /// The failure a server names by its close code, or null for an ordinary
  /// loss.
  static HermesFailure? closeFailure(SocketClose close) {
    final kind = switch (close.code) {
      4403 => HermesFailureKind.refused,
      1011 || 1013 || 4513 || 4514 => HermesFailureKind.serverBusy,
      1009 => HermesFailureKind.protocolError,
      _ => null,
    };
    if (kind == null) return null;
    return HermesFailure(
      kind,
      closeCode: close.code,
      detail: close.reason.isEmpty ? null : close.reason,
    );
  }
}
