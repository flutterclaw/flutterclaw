import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../api/api_error.dart';
import '../api/run_book.dart';
import '../api/task_starter.dart';
import '../auth/client_record.dart';
import '../auth/client_store.dart' show keyPrefix;
import '../context.dart';
import '../live_connections.dart';
import '../server/gateway_socket.dart';

final Logger _log = Logger('gateway.version1');

/// Lets in programs that were made for the WebSocket of version 1 of the app. It
/// used the port that OpenClaw clients use now, and frames that look alike, but
/// its `connect` names no version of the protocol and has the token at the top.
/// No client of OpenClaw sends that, so the two cannot be confused.
/// They sign in with the key they have and send messages. The API server has
/// something for everything else.
final class VersionOneDoor {
  VersionOneDoor(this._context, this._tasks);

  final GatewayContext _context;
  final TaskStarter _tasks;
  final Set<VersionOneClient> _open = {};

  /// Whether the first [frame] of a connection is one of version 1.
  static bool isKnock(Object? frame) {
    if (frame is! JsonMap || frame['type'] != 'req') return false;
    final params = frame['params'];
    return frame['method'] == 'connect' &&
        params is JsonMap &&
        params['token'] is String &&
        !params.containsKey('minProtocol') &&
        !params.containsKey('client');
  }

  /// Takes over a connection that began with [knock].
  VersionOneClient open(GatewaySocket socket, JsonMap knock) {
    final client = VersionOneClient._(this, socket);
    _open.add(client);
    unawaited(client._connect(knock));
    return client;
  }

  Future<void> close() => Future.wait([
    for (final client in [..._open]) client._socket.close(1001, 'closing'),
  ]);
}

/// One such program.
final class VersionOneClient implements LiveConnection {
  VersionOneClient._(this._door, this._socket)
    : connectedAt = _door._context.clock.now();

  final VersionOneDoor _door;
  final GatewaySocket _socket;

  @override
  final String id = newUuid();

  @override
  final DateTime connectedAt;

  @override
  Caller? caller;

  @override
  String get protocol => 'openclaw';

  @override
  String? get app => null;

  @override
  String get address => _socket.peer.address;

  @override
  bool get isLocal => _socket.peer.isLoopback;

  @override
  void signOut() => unawaited(_socket.close(4001, 'key removed'));

  /// The connection is over.
  void gone() {
    _door._open.remove(this);
    if (caller != null) _door._context.connections.remove(this);
  }

  /// A good key is accepted at once, so what comes before that is not answered.
  void take(String text) {
    if (caller == null) return;
    final Object? frame;
    try {
      frame = jsonDecode(text);
    } on FormatException {
      return; // As version 1.
    }
    if (frame is JsonMap && frame['type'] == 'req') unawaited(_answer(frame));
  }

  Future<void> _connect(JsonMap knock) async {
    final auth = _door._context.auth;
    final token = asJsonMap(knock['params'])!.requireStr('token').trim();
    final found = auth.ofToken(token, _socket.peer).caller;
    // A key that was made here belongs to a program that knows a protocol with
    // more care, and one of another agent never gets this far.
    if (found?.client?.kind != ClientKind.accessKey ||
        token.startsWith(keyPrefix)) {
      await auth.penalty(_socket.peer);
      _fail(knock, 'Unauthorized: invalid or missing gateway token');
      return _socket.close(1008, 'unauthorized');
    }
    _socket.liftQuota();
    caller = found;
    _door._context.connections.add(this);
    _greet(knock);
  }

  void _greet(JsonMap frame) => _succeed(frame, const {
    'type': 'hello-ok',
    'protocol': 3,
    'policy': {'tickIntervalMs': 15000},
  });

  Future<void> _answer(JsonMap frame) async {
    final now = _door._context.auth.refreshed(caller!);
    if (now == null) return signOut();
    try {
      switch (frame['method']) {
        case 'connect':
          _greet(frame);
        case 'chat.send':
          _succeed(
            frame,
            await _send(asJsonMap(frame['params']) ?? const {}, now.principal),
          );
        case final method:
          _fail(
            frame,
            'The method $method of version 1 no longer exists. '
            'The API server has one for the same purpose',
          );
      }
    } on ApiError catch (error) {
      _fail(frame, error.message);
    } on RuntimeRefusal catch (refusal) {
      _fail(frame, ApiError.of(refusal).message);
    } on Object catch (error, stack) {
      _log.severe('A message could not be sent', error, stack);
      _fail(frame, 'The message could not be sent');
    }
  }

  /// Answers when the agent is done, as version 1 did.
  Future<JsonMap> _send(JsonMap params, Principal by) async {
    String text(String name) => switch (params[name]) {
      final String text when text.trim().isNotEmpty => text.trim(),
      _ => throw ApiError(400, "Missing '$name'"),
    };
    final message = text('text');
    final name = params['sessionKey'] == null
        ? '${text('channelType')}:${text('chatId')}'
        : text('sessionKey');
    final turn = await _door._tasks.start(
      message,
      name: name,
      nonce: newUuidHex(),
      by: by,
      agentId: _door._context.runtime.agents.defaultAgent.id,
    );
    await turn.result;
    return {'messageId': RunBook.idOf(turn.admission), 'sessionKey': name};
  }

  void _succeed(JsonMap to, JsonMap payload) =>
      _reply(to, {'ok': true, 'payload': payload});

  void _fail(JsonMap to, String message) => _reply(to, {
    'ok': false,
    'error': {'message': message},
  });

  void _reply(JsonMap to, JsonMap content) => _socket.send(
    jsonEncode({'type': 'res', 'id': to['id'] ?? newUuid(), ...content}),
  );
}
