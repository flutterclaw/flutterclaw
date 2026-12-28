import 'dart:async';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:flutter/foundation.dart' show setEquals;

import '../api/connections.dart';
import '../this_phone.dart' show Live, Trouble, TroubleKind;
import 'node_link.dart';
import 'setup_code.dart';

/// Who may use the agents from outside.
final class NodeConnections implements Connections {
  NodeConnections(this._link);

  final NodeLink _link;

  late final Mirror<GatewayStatus> _status = Mirror(
    const GatewayStatus(),
    _statusOf,
  );
  late final Mirror<List<ClientRecord>> _clients = Mirror(const [], _clientsOf);
  late final Mirror<Set<String>> _online = Mirror(
    const {},
    _onlineOf,
    isWorthTelling: (before, after) => !setEquals(before, after),
  );
  late final Mirror<List<SignInRequest>> _signIns = Mirror(
    const [],
    _signInsOf,
  );
  late final Mirror<List<PairingRequest>> _pairings = Mirror(
    const [],
    _pairingsOf,
  );
  late final Mirror<List<NodeSummary>> _helpers = Mirror(const [], _helpersOf);

  List<Mirror<Object?>> get mirrors => [
    _status,
    _clients,
    _online,
    _signIns,
    _pairings,
    _helpers,
  ];

  /// The agent has ended and does not come back by itself: nobody listens, and
  /// whoever was at the door is gone.
  void agentGone() {
    for (final mirror in [_status, _online, _signIns, _pairings]) {
      mirror.forget();
    }
  }

  static Stream<GatewayStatus> _statusOf(LocalNode node) =>
      mirrored(() => node.gateway.status, [node.gateway.changes]);

  static Stream<List<ClientRecord>> _clientsOf(LocalNode node) {
    final clients = node.gateway.context.clients;
    return mirrored(() => List.unmodifiable(clients.clients), [
      clients.changes,
    ]);
  }

  static Stream<Set<String>> _onlineOf(LocalNode node) {
    final connections = node.gateway.context.connections;
    return mirrored(
      () => {
        for (final connection in connections.all)
          ?connection.caller?.client?.id,
      },
      [connections.changes],
    );
  }

  static Stream<List<SignInRequest>> _signInsOf(LocalNode node) {
    final signIns = node.gateway.context.signIns;
    return mirrored(() => List.unmodifiable(signIns.waiting), [
      signIns.changes,
    ]);
  }

  static Stream<List<PairingRequest>> _pairingsOf(LocalNode node) {
    final pairing = node.gateway.context.pairing;
    return mirrored(() => List.unmodifiable(pairing.waiting), [pairing.news]);
  }

  static Stream<List<NodeSummary>> _helpersOf(LocalNode node) {
    final nodes = node.gateway.nodes;
    return mirrored(() => List.unmodifiable(nodes.nodes), [nodes.changes]);
  }

  @override
  Live<GatewayStatus> get status => _status.live;

  @override
  Live<List<ClientRecord>> get clients => _clients.live;

  @override
  Live<Set<String>> get online => _online.live;

  @override
  Live<List<SignInRequest>> get signIns => _signIns.live;

  @override
  Live<List<PairingRequest>> get pairings => _pairings.live;

  @override
  Live<List<NodeSummary>> get helpers => _helpers.live;

  @override
  Future<void> setReach(GatewayReach reach) => _link.change((node) async {
    await node.runtime.config.patch({
      'gateway': {
        'enabled': reach != GatewayReach.off,
        'lan': reach == GatewayReach.network,
      },
    });
    // The gateway follows its settings one step after the other, so this waits
    // until it has opened and closed its ports.
    await node.gateway.networkChanged();
  });

  // Requests

  static const Trouble _gone = Trouble(
    TroubleKind.notFound,
    detail: 'The request is over.',
  );

  @override
  Future<bool> approveSignIn(
    String requestId,
    String number, {
    bool canApprove = true,
    bool canAdminister = false,
  }) => _link.change((node) {
    final broker = node.gateway.context.signIns;
    if (!broker.waiting.any((request) => request.id == requestId)) throw _gone;
    return broker.approve(
      requestId,
      choice: number,
      canApprove: canApprove,
      canAdminister: canAdminister,
    );
  });

  @override
  Future<void> denySignIn(String requestId) =>
      _link.change((node) => node.gateway.context.signIns.deny(requestId));

  @override
  Future<void> decidePairing(
    String requestId, {
    required bool allow,
    bool? canApprove,
    bool? canAdminister,
  }) => _link.change((node) {
    final desk = node.gateway.context.pairing;
    if (!allow) {
      desk.deny(requestId);
      return;
    }
    final client = desk.approve(
      requestId,
      canApprove: canApprove,
      canAdminister: canAdminister,
    );
    if (client == null) throw _gone;
  });

  @override
  Future<void> decideHelper(String requestId, {required bool allow}) =>
      _link.change((node) {
        final nodes = node.gateway.nodes;
        final isDone = allow
            ? nodes.approve(requestId)
            : nodes.reject(requestId);
        if (!isDone && allow) throw _gone;
      });

  @override
  Future<void> removeHelper(String nodeId) => _link.change((node) {
    node.gateway.nodes.remove(nodeId);
  });

  @override
  Future<void> allowHelper(
    String nodeId,
    String command, {
    required bool isAllowed,
  }) => _link.change(
    (node) => node.gateway.nodes.allow(nodeId, command, isAllowed: isAllowed),
  );

  // Access

  @override
  Future<AccessKey> createKey(
    String label, {
    bool isForAgent = false,
    bool canApprove = true,
    bool canAdminister = false,
  }) => _link.change((node) {
    final made = node.gateway.context.clients.createKey(
      label: label.trim(),
      isPeer: isForAgent,
      canApprove: canApprove,
      canAdminister: canAdminister,
    );
    return AccessKey(client: made.client, key: made.token);
  });

  @override
  Future<AccessKey> renewKey(String clientId) => _link.change((node) {
    final clients = node.gateway.context.clients;
    final client = _require(clients, clientId);
    if (client.kind != ClientKind.accessKey &&
        client.kind != ClientKind.peerKey) {
      throw const Trouble(
        TroubleKind.unsupported,
        detail: 'This program does not use an access key.',
      );
    }
    final key = clients.rotateKey(clientId);
    return AccessKey(client: _require(clients, clientId), key: key);
  });

  @override
  Future<SetupCodeView> createSetupCode() => openSetupCode(_link);

  @override
  Future<void> rename(String clientId, String name) => _link.change((node) {
    final clients = node.gateway.context.clients;
    _require(clients, clientId);
    if (name.trim().isEmpty) {
      throw const Trouble(
        TroubleKind.refusedByMachine,
        detail: 'A name is needed.',
      );
    }
    clients.update(clientId, label: name.trim());
  });

  @override
  Future<void> setPowers(
    String clientId, {
    required bool canApprove,
    required bool canAdminister,
  }) => _link.change((node) {
    final clients = node.gateway.context.clients;
    _require(clients, clientId);
    clients.update(
      clientId,
      canApprove: canApprove,
      canAdminister: canAdminister,
    );
  });

  /// Somebody who is not there any more has no access, which is all that was
  /// wanted.
  @override
  Future<void> revoke(String clientId) => _link.change((node) {
    node.gateway.context.clients.revoke(clientId);
  });

  static ClientRecord _require(ClientStore clients, String id) =>
      clients.find(id) ??
      (throw const Trouble(
        TroubleKind.notFound,
        detail: 'This access does not exist any more.',
      ));
}
