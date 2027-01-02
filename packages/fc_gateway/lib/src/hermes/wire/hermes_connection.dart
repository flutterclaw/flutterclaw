import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../../auth/client_record.dart';
import '../../live_connections.dart';
import '../../server/gateway_socket.dart';
import '../../server/request.dart';
import '../encode/names.dart';
import 'client_sessions.dart';
import 'hermes_client.dart';
import 'hermes_hub.dart';
import 'refusals.dart';
import 'viewer.dart';
import 'wire_frame.dart';

final Logger _log = Logger('gateway.hermes');

/// One client on `/api/ws`.
///
/// Requests are answered as they finish. Those about the same session wait for
/// each other, so that a client may send several without waiting itself.
final class HermesConnection implements LiveConnection, HermesClient, Viewer {
  HermesConnection(
    this._hub,
    this._socket,
    this._caller, {
    required this._peer,
    this._profile,
  }) : connectedAt = _hub.context.clock.now();

  /// A client that has more requests open is broken.
  static const int maxOpenRequests = 512;

  final HermesHub _hub;
  final MessageSocket _socket;
  final Peer _peer;

  /// Name of the agent it works with; null for the default one.
  final String? _profile;
  Caller _caller;

  @override
  final String id = newUuid();

  @override
  final DateTime connectedAt;

  ClientLabel? _label;
  bool _takesRequests = false;
  bool _namesFiles = false;
  bool _isLocalDesktop = false;
  bool _readsTurnsOfRefusals = false;
  int _openRequests = 0;
  bool _isOver = false;

  /// What waits until the client has read an answer, while [_holds] is not 0.
  final List<WireFrame> _held = [];
  int _holds = 0;

  /// By session id, while requests about it run.
  final Map<String, Mutex> _lanes = {};

  @override
  late final ClientSessions sessions = ClientSessions(this, _hub.publisher);

  @override
  Caller get caller => _caller;

  @override
  Principal get principal => _caller.principal;

  @override
  ClientLabel? get label => _label;

  @override
  bool get takesRequests => _takesRequests;

  /// The apps made for this protocol do, and so does whoever asks what the
  /// gateway can do.
  @override
  bool get namesFiles =>
      _namesFiles || const {'desktop', 'webapp', 'tui'}.contains(_label?.kind);

  @override
  bool get misreadsTurns =>
      !_readsTurnsOfRefusals &&
      (_isLocalDesktop ||
          switch (_label) {
            // Hermes Desktop says that it takes requests before it says who
            // it is.
            null || ClientLabel(kind: null) => _takesRequests,
            ClientLabel(:final kind) => const {
              'desktop',
              'webapp',
            }.contains(kind),
          });

  @override
  String get protocol => 'hermes';

  @override
  String? get app => switch (_label) {
    null => null,
    ClientLabel(:final name, version: null) => name,
    ClientLabel(:final name, :final version) => '$name $version',
  };

  @override
  String get address => _peer.address;

  @override
  bool get isLocal => _peer.isLoopback;

  @override
  bool isAttached(String sessionId) => sessions.isOpen(sessionId);

  void start(WireFrame ready) {
    deliver(ready);
    _socket.messages.listen(_onMessage, onDone: _ended);
  }

  @override
  void declare({
    ClientLabel? label,
    bool? takesRequests,
    bool? namesFiles,
    bool? isLocalDesktop,
    bool? readsTurnsOfRefusals,
  }) {
    if (takesRequests != null) _takesRequests = takesRequests;
    if (namesFiles != null) _namesFiles = namesFiles;
    if (isLocalDesktop != null) _isLocalDesktop = isLocalDesktop;
    if (readsTurnsOfRefusals != null) {
      _readsTurnsOfRefusals = readsTurnsOfRefusals;
    }
    if (label == null || label == _label) return;
    _label = label;
    if (_caller.client case final client?) {
      _hub.context.clients.noteApp(client.id, app!);
    }
    _hub.context.connections.updated();
  }

  /// Writes a frame. A client that does not read is disconnected by its socket
  /// once too much waits; nobody waits for it.
  @override
  void deliver(WireFrame frame) {
    if (_holds > 0) {
      _held.add(frame);
    } else {
      _send(frame);
    }
  }

  void _send(WireFrame frame) {
    if (_isOver) return;
    switch (_socket) {
      case final GatewaySocket socket:
        socket.sendBytes(frame.bytes);
      case final socket:
        socket.send(frame.text);
    }
  }

  @override
  void letItRead() {
    if (_isOver) return;
    _holds++;
    Timer(HermesClient.readingTime, () {
      if (--_holds > 0) return;
      _held
        ..forEach(_send)
        ..clear();
    });
  }

  void _onMessage(String text) {
    if (_isOver || text.trim().isEmpty) return;
    final Object? message;
    try {
      message = jsonDecode(text);
    } on FormatException {
      _refuse(null, const RpcError(RpcError.parseErrorCode, 'parse error'));
      return;
    }
    final request = asJsonMap(message);
    if (request == null) {
      _refuse(null, _invalid('expected an object'));
      return;
    }
    final method = request['method'];
    if (method == null &&
        (request.containsKey('result') || request.containsKey('error'))) {
      unawaited(_onResponse(request));
      return;
    }
    final id = request['id'];
    if (method is! String || method.isEmpty) {
      _refuse(id, _invalid('method must be a non-empty string'));
      return;
    }
    if (method == 'gateway.ping') {
      _write({
        'jsonrpc': '2.0',
        'result': const {'ok': true},
        'id': id,
      });
      return;
    }
    if (_openRequests >= maxOpenRequests) {
      unawaited(close(1008, 'too many open requests'));
      return;
    }
    _openRequests++;
    unawaited(_run(id, method, request['params']));
  }

  static RpcError _invalid(String why) =>
      RpcError(RpcError.invalidRequestCode, 'invalid request: $why');

  Future<void> _run(Object? id, String method, Object? raw) async {
    final params = switch (raw) {
      null => const <String, Object?>{},
      // What an empty Python or PHP map becomes.
      final List<Object?> list when list.isEmpty => const <String, Object?>{},
      _ => asJsonMap(raw),
    };
    final session = params?['session_id'];
    final isOrdered = _hub.methods[method]?.isOrdered ?? false;
    try {
      if (params == null) {
        _refuse(id, invalidParams());
      } else if (isOrdered && session is String && session.isNotEmpty) {
        final lane = _lanes[session] ??= Mutex();
        await lane.run(() => _answer(id, method, params));
        if (!lane.isBusy) _lanes.remove(session);
      } else {
        await _answer(id, method, params);
      }
    } finally {
      _openRequests--;
    }
  }

  Future<void> _answer(Object? id, String method, JsonMap params) async {
    if (_isOver) return;
    // The owner may have changed what this client is allowed to do.
    final current = _hub.context.auth.refreshed(_caller);
    if (current == null) return signOut();
    _caller = current;
    final afterwards = <void Function()>[];
    if (_hub.methods[method]?.isAnsweredFirst ?? false) {
      _holds++;
      final answer = await _outcome(id, method, params, afterwards);
      _send(_frame(answer));
      letItRead();
      _holds--;
    } else {
      _write(await _outcome(id, method, params, afterwards));
    }
    for (final action in afterwards) {
      action();
    }
  }

  /// Runs a request. Returns its answer, or its refusal.
  Future<JsonMap> _outcome(
    Object? id,
    String method,
    JsonMap params,
    List<void Function()> afterwards,
  ) async {
    try {
      final runtime = _hub.context.runtime;
      final home = _profile == null
          ? runtime.agents.defaultAgent
          : agentNamed(runtime, _profile);
      if (home == null) throw refusal('profile_mismatch');
      final result = await _hub.methods.dispatch(
        method,
        params,
        client: this,
        home: home,
        afterwards: afterwards,
      );
      return {'jsonrpc': '2.0', 'id': id, 'result': result};
    } on RpcError catch (error) {
      return _refusal(id, error);
    } on Object catch (error, stack) {
      // The text of the error may quote what the user wrote.
      _log.severe('$method failed: ${error.runtimeType}', null, stack);
      return _refusal(
        id,
        const RpcError(RpcError.internalErrorCode, 'internal error'),
      );
    }
  }

  Future<void> _onResponse(JsonMap frame) async {
    try {
      final isTaken = await _hub.questions.response(
        frame,
        from: this,
        mayAnswer: isAttached,
      );
      if (!isTaken) _log.fine('A response nobody waits for');
    } on RuntimeRefusal catch (refused) {
      _log.fine('A response was refused: ${refused.reason.token}');
    }
  }

  void _refuse(Object? id, RpcError error) => _write(_refusal(id, error));

  static JsonMap _refusal(Object? id, RpcError error) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {
      'code': error.code,
      'message': error.message,
      'data': ?error.data,
    },
  };

  void _write(JsonMap message) => deliver(_frame(message));

  WireFrame _frame(JsonMap message) =>
      WireFrame(_hub.publisher.veil(jsonEncode(message)));

  @override
  void signOut() => unawaited(close(4401, 'Signed out'));

  Future<void> close(int code, String reason) async {
    final closing = _socket.close(code, reason);
    _ended();
    await closing;
  }

  void _ended() {
    if (_isOver) return;
    _isOver = true;
    sessions.closeAll();
    _lanes.clear();
    _hub.left(this);
  }
}
