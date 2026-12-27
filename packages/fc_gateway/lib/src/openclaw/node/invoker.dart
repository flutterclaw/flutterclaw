import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../wire/errors.dart';
import 'broker.dart';
import 'command_policy.dart';
import 'registry.dart';

/// The deadline of a command when the caller names none.
const Duration defaultInvokeTimeout = Duration(seconds: 30);

/// Pauses before a node that says it is still starting is asked again.
const List<Duration> _readinessRetries = [
  Duration(milliseconds: 100),
  Duration(milliseconds: 250),
  Duration(milliseconds: 500),
  Duration(seconds: 1),
];

/// How long a finished command is remembered for a repeated request.
const Duration _rememberedFor = Duration(minutes: 5);
const int _rememberedCount = 64;
const int _rememberedBytes = 64 * 1024;

/// What the reference runs through a plugin, which reports failures its own
/// way. Clients of the reference see that form.
const Set<String> _pluginCommands = {
  'camera.list',
  'camera.snap',
  'camera.clip',
  'location.get',
};

/// One command to one node.
@immutable
final class InvokeRequest {
  const InvokeRequest({
    required this.nodeId,
    required this.command,
    required this.idempotencyKey,
    required this.callerId,
    this.params,
    this.timeout,
    this.isFromAgent = false,
    this.cancel,
  });

  final String nodeId;
  final String command;
  final String idempotencyKey;

  /// Who asks. Idempotency keys of different callers never meet.
  final String callerId;

  /// A JSON value, or null for none.
  final Object? params;

  /// Null takes [defaultInvokeTimeout]; zero waits while the node is there.
  final Duration? timeout;

  /// The agent wants the answer now, so nothing is kept for later.
  final bool isFromAgent;
  final CancelToken? cancel;
}

/// What a node returned.
@immutable
final class InvokeResult {
  const InvokeResult(this.nodeId, this.command, this.payloadJson);

  final String nodeId;
  final String command;
  final String? payloadJson;

  /// [payloadJson] decoded, or as it is when it is not JSON.
  Object? get payload {
    final json = payloadJson;
    if (json == null) return null;
    try {
      return jsonDecode(json) as Object?;
    } on FormatException {
      return json;
    }
  }

  JsonMap toJson() => {
    'ok': true,
    'nodeId': nodeId,
    'command': command,
    'payload': ?payload,
    'payloadJSON': payloadJson,
  };
}

/// Runs commands on nodes: the checks, the deadline, the retries and the
/// answers of the reference when something is wrong.
///
/// A second request with the same idempotency key, from the same caller and for
/// the same command and parameters, gets the answer of the first and the node
/// is not asked again. The reference asks twice; asking once never does harm a
/// photo or a message twice.
final class NodeInvoker {
  NodeInvoker(this._registry, this._clock);

  final NodeRegistry _registry;
  final Clock _clock;
  final Map<String, ({String? params, Future<InvokeResult> result})> _open = {};
  final Map<String, ({String? params, InvokeResult result, Duration at})>
  _done = {};

  /// Fails with an [OpenClawError] that says why the command was refused or
  /// did not work.
  Future<InvokeResult> invoke(InvokeRequest request) async {
    final command = request.command.trim();
    final nodeId = request.nodeId.trim();
    _refusePrivate(command);
    final params = request.params;
    final paramsJson = params == null ? null : jsonEncode(params);
    final key = [
      request.callerId,
      nodeId,
      command,
      request.idempotencyKey,
    ].join('\u0000');

    _forgetOld();
    if (_done[key] case final done? when done.params == paramsJson) {
      return done.result;
    }
    if (_open[key] case final open? when open.params == paramsJson) {
      return open.result;
    }
    final result = _run(request, nodeId, command, paramsJson);
    _open[key] = (params: paramsJson, result: result);
    return result
        .then((value) {
          if ((value.payloadJson?.length ?? 0) <= _rememberedBytes) {
            _done[key] = (
              params: paramsJson,
              result: value,
              at: _clock.elapsed(),
            );
          }
          return value;
        })
        .whenComplete(() => _open.remove(key));
  }

  void _forgetOld() {
    final now = _clock.elapsed();
    _done.removeWhere((_, done) => now - done.at > _rememberedFor);
    while (_done.length > _rememberedCount) {
      _done.remove(_done.keys.first);
    }
  }

  void _refusePrivate(String command) {
    if (isPrivateNodeCommand(command)) {
      throw OpenClawError.invalid(
        'node.invoke does not allow private node controls',
        details: {'command': command},
      );
    }
    if (command == 'agent.cli.claude.run.v1') {
      throw OpenClawError.invalid(
        'node.invoke does not allow Claude agent runs; '
        'use sessions.catalog.continue',
        details: {'command': command},
      );
    }
    if (command.startsWith('system.execApprovals.')) {
      throw OpenClawError.invalid(
        'node.invoke does not allow system.execApprovals.*; '
        'use exec.approvals.node.*',
        details: {'command': command},
      );
    }
  }

  NodeSession _sessionFor(String nodeId, String command) {
    final session = _registry.session(nodeId);
    if (session == null) {
      if (_registry.store.find(nodeId) == null) {
        throw const OpenClawError.unavailable(
          'node pairing changed while invocation was active',
          retryable: true,
          details: {'code': 'PAIRING_CHANGED'},
        );
      }
      throw const OpenClawError.unavailable(
        'node not connected',
        details: {
          'code': 'NOT_CONNECTED',
          'nodeError': {
            'code': 'NOT_CONNECTED',
            'message': 'node not connected',
          },
          'nodeCommandDispatched': false,
        },
      );
    }
    final policy = _registry.policy;
    final refusal = policy.refusalOf(command, session.traits);
    if (refusal != null) {
      final pending = _registry.store.find(nodeId)?.pending;
      throw OpenClawError.invalid(
        policy.explain(
          refusal,
          command,
          session.declaration.details.platform,
          isAwaitingApproval:
              pending?.surface.commands.contains(command) ?? false,
        ),
        details: {'reason': refusal.token, 'command': command},
      );
    }
    return session;
  }

  Future<InvokeResult> _run(
    InvokeRequest request,
    String nodeId,
    String command,
    String? paramsJson,
  ) async {
    final timeout = request.timeout ?? defaultInvokeTimeout;
    final started = _clock.elapsed();
    for (var attempt = 0; ; attempt++) {
      final session = _sessionFor(nodeId, command);
      var left = timeout;
      if (timeout > Duration.zero) {
        left = timeout - (_clock.elapsed() - started);
        if (left <= Duration.zero) {
          throw _failure(session, command, NodeFailure.timeout);
        }
      }
      final reply = await _registry.broker.send(
        session.link,
        nodeId: nodeId,
        command: command,
        paramsJson: paramsJson,
        timeout: left,
        idempotencyKey: request.idempotencyKey,
        cancel: request.cancel,
      );
      final failure = reply.failure;
      if (failure == null) {
        return InvokeResult(nodeId, command, reply.payloadJson);
      }
      if (failure.code == 'NODE_NOT_READY' &&
          attempt < _readinessRetries.length &&
          !(request.cancel?.isCancelled ?? false)) {
        await Future<void>.delayed(_readinessRetries[attempt]);
        continue;
      }
      if (!request.isFromAgent &&
          _waitsForForeground(session, command, failure)) {
        throw _queued(request, nodeId, command, paramsJson, failure);
      }
      throw _failure(session, command, failure);
    }
  }

  bool _waitsForForeground(
    NodeSession session,
    String command,
    NodeFailure failure,
  ) {
    final platform = (session.declaration.details.platform ?? '').toLowerCase();
    return (platform.startsWith('ios') || platform.startsWith('ipados')) &&
        !_pluginCommands.contains(command) &&
        (command.startsWith('camera.') ||
            command.startsWith('screen.') ||
            command.startsWith('talk.')) &&
        (failure.code.toUpperCase() == 'NODE_BACKGROUND_UNAVAILABLE' ||
            failure.message.toUpperCase().contains('BACKGROUND_UNAVAILABLE'));
  }

  OpenClawError _queued(
    InvokeRequest request,
    String nodeId,
    String command,
    String? paramsJson,
    NodeFailure failure,
  ) {
    final action = _registry.queue.add(
      nodeId,
      command: command,
      paramsJson: paramsJson,
      idempotencyKey: request.idempotencyKey,
    );
    return OpenClawError.unavailable(
      'node command queued until iOS returns to foreground',
      retryable: true,
      details: {
        'code': 'QUEUED_UNTIL_FOREGROUND',
        'queuedActionId': action.id,
        'nodeId': nodeId,
        'command': command,
        // The phone has no push service of its own to wake an iPhone with.
        'wake': {
          'path': 'no-registration',
          'available': false,
          'throttled': false,
        },
        'nodeError': failure.toJson(),
      },
    );
  }

  OpenClawError _failure(
    NodeSession session,
    String command,
    NodeFailure failure,
  ) {
    final missing = _missingPermission(session, command, failure);
    final isPlugin = _pluginCommands.contains(command);
    final details = <String, Object?>{
      'nodeError': failure.toJson(),
      'nodeCommandDispatched': true,
      if (isPlugin) 'policyDenied': false,
      if (isPlugin) 'code': failure.code,
      'permissionMissing': ?missing?.details,
    };
    final message =
        missing?.message ?? (isPlugin ? failure.message : failure.text);
    return isPlugin
        ? OpenClawError.invalid(message, details: details)
        : OpenClawError.unavailable(message, details: details);
  }

  static const Map<String, String> _capabilityNames = {
    'notifications': 'Notifications',
    'accessibility': 'Accessibility',
    'eventPosting': 'Event Posting',
    'screenRecording': 'Screen Recording',
    'camera': 'Camera',
    'microphone': 'Microphone',
    'speechRecognition': 'Speech Recognition',
    'location': 'Location',
    'computerControl': 'Computer Control',
    'canvas': 'Canvas',
  };

  ({String message, JsonMap details})? _missingPermission(
    NodeSession session,
    String command,
    NodeFailure failure,
  ) {
    if (failure.code != 'PERMISSION_MISSING') return null;
    final capabilities = switch (failure.details?['capabilities']) {
      final List<Object?> list => [
        for (final item in list)
          if (item is String) item,
      ],
      _ => const <String>[],
    };
    final state = failure.details?['state'];
    if (capabilities.isEmpty || state is! String) return null;
    final name = session.declaration.details.displayName;
    final node = name == null ? session.nodeId : '$name (${session.nodeId})';
    final wanted = [for (final id in capabilities) _capabilityNames[id] ?? id]
        .join(', ');
    return (
      message:
          'PERMISSION_MISSING: $wanted required on node $node ($state). '
          'Grant access in the OpenClaw Mac app: Settings \u2192 This Mac '
          '\u2192 Permissions. Do not retry until the user confirms that '
          'access has been granted.',
      details: withoutNulls({
        'nodeId': session.nodeId,
        'nodeName': name,
        'command': command,
        'capabilities': capabilities,
        'state': state,
      }),
    );
  }
}
