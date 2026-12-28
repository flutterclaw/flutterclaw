import 'dart:async';

import 'package:fc_runtime/fc_runtime.dart';

import '../../auth/client_record.dart';
import '../methods/catalog_voicewake.dart';
import '../methods/method_table.dart';
import '../wire/connection.dart';
import '../wire/hub.dart';
import '../wire/session_keys.dart';
import 'command_policy.dart';
import 'directory.dart';
import 'events.dart';
import 'invoker.dart';
import 'link.dart';
import 'methods.dart';
import 'registry.dart';
import 'store.dart';
import 'surface.dart';
import 'tool.dart';

/// One `nodes` tool for each runtime, however many gateways it sees.
final Expando<NodesBinding> _bindings = Expando();

/// Lets the agent and the operators use what connected devices offer.
///
/// Nothing is read, listened to or offered to the agent before a node or a
/// request about nodes needs it: a gateway that no device joins costs nothing.
final class NodeHost implements NodeDirectory {
  NodeHost(this._hub);

  /// What is known about nodes, read from storage at the first use.
  late final NodeRegistry registry = _open();

  late final NodeInvoker invoker = NodeInvoker(registry, _hub.context.clock);
  late final NodeEvents events = NodeEvents(
    registry,
    _hub.broadcast,
    _startTurn,
  );

  StreamSubscription<Object?>? _revoked;
  NodesBinding? _binding;
  bool _isOpen = false;

  NodeRegistry _open() {
    final context = _hub.context;
    final runtime = context.runtime;
    final registry = NodeRegistry(
      store: NodeStore(runtime.storage),
      policy: () => CommandPolicy.of(runtime.config),
      clock: context.clock,
      announce: _hub.broadcast,
    );
    _revoked = context.clients.revoked.listen((event) {
      final device = event.client.device;
      if (device != null && context.clients.find(event.client.id) == null) {
        registry.remove(device.deviceId);
      }
    });
    // Devices removed while the gateway did not run.
    for (final record in [...registry.store.all]) {
      if (context.clients.findDevice(record.nodeId) == null) {
        registry.store.remove(record.nodeId);
      }
    }
    _isOpen = true;
    return registry;
  }

  /// Offers the agent the `nodes` tool, backed by this gateway.
  void _offerTool() {
    final runtime = _hub.context.runtime;
    final binding = _bindings[runtime.tools] ??= _register(runtime);
    binding.current = (registry: registry, invoker: invoker);
    _binding = binding;
  }

  static NodesBinding _register(ClawRuntime runtime) {
    final binding = NodesBinding();
    runtime.tools.register(NodesTool(binding, runtime.media));
    return binding;
  }

  final OpenClawHub _hub;

  /// The principals of the connected nodes, by node id.
  final Map<String, Principal> _principals = {};
  final List<Future<void> Function()> _closers = [];

  /// Runs [close] when the gateway closes, which closes this host.
  void closeWith(Future<void> Function() close) => _closers.add(close);

  void register(MethodTable table) => registerNodeMethods(table, this);

  /// A device with the role `node` signed in; its greeting was sent.
  void connected(OpenClawConnection node) {
    final nodeId = node.deviceId ?? node.client.id;
    _principals[nodeId] = node.caller.principal;
    _offerTool();
    registry.connect(
      _ConnectionLink(node),
      NodeDeclaration.ofConnect(
        nodeId,
        node.connect.declared,
        remoteIp: node.isLocal ? null : node.address,
      ),
      isPairedWithoutAsking: node.isPairedBySetupCode,
    );
    // The reference tells a node its wake words as soon as it is in.
    final wake = VoiceWake(_hub.context.runtime.storage);
    node
      ..sendEvent('voicewake.changed', {'triggers': wake.triggers})
      ..sendEvent('voicewake.routing.changed', {'config': wake.routing});
  }

  void disconnected(OpenClawConnection node) => registry.disconnected(node.id);

  /// Sends an event to every connected node.
  void tellNodes(String event, Map<String, Object?> payload) {
    if (!_isOpen) return;
    for (final session in [...registry.connected]) {
      session.link.send(event, payload);
    }
  }

  @override
  Stream<void> get changes => registry.changes;

  @override
  List<NodeSummary> get nodes => [
    for (final record in registry.store.all)
      NodeSummary(
        nodeId: record.nodeId,
        name: record.displayName,
        platform: record.details.platform,
        isConnected: registry.session(record.nodeId) != null,
        commands: record.approved?.commands ?? const [],
        pendingRequestId: record.pending?.requestId,
        pendingCommands: record.pending?.surface.commands ?? const [],
        sensitive: registry.policy.sensitiveAmong(
          registry.session(record.nodeId)?.declaration.surface.commands ??
              record.approved?.commands ??
              const [],
        ),
        approvedAt: record.approvedAt,
        lastSeenAt: record.lastSeenAt,
      ),
  ];

  @override
  bool approve(String requestId) => registry.approve(requestId) != null;

  @override
  bool reject(String requestId) => registry.reject(requestId) != null;

  @override
  Future<void> allow(
    String nodeId,
    String command, {
    required bool isAllowed,
  }) async {
    if (!dangerousNodeCommands.contains(command)) return;
    await _hub.context.runtime.config.patch({
      'gateway': {
        'nodes': {
          'commands': registry.policy.deciding(command, isAllowed: isAllowed),
        },
      },
    });
    if (isAllowed) registry.allow(nodeId, command);
    registry.policyChanged();
  }

  @override
  bool rename(String nodeId, String name) =>
      name.trim().isNotEmpty && registry.rename(nodeId, name.trim());

  @override
  bool remove(String nodeId) {
    if (!registry.remove(nodeId)) return false;
    _principals.remove(nodeId);
    final clients = _hub.context.clients;
    final client = clients.findDevice(nodeId);
    final facts = client?.device;
    if (client == null || facts == null) return true;
    if (facts.roles.keys.every((role) => role == 'node')) {
      clients.revoke(client.id);
    } else {
      clients.revokeDeviceToken(client.id, asNode: true);
      clients.saveDevice(
        DeviceFacts(
          deviceId: facts.deviceId,
          publicKey: facts.publicKey,
          clientId: facts.clientId,
          platform: facts.platform,
          family: facts.family,
          model: facts.model,
          roles: {...facts.roles}..remove('node'),
        ),
        label: client.label,
        canApprove: client.canApprove,
        canAdminister: client.canAdminister,
      );
    }
    return true;
  }

  Future<bool> _startTurn(NodeSession from, NodeAsk ask) async {
    final principal = _principals[from.nodeId];
    if (principal == null) return false;
    final runtime = _hub.context.runtime;
    final parts = SessionKeys.parse(ask.sessionKey);
    final agentId = parts == null
        ? runtime.agents.defaultAgent.id
        : agentCalled(runtime, parts.agentId)?.id;
    if (agentId == null) return false;
    final key = 'agent:$agentId:${parts?.rest ?? ask.sessionKey}';
    final session = await runtime.sessions.ofKey(
      key,
      ifAbsent: NewSession(
        requestId: 'openclaw-node-${registry.newId()}',
        agentId: agentId,
        key: key,
      ),
      by: principal,
    );
    await runtime.prompts.submit(
      PromptSubmission(
        sessionId: session.id,
        submissionId: ask.requestId,
        text: ask.text,
      ),
      by: principal,
    );
    return true;
  }

  Future<void> close() async {
    for (final close in _closers) {
      await close();
    }
    if (!_isOpen) return;
    await _revoked?.cancel();
    if (identical(_binding?.current?.registry, registry)) {
      _binding?.current = null;
    }
    await registry.close();
  }
}

final class _ConnectionLink implements NodeLink {
  _ConnectionLink(this._node);

  final OpenClawConnection _node;

  @override
  String get connId => _node.id;

  @override
  void send(String event, Map<String, Object?> payload) =>
      _node.sendEvent(event, payload);

  @override
  void close(String reason) => unawaited(_node.close(4001, reason));
}
