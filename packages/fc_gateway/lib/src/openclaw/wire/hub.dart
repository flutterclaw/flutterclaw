import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

import '../../context.dart';
import '../auth/event_guards.dart';
import '../auth/pairing_desk.dart';
import '../auth/scopes.dart';
import '../encode/presence.dart';
import '../methods/method_table.dart';
import '../methods/methods.dart';
import '../node/node_host.dart';
import 'connection.dart';
import 'run_relay.dart';

/// An event whose payload is encoded once, however many clients receive it.
final class OutgoingEvent {
  OutgoingEvent(this.name, Object? payload, {JsonMap? stateVersion})
    : _head = utf8.encode(
        '{"type":"event","event":${jsonEncode(name)}'
        '${payload == null ? '' : ',"payload":${jsonEncode(payload)}'}',
      ),
      _tail = stateVersion == null
          ? ''
          : ',"stateVersion":${jsonEncode(stateVersion)}';

  final String name;
  final Uint8List _head;
  final String _tail;

  /// The frame for one client; without a number when [seq] is null.
  Uint8List frame(int? seq) {
    final tail = ascii.encode('${seq == null ? '' : ',"seq":$seq'}$_tail}');
    return Uint8List(_head.length + tail.length)
      ..setAll(0, _head)
      ..setAll(_head.length, tail);
  }
}

/// What the connections of the OpenClaw gateway share.
final class OpenClawHub {
  OpenClawHub(this.context) : startedAt = context.clock.elapsed() {
    nodes = NodeHost(this);
    relay = RunRelay(this);
    registerMethods(table, this);
    nodes.register(table);
    _subscriptions
      ..add(context.clients.changes.listen((_) => _checkRights()))
      ..add(pairing.news.listen(_tellPairing));
  }

  /// How often clients hear that the phone is still there. They give up after
  /// two missed ticks, so a longer interval costs less energy and notices a
  /// lost connection later.
  static const Duration tickInterval = Duration(seconds: 60);

  final GatewayContext context;
  final MethodTable table = MethodTable();

  /// On the monotonic clock.
  final Duration startedAt;
  late final NodeHost nodes;
  late final RunRelay relay;

  final Map<String, OpenClawConnection> _ready = {};
  final Set<OpenClawConnection> _waiting = {};
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _tick;
  int _presenceVersion = 0;
  bool _presenceQueued = false;
  bool _isClosing = false;

  bool get isClosing => _isClosing;

  /// Connections that signed in, operators and nodes.
  Iterable<OpenClawConnection> get connections => _ready.values;

  Iterable<OpenClawConnection> get operators =>
      _ready.values.where((c) => !c.isNode);

  JsonMap get stateVersion => {'presence': _presenceVersion, 'health': 1};

  /// Epoch milliseconds, the unit of every time in the protocol.
  int get nowMs => context.clock.now().millisecondsSinceEpoch;

  PairingDesk get pairing => context.pairing;

  Duration get uptime => context.clock.elapsed() - startedAt;

  OpenClawConnection? connection(String id) => _ready[id];

  /// Sends an event to every operator that may see it, and that [where] picks.
  /// Nodes never get broadcasts.
  void broadcast(
    String event,
    Object? payload, {
    bool Function(OpenClawConnection)? where,
  }) {
    OutgoingEvent? encoded;
    for (final connection in [..._ready.values]) {
      if (connection.isNode || !mayReceive(event, connection.scopes)) continue;
      if (where != null && !where(connection)) continue;
      connection.sendEncoded(encoded ??= OutgoingEvent(event, payload));
    }
  }

  // ---------------------------------------------------------------------------
  // For connections

  /// Counts a connection that has not signed in yet. False when the gateway is
  /// going away.
  bool opened(OpenClawConnection connection) {
    if (_isClosing) return false;
    _waiting.add(connection);
    return true;
  }

  /// The connection signed in. Called before its greeting is built, which
  /// lists it.
  void signedIn(OpenClawConnection connection) {
    _waiting.remove(connection);
    _ready[connection.id] = connection;
    context.connections.add(connection);
    _presenceVersion++;
    _startTicking();
  }

  /// The connection stays open until the owner has decided about its device.
  void waitsForOwner(OpenClawConnection connection) => _startTicking();

  /// One timer for everybody, so that several clients wake the radio together.
  void _startTicking() =>
      _tick ??= Timer.periodic(tickInterval, (_) => _sendTick());

  /// The greeting is on its way; events may follow.
  void greeted(OpenClawConnection connection) {
    if (connection.isNode) {
      nodes.connected(connection);
    } else {
      relay.connected(connection);
    }
    _presenceChanged();
  }

  void closed(OpenClawConnection connection) {
    _waiting.remove(connection);
    final wasReady = _ready.remove(connection.id) != null;
    if (_ready.isEmpty && !_waiting.any((c) => c.isWaitingForOwner)) {
      _tick?.cancel();
      _tick = null;
    }
    if (!wasReady) return;
    context.connections.remove(connection);
    if (connection.isNode) {
      nodes.disconnected(connection);
    } else {
      relay.disconnected(connection);
    }
    _presenceVersion++;
    if (_ready.isNotEmpty) _presenceChanged();
  }

  List<JsonMap> presence() => presenceRows(this);

  Future<void> close() async {
    _isClosing = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _tick?.cancel();
    final farewell = OutgoingEvent('shutdown', const {
      'reason': 'gateway stopping',
    });
    final all = [..._ready.values, ..._waiting];
    for (final connection in _ready.values) {
      connection.sendEncoded(farewell);
    }
    relay.close();
    await nodes.close();
    pairing.close();
    await Future.wait([
      for (final connection in all) connection.close(1012, 'service restart'),
    ]);
  }

  // ---------------------------------------------------------------------------

  void _sendTick() {
    final tick = OutgoingEvent('tick', {'ts': nowMs});
    for (final connection in [..._ready.values]) {
      connection.sendEncoded(tick);
    }
    for (final connection in _waiting) {
      if (connection.isWaitingForOwner) connection.sendUnnumbered(tick);
    }
  }

  /// One event for clients that come and go together.
  void _presenceChanged() {
    if (_presenceQueued) return;
    _presenceQueued = true;
    scheduleMicrotask(() {
      _presenceQueued = false;
      if (_isClosing) return;
      OutgoingEvent? encoded;
      for (final connection in [..._ready.values]) {
        if (connection.isNode || !mayReceive('presence', connection.scopes)) {
          continue;
        }
        connection.sendEncoded(
          encoded ??= OutgoingEvent('presence', {
            'presence': presence(),
          }, stateVersion: stateVersion),
        );
      }
    });
  }

  /// The owner may have changed what a client is allowed to do.
  void _checkRights() {
    for (final connection in [..._ready.values]) {
      connection.checkRights();
    }
  }

  void _tellPairing(PairingNews news) {
    final request = news.request;
    switch (news) {
      case PairingRequested():
        broadcast('device.pair.requested', pairingRow(request));
      case PairingResolved(:final decision):
        // A request that was replaced or ran out is only dropped from lists.
        if (decision == PairingDecision.approved ||
            decision == PairingDecision.rejected) {
          tellResolved(
            requestId: request.id,
            deviceId: request.device.deviceId,
            decision: decision.name,
          );
        }
        for (final connection in [..._waiting]) {
          connection.pairingResolved(request, decision);
        }
    }
  }

  void tellResolved({
    required String requestId,
    required String deviceId,
    required String decision,
  }) => broadcast('device.pair.resolved', {
    'requestId': requestId,
    'deviceId': deviceId,
    'decision': decision,
    'ts': nowMs,
  });

  /// Whether somebody could answer a pairing request over the network.
  bool get hasPairingOperator =>
      operators.any((c) => c.scopes.allows(Scope.pairing));
}
