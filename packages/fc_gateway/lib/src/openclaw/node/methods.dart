import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../auth/client_record.dart';
import '../auth/scopes.dart';
import '../methods/method_table.dart';
import '../wire/errors.dart';
import 'broker.dart';
import 'command_policy.dart';
import 'encode.dart';
import 'invoker.dart';
import 'node_host.dart';
import 'registry.dart';
import 'store.dart';

/// Longest piece of streamed output a node may send at once, in bytes.
const int _maxChunk = 16 * 1024;

/// A device that is not an administrator manages only itself.
String? _ownDeviceOnly(MethodCall call) =>
    !call.isByAdministrator && call.caller.client?.kind == ClientKind.device
    ? call.from.deviceId
    : null;

/// Adds `node.*`, both what operators call and what nodes call.
void registerNodeMethods(MethodTable table, NodeHost host) {
  // Asked for when a request needs it, not while the gateway starts.
  NodeRegistry registry() => host.registry;
  NodeStore store() => host.registry.store;

  JsonMap view(MethodCall call, NodeRecord record) => nodeView(
    record,
    registry().session(record.nodeId)?.live,
    showsPending: call.scopes.allows(Scope.pairing),
    isSelf: record.nodeId == call.from.deviceId,
  );

  NodeRecord known(MethodCall call) {
    final nodeId = call.params.requireStr('nodeId').trim();
    return store().find(nodeId) ??
        (throw const OpenClawError.invalid('unknown nodeId'));
  }

  /// The record with the open request the call names, if the caller may
  /// decide about it.
  NodeRecord waiting(MethodCall call, String action) {
    final requestId = call.params.requireStr('requestId').trim();
    final record = store().findByRequest(requestId);
    final own = _ownDeviceOnly(call);
    if (own != null && record?.nodeId != own) {
      throw OpenClawError.invalid('node pairing $action denied');
    }
    return record ?? (throw const OpenClawError.invalid('unknown requestId'));
  }

  /// The session of the node that calls.
  NodeSession self(MethodCall call, String what) =>
      registry().sessionOf(call.from.id) ??
      (throw OpenClawError.unavailable(
        'node pairing changed while $what was active',
        retryable: true,
        details: const {'code': 'PAIRING_CHANGED'},
      ));

  // `openclaw node run` and the apps ask for these at every start. The phone
  // hosts no skills, tools or workers of a node, and answers as an older
  // gateway does, which they take quietly. Left to the table, the second such
  // call of a socket would get no answer at all.
  for (final name in const [
    'node.skills.update',
    'node.pluginTools.update',
    'node.runnerInventory.update',
    'node.pluginSurface.refresh',
  ]) {
    table.add(
      name,
      (call) => throw OpenClawError.invalid(
        call.from.isNode
            ? 'unknown method: $name'
            : 'unauthorized role: operator',
      ),
      scope: Scope.none,
      alsoForNodes: true,
      isAdvertised: false,
    );
  }

  table
    ..add('node.list', (call) {
      final nodes = [for (final record in store().all) view(call, record)]
        ..sort(compareNodeViews);
      return {'ts': registry().now().millisecondsSinceEpoch, 'nodes': nodes};
    }, scope: Scope.read)
    ..add('node.describe', (call) {
      final record = known(call);
      return {
        'ts': registry().now().millisecondsSinceEpoch,
        ...view(call, record),
      };
    }, scope: Scope.read)
    ..add('node.pair.list', (call) {
      final own = _ownDeviceOnly(call);
      final records = [
        for (final record in store().all)
          if (own == null || record.nodeId == own) record,
      ];
      int at(JsonMap row, String key) => (row[key] as int?) ?? 0;
      return {
        'pending': [
          for (final record in records)
            if (record.pending != null) pairingRequest(record),
        ]..sort((a, b) => at(b, 'ts').compareTo(at(a, 'ts'))),
        'paired': [
          for (final record in records)
            if (record.approved != null) pairedNode(record),
        ]..sort((a, b) => at(b, 'approvedAtMs') - at(a, 'approvedAtMs')),
      };
    }, scope: Scope.pairing)
    ..add('node.pair.approve', (call) {
      final record = waiting(call, 'approval');
      final required = record.pending!.requiredScopes;
      final missing = call.scopes.missing(required);
      if (missing != null) {
        throw OpenClawError.missingScope(missing, anyOf: required);
      }
      final requestId = record.pending!.requestId;
      final approved = registry().approve(requestId)!;
      return {'requestId': requestId, 'node': pairedNode(approved)};
    }, scope: Scope.pairing)
    ..add('node.pair.reject', (call) {
      final record = waiting(call, 'rejection');
      final requestId = record.pending!.requestId;
      registry().reject(requestId);
      return {'requestId': requestId, 'nodeId': record.nodeId};
    }, scope: Scope.pairing)
    ..add('node.pair.remove', (call) {
      final record = known(call);
      final own = _ownDeviceOnly(call);
      if (own != null && record.nodeId != own) {
        throw const OpenClawError.invalid('node pairing removal denied');
      }
      host.remove(record.nodeId);
      return {'nodeId': record.nodeId};
    }, scope: Scope.pairing)
    ..add('node.rename', (call) {
      final nodeId = call.params.requireStr('nodeId').trim();
      final name = call.params.requireStr('displayName').trim();
      if (name.isEmpty) {
        throw const OpenClawError.invalid('displayName required');
      }
      final own = _ownDeviceOnly(call);
      if (own != null && nodeId != own) {
        throw const OpenClawError.invalid('node rename denied');
      }
      if (!host.rename(nodeId, name)) {
        throw const OpenClawError.invalid('unknown nodeId');
      }
      return {'nodeId': nodeId, 'displayName': name};
    }, scope: Scope.pairing)
    ..add('node.invoke', (call) async {
      final params = call.params;
      final nodeId = params.requireStr('nodeId', min: 0).trim();
      final command = params.requireStr('command', min: 0).trim();
      final key = params.requireStr('idempotencyKey');
      if (nodeId.isEmpty || command.isEmpty) {
        throw const OpenClawError.invalid('nodeId and command required');
      }
      if (isAdminOnlyNodeCommand(command)) call.needs(Scope.admin);
      final wait = params.integer('timeoutMs', min: 0);
      final result = await host.invoker.invoke(
        InvokeRequest(
          nodeId: nodeId,
          command: command,
          params: params.raw('params'),
          timeout: wait == null ? null : Duration(milliseconds: wait),
          idempotencyKey: key,
          callerId: call.principal.id,
        ),
      );
      return result.toJson();
    }, scope: Scope.write)
    ..addForNodes('node.invoke.result', (call) {
      final params = call.params;
      final id = params.requireStr('id');
      final nodeId = params.requireStr('nodeId');
      params.require(const ['ok']);
      final ok = params.boolean('ok')!;
      final session = registry().sessionOf(call.from.id);
      if (nodeId != (call.from.deviceId ?? call.from.client.id)) {
        throw const OpenClawError.invalid('nodeId mismatch');
      }
      // Nodes send null for "none" and sometimes an object as text.
      var text = params.raw('payloadJSON');
      var payload = params.raw('payload');
      if (text != null && text is! String) {
        payload = text;
        text = null;
      }
      final json =
          text as String? ?? (payload == null ? null : jsonEncode(payload));
      final NodeReply reply;
      if (ok) {
        reply = NodeReply.ok(json);
      } else {
        final error = asJsonMap(params.raw('error')) ?? const {};
        reply = NodeReply.failed(
          NodeFailure(
            error.str('code') ?? '',
            error.str('message') ?? 'node invoke failed',
            details: asJsonMap(error['details']),
          ),
        );
      }
      final taken =
          session != null &&
          registry().broker.complete(call.from.id, id, reply);
      return taken ? {'ok': true} : {'ok': true, 'ignored': true};
    })
    ..addForNodes('node.invoke.progress', (call) {
      final params = call.params..require(const ['invokeId', 'seq', 'chunk']);
      final nodeId = params.requireStr('nodeId');
      if (nodeId != (call.from.deviceId ?? call.from.client.id)) {
        throw const OpenClawError.invalid('nodeId mismatch');
      }
      if (utf8.encode(params.str('chunk')!).length > _maxChunk) {
        throw const OpenClawError.invalid('progress chunk too large');
      }
      // No command is started with streaming, so nothing waits for pieces.
      return {'ok': true, 'ignored': true};
    })
    ..addForNodes('node.pending.pull', (call) {
      final session = self(call, 'pending actions');
      final policy = registry().policy;
      registry().queue.removeWhere(
        session.nodeId,
        (action) => policy.refusalOf(action.command, session.traits) != null,
      );
      return {
        'nodeId': session.nodeId,
        'actions': [
          for (final action in registry().queue.of(session.nodeId))
            action.toJson(),
        ],
      };
    })
    ..addForNodes('node.pending.ack', (call) {
      final session = self(call, 'pending actions');
      call.params.require(const ['ids']);
      final ids = call.params.strings('ids', max: 256)!;
      if (ids.isEmpty) {
        call.params.refuse('ids', 'must not have fewer than 1 items');
      }
      final asked = {
        for (final id in ids)
          if (id.trim().isNotEmpty) id.trim(),
      }.toList();
      registry().queue.acknowledge(session.nodeId, asked);
      // As the reference, which repeats the ids also when it had none of them.
      return {
        'nodeId': session.nodeId,
        'ackedIds': asked,
        'remainingCount': registry().queue.of(session.nodeId).length,
      };
    })
    ..addForNodes('node.pending.drain', (call) {
      final session = self(call, 'pending work');
      call.params.integer('maxItems', min: 1, max: 10);
      return {
        'nodeId': session.nodeId,
        'revision': 0,
        'items': [
          {
            'id': 'baseline-status',
            'type': 'status.request',
            'priority': 'default',
            'createdAtMs': registry().now().millisecondsSinceEpoch,
            'expiresAtMs': null,
          },
        ],
        'hasMore': false,
      };
    })
    ..addForNodes('node.event', (call) {
      final session = self(call, 'node event');
      final event = call.params.requireStr('event');
      final payload = call.params.raw('payload');
      final json =
          call.params.str('payloadJSON') ??
          (payload == null ? null : jsonEncode(payload));
      return host.events.handle(session, event, json);
    })
    ..announceEvents(const [
      'node.invoke.request',
      'node.pair.requested',
      'node.pair.resolved',
      'node.hostStats',
    ]);
}
