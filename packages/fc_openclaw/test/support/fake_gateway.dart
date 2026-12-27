import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import 'fixtures.dart';

/// Answers one request; the returned value becomes the payload.
typedef MethodHandler = Object? Function(JsonMap params, FakePeer peer);

/// Thrown by a [MethodHandler] to answer with an error.
final class Refusal implements Exception {
  const Refusal(
    this.code,
    this.message, {
    this.details,
    this.retryable,
    this.retryAfterMs,
  });

  final String code;
  final String message;
  final JsonMap? details;
  final bool? retryable;
  final int? retryAfterMs;

  JsonMap toJson() => withoutNulls({
    'code': code,
    'message': message,
    'details': details,
    'retryable': retryable,
    'retryAfterMs': retryAfterMs,
  });
}

/// Returned by a [MethodHandler] that answers later, or never, by itself.
const noAnswer = _NoAnswer();

final class _NoAnswer {
  const _NoAnswer();
}

/// An in-memory gateway that behaves like the measured one where it matters:
/// challenge first, closed schemas, sequence numbers per connection.
final class FakeGateway {
  FakeGateway(this._clock);

  final Clock _clock;

  /// How far the gateway's clock is ahead of the phone's.
  Duration clockLead = Duration.zero;
  int get nowMs => _clock.now().add(clockLead).millisecondsSinceEpoch;
  bool isDown = false;
  bool isSilent = false;

  /// Hosts that accept a connection but never send a challenge.
  final Set<String> silentHosts = {};

  /// What dialing a host throws.
  final Map<String, Exception> failures = {};

  /// Decides on `connect`: returns the `auth` member of the welcome or throws
  /// a [Refusal].
  JsonMap Function(JsonMap params) onConnect = (params) => {
    'role': params['role'],
    'scopes': params['scopes'],
    'method': 'token',
  };

  /// What the welcome waits for, once [onConnect] has decided.
  Future<void>? welcomeAfter;

  final Map<String, MethodHandler> methods = {};
  final List<FakePeer> peers = [];

  /// Requests that the real gateway would refuse for their shape.
  final List<String> schemaProblems = [];
  final List<Uri> dialed = [];

  FakePeer get peer => peers.last;

  Future<MessageSocket> connect(
    Uri url, {
    required Duration timeout,
    String? tlsFingerprint,
  }) async {
    dialed.add(url);
    if (isDown) throw const SocketException('refused');
    if (failures[url.host] case final failure?) throw failure;
    final pair = MessageSocketPair();
    final isMute = isSilent || silentHosts.contains(url.host);
    peers.add(FakePeer._(this, pair.server, isMute: isMute));
    return pair.client;
  }
}

/// The gateway's end of one connection.
final class FakePeer {
  FakePeer._(this._gateway, this._socket, {required bool isMute}) {
    _socket.messages.listen(_onMessage);
    _socket.done.then((close) => closedWith = close);
    if (!isMute) {
      event('connect.challenge', {
        'nonce': 'nonce-${_gateway.peers.length}',
        'ts': _gateway.nowMs,
      });
    }
  }

  final FakeGateway _gateway;
  final MessageSocket _socket;
  final List<({String id, String method, JsonMap params})> requests = [];
  SocketClose? closedWith;
  JsonMap? connectParams;
  int _seq = 0;

  bool get isOpen => closedWith == null;

  List<JsonMap> paramsOf(String method) => [
    for (final r in requests)
      if (r.method == method) r.params,
  ];

  void event(String name, Object? payload) => _socket.send(
    jsonEncode({'type': 'event', 'event': name, 'payload': payload}),
  );

  /// Sends an event with the next sequence number, leaving out [skip] of them.
  void broadcast(String name, Object? payload, {int skip = 0}) {
    _seq += skip + 1;
    _socket.send(
      jsonEncode({
        'type': 'event',
        'event': name,
        'payload': payload,
        'seq': _seq,
        'recipientProfileId': 'gateway-owner',
      }),
    );
  }

  void respond(String id, Object? payload) => _socket.send(
    jsonEncode({'type': 'res', 'id': id, 'ok': true, 'payload': payload}),
  );

  void refuse(String id, Refusal refusal) => _socket.send(
    jsonEncode({
      'type': 'res',
      'id': id,
      'ok': false,
      'error': refusal.toJson(),
    }),
  );

  Future<void> close(int code, [String reason = '']) =>
      _socket.close(code, reason);

  void _onMessage(String text) {
    final frame = asJsonMap(jsonDecode(text))!;
    final id = frame.requireStr('id');
    final method = frame.requireStr('method');
    final params = frame.object('params') ?? const {};
    requests.add((id: id, method: method, params: params));
    try {
      final problems = RequestSchemas.instance.check(method, params);
      if (problems.isNotEmpty) {
        _gateway.schemaProblems.add('$method: ${problems.join('; ')}');
        throw Refusal('INVALID_REQUEST', 'invalid $method params');
      }
      if (method == 'connect') {
        connectParams = params;
        final welcome = _welcome(_gateway.onConnect(params));
        final delay = _gateway.welcomeAfter;
        if (delay == null) {
          respond(id, welcome);
        } else {
          delay.then((_) => respond(id, welcome)).ignore();
        }
        return;
      }
      final handler = _gateway.methods[method];
      if (handler == null) {
        throw Refusal('INVALID_REQUEST', 'unknown method: $method');
      }
      final answer = handler(params, this);
      if (answer != noAnswer) respond(id, answer);
    } on Refusal catch (refusal) {
      refuse(id, refusal);
      if (method == 'connect') close(1008, refusal.message);
    }
  }

  JsonMap _welcome(JsonMap auth) => {
    'type': 'hello-ok',
    'protocol': 4,
    'server': {'version': '2026.12.21', 'connId': 'c${_gateway.peers.length}'},
    'features': {
      'methods': [..._gateway.methods.keys],
      'events': ['chat', 'agent'],
      'capabilities': ['node-permission-errors'],
    },
    'snapshot': {
      'presence': <Object?>[],
      'health': <String, Object?>{},
      'stateVersion': {'presence': 1, 'health': 1},
      'uptimeMs': 1000,
      'sessionDefaults': {
        'defaultAgentId': 'main',
        'mainKey': 'main',
        'mainSessionKey': 'agent:main:main',
      },
    },
    'auth': auth,
    'policy': {
      'maxPayload': 100000,
      'maxBufferedBytes': 200000,
      'tickIntervalMs': 30000,
    },
  };
}
