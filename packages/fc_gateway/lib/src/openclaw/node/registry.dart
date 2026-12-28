import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';

import 'broker.dart';
import 'command_policy.dart';
import 'encode.dart';
import 'foreground_queue.dart';
import 'link.dart';
import 'store.dart';
import 'surface.dart';

/// A connected node.
final class NodeSession {
  NodeSession({
    required this.link,
    required this.declaration,
    required this.declared,
    required this.effective,
    required this.connectedAt,
  });

  final NodeLink link;
  final NodeDeclaration declaration;

  /// What the node offers and the policy lets it offer.
  NodeSurface declared;

  /// The part of [declared] the owner approved.
  NodeSurface effective;
  final DateTime connectedAt;

  String get nodeId => declaration.nodeId;

  NodeTraits get traits => NodeTraits(
    platform: declaration.details.platform,
    deviceFamily: declaration.details.deviceFamily,
    caps: effective.caps,
    commands: effective.commands,
  );

  LiveNode get live => (
    effective: effective,
    details: declaration.details,
    pathEnv: declaration.pathEnv,
    connectedAt: connectedAt,
  );
}

/// Which nodes are here, what they may do and what the owner said about them.
///
/// Call [close] when the gateway stops.
final class NodeRegistry {
  NodeRegistry({
    required this.store,
    required this._policy,
    required this._clock,
    required this._announce,
    Random? random,
  }) : _random = random ?? Random.secure() {
    broker = InvokeBroker(_random);
    queue = ForegroundQueue(_clock, newId);
  }

  final NodeStore store;
  final CommandPolicy Function() _policy;
  final Clock _clock;

  /// Sends an event to every operator that may see it.
  final void Function(String event, JsonMap payload) _announce;
  final Random _random;
  late final InvokeBroker broker;
  late final ForegroundQueue queue;

  final Map<String, NodeSession> _sessions = {};
  final StreamController<void> _changes = StreamController.broadcast(
    sync: true,
  );

  /// Fires when a node comes, goes or changes.
  Stream<void> get changes => _changes.stream;

  CommandPolicy get policy => _policy();

  DateTime now() => _clock.now();

  String newId() =>
      List.generate(
        32,
        (_) => _random.nextInt(16).toRadixString(16),
      ).join().replaceAllMapped(
        RegExp(r'^(.{8})(.{4})(.{4})(.{4})(.{12})$'),
        (m) => '${m[1]}-${m[2]}-${m[3]}-${m[4]}-${m[5]}',
      );

  Iterable<NodeSession> get connected => _sessions.values;

  NodeSession? session(String nodeId) => _sessions[nodeId];

  NodeSession? sessionOf(String connId) {
    for (final session in _sessions.values) {
      if (session.link.connId == connId) return session;
    }
    return null;
  }

  /// Registers a node whose greeting was sent. An older connection of the same
  /// device stops being the node.
  NodeSession connect(
    NodeLink link,
    NodeDeclaration declaration, {
    bool isPairedWithoutAsking = false,
  }) {
    final at = _clock.now();
    final nodeId = declaration.nodeId;
    final before = store.find(nodeId) ?? NodeRecord(nodeId: nodeId);
    final result = reconcile(
      declaration: declaration,
      policy: policy,
      approved: before.approved,
      pending: before.pending,
      now: at,
      newRequestId: newId,
      isPairedWithoutAsking: isPairedWithoutAsking,
    );
    final record = before
        .reconciled(result, at)
        .connected(declaration.details, at);
    store.save(record);

    final old = _sessions[nodeId];
    final session = NodeSession(
      link: link,
      declaration: declaration,
      declared: result.declared,
      effective: result.effective,
      connectedAt: at,
    );
    _sessions[nodeId] = session;
    if (old != null) broker.dropConnection(old.link.connId);

    if (result.isAutoApproved) {
      _resolved(before.pending?.requestId ?? newId(), nodeId, 'approved');
    } else if (result.isNewRequest) {
      _announce('node.pair.requested', pairingRequest(record));
    }
    _changes.add(null);
    return session;
  }

  void disconnected(String connId) {
    broker.dropConnection(connId);
    final session = sessionOf(connId);
    if (session == null) return;
    _sessions.remove(session.nodeId);
    final record = store.find(session.nodeId);
    if (record != null) store.save(record.disconnected(_clock.now()));
    _changes.add(null);
  }

  /// Approves the open request [requestId]. Null when there is none.
  NodeRecord? approve(String requestId) {
    final before = store.findByRequest(requestId);
    if (before == null) return null;
    final record = before.approve(_clock.now());
    store.save(record);
    final session = _sessions[record.nodeId];
    if (session != null) {
      session.effective = effectiveSurface(record.approved, session.declared);
      session.link.send(
        'node.pair.resolved',
        _resolution(requestId, record.nodeId, 'approved'),
      );
    }
    _resolved(requestId, record.nodeId, 'approved');
    _changes.add(null);
    return record;
  }

  /// Notes that the owner allowed [command] for a node.
  void allow(String nodeId, String command) {
    final record = store.find(nodeId);
    if (record == null) return;
    final offered = _sessions[nodeId]?.declaration.surface.caps ?? const [];
    store.save(
      record.allow(
        command,
        CommandPolicy.capsOf(command).intersection(offered.toSet()),
      ),
    );
  }

  /// Looks again at what the connected nodes offer, after the policy changed.
  void policyChanged() {
    final at = _clock.now();
    for (final MapEntry(key: nodeId, value: session) in _sessions.entries) {
      final before = store.find(nodeId) ?? NodeRecord(nodeId: nodeId);
      final result = reconcile(
        declaration: session.declaration,
        policy: policy,
        approved: before.approved,
        pending: before.pending,
        now: at,
        newRequestId: newId,
      );
      final record = before.reconciled(result, at);
      store.save(record);
      session
        ..declared = result.declared
        ..effective = result.effective;
      if (result.isNewRequest) {
        _announce('node.pair.requested', pairingRequest(record));
      }
    }
    _changes.add(null);
  }

  /// Turns the open request down. What was approved before stays.
  NodeRecord? reject(String requestId) {
    final before = store.findByRequest(requestId);
    if (before == null) return null;
    final record = before.rejectPending();
    store.save(record);
    _resolved(requestId, record.nodeId, 'rejected');
    _changes.add(null);
    return record;
  }

  /// Forgets the node and closes its connection.
  bool remove(String nodeId) {
    if (store.find(nodeId) == null) return false;
    store.remove(nodeId);
    queue.forget(nodeId);
    final session = _sessions.remove(nodeId);
    if (session != null) {
      broker.dropConnection(session.link.connId);
      session.link.close('node pairing removed');
    }
    _resolved('', nodeId, 'removed');
    _changes.add(null);
    return true;
  }

  bool rename(String nodeId, String name) {
    final record = store.find(nodeId);
    if (record == null) return false;
    store.save(record.rename(name));
    _changes.add(null);
    return true;
  }

  /// Keeps what a node reported about itself.
  void update(NodeRecord record) {
    store.save(record);
  }

  Future<void> close() async {
    broker.close();
    for (final session in [..._sessions.values]) {
      disconnected(session.link.connId);
    }
    await _changes.close();
  }

  JsonMap _resolution(String requestId, String nodeId, String decision) => {
    'requestId': requestId,
    'nodeId': nodeId,
    'decision': decision,
    'ts': _clock.now().millisecondsSinceEpoch,
  };

  void _resolved(String requestId, String nodeId, String decision) =>
      _announce('node.pair.resolved', _resolution(requestId, nodeId, decision));
}
