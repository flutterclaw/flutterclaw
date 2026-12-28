import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../wire/errors.dart';
import 'encode.dart';
import 'invoker.dart';
import 'registry.dart';
import 'tool_media.dart';
import 'tool_spec.dart';

final Logger _log = Logger('fc.gateway.openclaw.nodes');

/// Longest JSON the model is shown of one answer.
const int _maxText = 40000;

/// What the tool works with. A runtime keeps its tools until it closes, so the
/// gateway that runs now puts itself here and takes itself out again.
final class NodesBinding {
  ({NodeRegistry registry, NodeInvoker invoker})? current;
}

/// Lets the agent use the devices that are connected as nodes. It is offered
/// only while there is one with an approved command.
final class NodesTool extends Tool {
  NodesTool(this._binding, this._media);

  final NodesBinding _binding;
  final MediaService _media;

  // Only reached while a gateway is there: isAvailable says so.
  NodeRegistry get _registry => _binding.current!.registry;

  @override
  ToolDescriptor get descriptor => const ToolDescriptor(
    name: 'nodes',
    description: nodesToolDescription,
    parameters: nodesToolParameters,
    toolset: 'nodes',
    risk: ToolRisk.control,
    isEager: true,
    hasUntrustedOutput: true,
    // The longest recording, and time to send it.
    timeout: Duration(minutes: 7),
  );

  @override
  bool isAvailable(Principal principal) =>
      _binding.current?.registry.connected.any(
        (node) => node.effective.commands.isNotEmpty,
      ) ??
      false;

  @override
  ToolRisk riskOf(JsonMap arguments) {
    final action = arguments['action'];
    return switch (action) {
      'status' || 'describe' => ToolRisk.read,
      'notify' => ToolRisk.outbound,
      'notifications_action' =>
        arguments['notificationAction'] == 'reply'
            ? ToolRisk.outbound
            : ToolRisk.control,
      _ => riskOfCommand(_commandOf(arguments) ?? ''),
    };
  }

  /// The node command behind a call, when it is one.
  String? _commandOf(JsonMap arguments) {
    final action = arguments['action'];
    if (action is! String) return null;
    return readActions[action] ??
        switch (action) {
          'notify' => 'system.notify',
          'camera_snap' => 'camera.snap',
          'camera_clip' => 'camera.clip',
          'photos_latest' => 'photos.latest',
          'screen_record' => 'screen.record',
          'screen_snapshot' => 'screen.snapshot',
          'location_get' => 'location.get',
          'notifications_action' => 'notifications.actions',
          'which' => 'system.which',
          'invoke' => arguments.str('invokeCommand')?.trim(),
          _ => null,
        };
  }

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final wanted = arguments.str('node');
    final node = _binding.current == null ? null : _find(wanted);
    final command = _commandOf(arguments);
    if (command == null) {
      return ToolActionSummary(
        action: say('Look at the connected devices'),
        explanation: say(
          'Reads which devices are connected and what they offer.',
        ),
      );
    }
    final name = node == null ? wanted : _nameAmongAll(node);
    final values = {'command': command, 'device': name ?? ''};
    return ToolActionSummary(
      action: name == null
          ? say('Run {command} on a connected device', {'command': command})
          : say('Run {command} on {device}', values),
      explanation: say('Asks another device to run a command.'),
      scope: node == null ? null : 'nodes:$command@${node.nodeId}',
      scopeLabel: node == null ? null : say('{command} on {device}', values),
    );
  }

  String _name(NodeSession node) =>
      _registry.store.find(node.nodeId)?.displayName ?? node.nodeId;

  /// The name, with the start of the id when others have the same name.
  String _nameAmongAll(NodeSession node) {
    final name = _name(node);
    final isTaken = _registry.connected.any(
      (other) => other.nodeId != node.nodeId && _name(other) == name,
    );
    final id = node.nodeId;
    return isTaken && name != id
        ? '$name (${id.length > 8 ? id.substring(0, 8) : id})'
        : name;
  }

  /// By id, address or name. Without [wanted], the only node there is.
  NodeSession? _find(String? wanted) {
    final nodes = [..._registry.connected];
    final text = wanted?.trim().toLowerCase() ?? '';
    if (text.isEmpty) return nodes.length == 1 ? nodes.single : null;
    for (final matches in <bool Function(NodeSession)>[
      (n) => n.nodeId.toLowerCase() == text,
      (n) => _name(n).toLowerCase() == text,
      (n) => _nameAmongAll(n).toLowerCase() == text,
      (n) => n.declaration.details.remoteIp == text,
      (n) => text.length >= 6 && n.nodeId.toLowerCase().startsWith(text),
    ]) {
      final found = nodes.where(matches).toList();
      if (found.length == 1) return found.single;
      if (found.length > 1) return null;
    }
    return null;
  }

  JsonMap _view(NodeSession node) => nodeView(
    _registry.store.find(node.nodeId)!,
    node.live,
    showsPending: false,
  );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final action = arguments.str('action') ?? '';
    final invoker = _binding.current?.invoker;
    if (invoker == null) {
      return const ToolResult.error(
        'No node is connected.',
        wasExecuted: false,
      );
    }
    if (action == 'status') {
      return ToolResult.json({
        'nodes': [for (final node in _registry.connected) _view(node)],
      });
    }
    final node = _find(arguments.str('node'));
    if (node == null) {
      final names = [for (final n in _registry.connected) _nameAmongAll(n)]
          .join(', ');
      return ToolResult.error(
        'agent=${context.agentId} action=$action: name one connected node '
        '(${names.isEmpty ? 'none is connected' : names})',
        wasExecuted: false,
      );
    }
    ToolResult failed(String why, {bool ran = false}) => ToolResult.error(
      'agent=${context.agentId} node=${_nameAmongAll(node)} action=$action: $why',
      wasExecuted: ran,
    );
    if (action == 'describe') return ToolResult.json(_view(node));

    Future<Object?> invoke(
      String command, [
      JsonMap? params,
      Duration? timeout,
    ]) async {
      final result = await invoker.invoke(
        InvokeRequest(
          nodeId: node.nodeId,
          command: command,
          params: params == null ? null : withoutNulls(params),
          timeout: timeout,
          idempotencyKey: _registry.newId(),
          callerId: 'agent:${context.sessionId ?? context.agentId}',
          isFromAgent: true,
          cancel: context.cancel,
        ),
      );
      return result.payload;
    }

    try {
      switch (action) {
        case 'camera_snap' ||
            'photos_latest' ||
            'camera_clip' ||
            'screen_record' ||
            'screen_snapshot':
          return await runMediaAction(
            action,
            arguments,
            nodeName: _nameAmongAll(node),
            invoke: invoke,
            media: _media,
          );
        case 'notify':
          final title = arguments.str('title')?.trim() ?? '';
          final body = arguments.str('body')?.trim() ?? '';
          if (title.isEmpty && body.isEmpty) {
            return failed('title or body required');
          }
          await invoke('system.notify', {
            'title': title,
            'body': body,
            'sound': arguments.str('sound'),
            'priority': arguments.str('priority'),
            'delivery': arguments.str('delivery'),
          });
          return const ToolResult(text: '{"ok":true}');
        case 'location_get':
          final wait = arguments.integer('locationTimeoutMs');
          return _text(
            await invoke('location.get', {
              'maxAgeMs': arguments.integer('maxAgeMs'),
              'desiredAccuracy': arguments.str('desiredAccuracy'),
              'timeoutMs': wait,
            }, wait == null ? null : Duration(milliseconds: wait + 15000)),
          );
        case 'notifications_action':
          final key = arguments.str('notificationKey') ?? '';
          final what = arguments.str('notificationAction') ?? '';
          final reply = arguments.str('notificationReplyText')?.trim() ?? '';
          if (key.isEmpty) return failed('notificationKey required');
          if (!const {'open', 'dismiss', 'reply'}.contains(what)) {
            return failed('notificationAction must be open|dismiss|reply');
          }
          if (what == 'reply' && reply.isEmpty) {
            return failed(
              'notificationReplyText required when notificationAction=reply',
            );
          }
          return _text(
            await invoke('notifications.actions', {
              'key': key,
              'action': what,
              'replyText': reply.isEmpty ? null : reply,
            }),
          );
        case 'which':
          final bins = arguments.strings('bins');
          if (bins.isEmpty) return failed('bins required');
          return _text(await invoke('system.which', {'bins': bins}));
        case 'invoke':
          final command = arguments.str('invokeCommand')?.trim() ?? '';
          if (command.isEmpty) return failed('invokeCommand required');
          if (blockedAgentCommands.contains(command)) {
            return failed('invokeCommand "$command" is reserved');
          }
          if (commandsWithOwnAction[command] case final own?) {
            return failed('use action="$own" for $command');
          }
          JsonMap? params;
          if (arguments.str('invokeParamsJson') case final json?) {
            params = tryDecodeJsonObject(json);
            if (params == null) {
              return failed('invokeParamsJson must be a JSON object');
            }
          }
          final wait = arguments.integer('invokeTimeoutMs');
          return _text(
            await invoke(
              command,
              params,
              wait == null || wait <= 0 ? null : Duration(milliseconds: wait),
            ),
          );
        default:
          final command = readActions[action];
          if (command == null) return failed('Unknown action');
          return _text(await invoke(command, const {}));
      }
    } on OpenClawError catch (error) {
      return failed(error.message, ran: true);
    } on MediaRefused catch (error) {
      return failed(error.why, ran: true);
    } on Object catch (error, stack) {
      _log.warning('The nodes tool failed: ${error.runtimeType}', null, stack);
      return failed('the device could not be used', ran: true);
    }
  }

  /// A JSON answer of a node, without the bulk of binary fields.
  ToolResult _text(Object? payload) {
    Object? slim(Object? value) => switch (value) {
      final Map<String, Object?> map => {
        for (final MapEntry(:key, :value) in map.entries)
          key: key == 'base64' && value is String
              ? '(${value.length} characters left out)'
              : slim(value),
      },
      final List<Object?> list => [for (final item in list) slim(item)],
      _ => value,
    };
    if (payload == null) return const ToolResult(text: '{"ok":true}');
    final text = jsonEncode(slim(payload));
    return ToolResult(
      text: text.length <= _maxText
          ? text
          : '${text.substring(0, _maxText)}\n(cut off)',
    );
  }
}
