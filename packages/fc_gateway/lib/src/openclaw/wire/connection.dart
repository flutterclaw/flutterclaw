import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../../auth/client_record.dart';
import '../../live_connections.dart';
import '../../server/gateway_socket.dart';
import '../auth/admitted_client.dart';
import '../auth/connect_error.dart';
import '../auth/gatekeeper.dart';
import '../auth/pairing_desk.dart';
import '../auth/scopes.dart';
import '../encode/hello.dart';
import '../methods/method_table.dart';
import 'connect_params.dart';
import 'errors.dart';
import 'hub.dart';
import 'params.dart';

final Logger _log = Logger('gateway.openclaw');

enum _Phase {
  /// The challenge was sent.
  challenged,

  /// The credentials are being checked.
  connecting,

  /// Refused for now; the client waits on the line for the owner's decision.
  pairing,
  ready,
  closed,
}

/// One OpenClaw client: an operator or a node.
final class OpenClawConnection implements LiveConnection {
  OpenClawConnection(this.hub, this._socket, {required this._origin})
    : connectedAt = hub.context.clock.now() {
    _deadline = Timer(
      _origin == null ? handshakeTimeout : browserHandshakeTimeout,
      () => unawaited(close(1000)),
    );
    _socket.messages.listen(_onMessage, onDone: _onDone);
    if (!hub.opened(this)) {
      unawaited(close(1013, 'gateway starting'));
      return;
    }
    sendEvent('connect.challenge', {'nonce': _nonce, 'ts': hub.nowMs});
  }

  static const Duration handshakeTimeout = Duration(seconds: 30);

  /// A browser may still have to ask its user for a key.
  static const Duration browserHandshakeTimeout = Duration(seconds: 65);

  /// Requests a client may send along with `connect`.
  static const int _maxEarly = 15;

  /// Requests with a wrong role before the client is told no more, and before
  /// it is disconnected. Such a client is broken and would go on for ever.
  static const int _maxRoleErrors = 10;

  final OpenClawHub hub;
  final GatewaySocket _socket;
  final String? _origin;
  final String _nonce = newUuid();

  @override
  final String id = newUuid();

  @override
  final DateTime connectedAt;

  _Phase _phase = _Phase.challenged;
  Timer? _deadline;
  String? _pairingRequestId;
  final List<String> _early = [];
  int _roleErrors = 0;
  int _seq = 0;
  Caller? _caller;
  late final Principal _rights;

  /// What the client said when it connected. Only after it signed in, like
  /// everything below.
  late final ConnectParams connect;
  late final ScopeSet scopes;

  /// Without administration while the client may not use it.
  ScopeSet get scopesNow {
    final by = caller.principal;
    final may = hub.context.runtime.interactions.mayAdminister(by);
    return may == by.canAdminister
        ? scopes
        : scopes.limitedTo(canAdminister: may, canApprove: by.canApprove);
  }

  /// The setup code that let the device in, which the owner showed it for that
  /// purpose: what it offers as a node needs no second approval.
  late final bool isPairedBySetupCode;

  ClientInfo get client => connect.client;

  bool get isNode => connect.isNode;

  bool get isReady => _phase == _Phase.ready;

  bool get isWaitingForOwner => _phase == _Phase.pairing;

  /// Null for a client that showed no device identity.
  String? get deviceId => connect.device?.id;

  /// Bytes the client has not taken yet.
  int get bufferedBytes => _socket.bufferedBytes;

  /// Whether the client understands an optional behavior, by its name in
  /// `caps`.
  bool can(String capability) => connect.caps.contains(capability);

  @override
  Caller get caller => _caller!;

  @override
  String get protocol => 'openclaw';

  @override
  String? get app => isReady ? '${client.id} ${client.version}' : null;

  @override
  String get address => _socket.peer.address;

  @override
  bool get isLocal => _socket.peer.isLoopback;

  @override
  void signOut() => unawaited(close(4001, 'device removed'));

  Future<void> close(int code, [String reason = '']) {
    _finish();
    return _socket.close(code, reason);
  }

  /// Sends an event to this client alone. Those carry no sequence number, so
  /// that clients do not take them for a gap in the broadcasts.
  void sendEvent(String event, Object? payload) =>
      sendUnnumbered(OutgoingEvent(event, payload));

  void sendUnnumbered(OutgoingEvent event) =>
      _socket.sendBytes(event.frame(null));

  /// Sends a broadcast with the next sequence number of this client.
  void sendEncoded(OutgoingEvent event) {
    if (_phase == _Phase.ready) _socket.sendBytes(event.frame(++_seq));
  }

  /// Tells a client that lost or gained rights to connect again, which is when
  /// it learns what it may do.
  void checkRights() {
    if (_phase != _Phase.ready) return;
    final now = hub.context.auth.refreshed(caller);
    if (now == null) return signOut();
    if (now.principal.canAdminister != _rights.canAdminister ||
        now.principal.canApprove != _rights.canApprove) {
      unawaited(close(4001, 'operator role changed'));
      return;
    }
    _caller = now;
  }

  /// The owner decided about a device. Control UI waits for it on the line and
  /// connects again when it hears it.
  void pairingResolved(PairingRequest request, PairingDecision decision) {
    if (_phase != _Phase.pairing || request.id != _pairingRequestId) return;
    sendEvent('device.pair.resolved', {
      'requestId': request.id,
      'deviceId': request.device.deviceId,
      'decision': decision.name,
      'ts': hub.nowMs,
    });
    unawaited(close(1008, 'pairing ${decision.name}'));
  }

  // ---------------------------------------------------------------------------
  // Frames

  void _onMessage(String text) {
    switch (_phase) {
      case _Phase.challenged:
        _onFirst(text);
      case _Phase.connecting:
        if (_early.length >= _maxEarly) {
          unawaited(close(1008, 'too many pending handshake frames'));
        } else {
          _early.add(text);
        }
      case _Phase.ready:
        _onRequest(text);
      case _Phase.pairing || _Phase.closed:
        break;
    }
  }

  /// The object in a frame. Closes the connection and returns null when it is
  /// not JSON.
  Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      unawaited(close(1007, 'invalid JSON'));
      return null;
    }
  }

  static String? _frameProblem(JsonMap frame) {
    if (frame['type'] != 'req') return 'at /type: must be equal to constant';
    final id = frame['id'];
    final method = frame['method'];
    if (id == null) return "must have required property 'id'";
    if (method == null) return "must have required property 'method'";
    if (id is! String) return 'at /id: must be string';
    if (method is! String) return 'at /method: must be string';
    if (id.isEmpty) return 'at /id: must not have fewer than 1 characters';
    if (method.isEmpty) {
      return 'at /method: must not have fewer than 1 characters';
    }
    return null;
  }

  void _onFirst(String text) {
    final frame = _decode(text);
    if (_phase == _Phase.closed) return;
    if (frame is! JsonMap || _frameProblem(frame) != null) {
      unawaited(close(1008, 'invalid request frame'));
      return;
    }
    final id = frame.requireStr('id');
    _phase = _Phase.connecting;
    unawaited(_connect(id, frame));
  }

  Future<void> _connect(String id, JsonMap frame) async {
    try {
      final params = _read(frame);
      _checkProtocol(params);
      if (params.role != 'operator' && params.role != 'node') {
        throw ConnectError(const OpenClawError.invalid('invalid role'));
      }
      _checkOrigin(params);
      final admission = await Gatekeeper(hub)
          .admit(params, peer: _socket.peer, nonce: _nonce, origin: _origin);
      if (_phase == _Phase.connecting) _greet(id, params, admission);
    } on ConnectError catch (e) {
      _refuse(id, e);
    } on OpenClawError catch (e) {
      _refuse(id, ConnectError(e));
    } on Object catch (e, stack) {
      _log.severe('A client could not connect', e, stack);
      _refuse(
        id,
        ConnectError(const OpenClawError.unavailable('internal error')),
      );
    }
  }

  static ConnectParams _read(JsonMap frame) {
    if (frame['method'] != 'connect') {
      throw const OpenClawError.invalid(
        'invalid handshake: first request must be connect',
      );
    }
    return ConnectParams.read(frame['params']);
  }

  static void _checkProtocol(ConnectParams params) {
    if (params.isCompatible) return;
    throw ConnectError(
      OpenClawError(
        OpenClawError.invalidRequest,
        'protocol mismatch',
        retryable: false,
        details: {
          'code': 'PROTOCOL_MISMATCH',
          'clientMinProtocol': params.minProtocol,
          'clientMaxProtocol': params.maxProtocol,
          'expectedProtocol': ProtocolVersion.current,
          'minimumProbeProtocol': ProtocolVersion.oldestProbe,
          'minProtocol': ProtocolVersion.current,
          'maxProtocol': ProtocolVersion.current,
          if (params.client.isControlUi) 'reloadRequired': true,
        },
      ),
      closeCode: 1002,
    );
  }

  /// Pages from elsewhere were turned away before the upgrade. What is left is
  /// a program that says it is a page and sends no origin.
  void _checkOrigin(ConnectParams params) {
    if (!params.client.isControlUi || _origin != null) return;
    throw ConnectError(
      const OpenClawError.invalid(
        'origin not allowed (use gateway.publicOrigin with allowedOrigins '
        'omitted, or allow this origin in gateway.controlUi.allowedOrigins)',
        details: {
          'code': 'CONTROL_UI_ORIGIN_NOT_ALLOWED',
          'reason': 'origin missing or invalid',
        },
      ),
    );
  }

  void _refuse(String id, ConnectError refusal) {
    if (_phase == _Phase.closed) return;
    _send({
      'type': 'res',
      'id': id,
      'ok': false,
      'error': refusal.error.toJson(),
    });
    if (!refusal.isWaiting) {
      unawaited(close(refusal.closeCode, refusal.closeReason));
      return;
    }
    _phase = _Phase.pairing;
    _early.clear();
    _deadline?.cancel();
    _pairingRequestId = refusal.error.details?.str('requestId');
    hub.waitsForOwner(this);
    // It may have been decided while the answer was on its way.
    if (hub.pairing.find(_pairingRequestId ?? '') == null) {
      unawaited(close(1008, 'pairing expired'));
    }
  }

  void _greet(String id, ConnectParams params, AdmittedClient admission) {
    _deadline?.cancel();
    _socket.liftQuota();
    connect = params;
    scopes = admission.scopes;
    isPairedBySetupCode = admission.setupCode != null;
    _caller = admission.caller;
    _rights = admission.caller.principal;
    _phase = _Phase.ready;
    if (admission.caller.client case final record?) {
      hub.context.clients.noteApp(record.id, app!);
    }
    hub.signedIn(this);
    _send({
      'type': 'res',
      'id': id,
      'ok': true,
      'payload': helloOk(this, admission),
    });
    hub.greeted(this);
    if (admission.setupCode case final code?) {
      hub.context.setupCodes.completed(code, clientId: caller.id);
      hub.broadcast('device.pair.setup.completed', {
        'setupId': code.id,
        'deviceId': deviceId,
        'deviceName': client.label,
        'access': code.canAdminister ? 'full' : 'limited',
        'ts': hub.nowMs,
      });
    }
    final waiting = [..._early];
    _early.clear();
    for (final text in waiting) {
      if (_phase == _Phase.ready) _onRequest(text);
    }
  }

  // ---------------------------------------------------------------------------
  // Requests

  void _onRequest(String text) {
    final frame = _decode(text);
    if (_phase != _Phase.ready) return;
    final problem = frame is JsonMap
        ? _frameProblem(frame)
        : 'at root: must be object';
    if (problem != null) {
      final id = frame is JsonMap ? frame['id'] : null;
      _fail(
        id is String && id.isNotEmpty ? id : 'invalid',
        OpenClawError.invalid('invalid request frame: $problem'),
      );
      return;
    }
    final request = frame! as JsonMap;
    unawaited(
      _answer(
        request.requireStr('id'),
        request.requireStr('method'),
        request['params'],
      ),
    );
  }

  Future<void> _answer(String id, String method, Object? raw) async {
    try {
      final entry = hub.table.authorize(
        method,
        isNode: isNode,
        scopes: scopesNow,
        isUnknownDevice: deviceId == null && scopes.names.isEmpty,
      );
      final now = hub.context.auth.refreshed(caller);
      if (now == null) return signOut();
      final call = MethodCall(
        from: this,
        method: method,
        params: Params.ofRequest(method, raw),
        caller: now,
        accept: (payload) => _succeed(id, payload),
      );
      _succeed(id, await entry.handler(call));
      call.answered();
    } on OpenClawError catch (e) {
      if (e.message.startsWith('unauthorized role')) {
        _roleErrors++;
        if (_roleErrors > _maxRoleErrors) {
          return close(1008, 'repeated unauthorized calls');
        }
        if (_roleErrors > 1) return;
      }
      _fail(id, e);
    } on RuntimeRefusal catch (e) {
      _fail(id, OpenClawError.ofRefusal(e));
    } on Object catch (e, stack) {
      _log.warning('$method failed', e, stack);
      _fail(id, OpenClawError.unavailable('$method could not be completed'));
    }
  }

  void _succeed(String id, Object? payload) =>
      _send({'type': 'res', 'id': id, 'ok': true, 'payload': ?payload});

  void _fail(String id, OpenClawError error) =>
      _send({'type': 'res', 'id': id, 'ok': false, 'error': error.toJson()});

  void _send(JsonMap frame) => _socket.send(jsonEncode(frame));

  void _onDone() => _finish();

  void _finish() {
    if (_phase == _Phase.closed) return;
    _phase = _Phase.closed;
    _deadline?.cancel();
    _early.clear();
    hub.closed(this);
  }
}
