import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import 'registry.dart';

final Logger _log = Logger('fc.gateway.openclaw.nodes');

/// Why a node asks the agent for a turn.
enum NodeAskKind {
  /// Something the user said to the node.
  voice,

  /// A link or a shortcut on the node.
  request,
}

/// A turn a node asks for.
typedef NodeAsk = ({
  NodeAskKind kind,
  String text,

  /// The session key the node names, or the one the reference picks.
  String sessionKey,

  /// Unique for one utterance, so that a repeated event starts one turn.
  String requestId,
});

/// Starts the turn. False when it cannot be started.
typedef StartTurn = Future<bool> Function(NodeSession from, NodeAsk ask);

/// Answers `node.event`: what a node tells the gateway on its own.
final class NodeEvents {
  NodeEvents(this._registry, this._announce, this._startTurn);

  static const int _maxText = 20000;
  static const Duration _presenceThrottle = Duration(minutes: 1);
  static const Set<String> _triggers = {
    'background',
    'silent_push',
    'bg_app_refresh',
    'significant_location',
    'manual',
    'connect',
  };

  final NodeRegistry _registry;
  final void Function(String event, JsonMap payload) _announce;
  final StartTurn _startTurn;
  final Map<String, DateTime> _presence = {};

  /// The payload of the answer. [payloadJson] is the text the node sent.
  Future<JsonMap> handle(
    NodeSession from,
    String event,
    String? payloadJson,
  ) async {
    final payload = payloadJson == null
        ? null
        : tryDecodeJsonObject(payloadJson);
    JsonMap answer(bool handled, [String? reason]) => {
      'ok': true,
      'event': event,
      'handled': handled,
      'reason': ?reason,
    };
    switch (event) {
      case 'node.host.stats':
        return _hostStats(from, payload)
            ? answer(true, 'updated')
            : answer(false, 'invalid_payload');
      case 'node.presence.alive':
        final trigger = payload?['trigger'];
        if (trigger is! String || !_triggers.contains(trigger)) {
          return answer(false, 'invalid_payload');
        }
        return answer(true, _alive(from, trigger) ? 'persisted' : 'throttled');
      case 'push.apns.register':
        // There is no relay that could push to an iPhone for this gateway.
        return answer(false, 'registration_failed');
      case 'voice.transcript' || 'agent.request':
        final ask = _ask(from, event, payload);
        if (ask == null) return answer(false, 'invalid_payload');
        if (!await _start(from, ask)) {
          return answer(false, 'session_unavailable');
        }
        return {'ok': true};
      default:
        return answer(false, 'unsupported_event');
    }
  }

  NodeAsk? _ask(NodeSession from, String event, JsonMap? payload) {
    final isVoice = event == 'voice.transcript';
    final text = switch (payload?[isVoice ? 'text' : 'message']) {
      final String value => value.trim(),
      _ => '',
    };
    if (text.isEmpty || text.length > _maxText) return null;
    final key = switch (payload?['sessionKey']) {
      final String value when value.trim().isNotEmpty => value.trim(),
      _ => isVoice ? 'main' : 'node-${from.nodeId}',
    };
    final id = switch (payload?[isVoice ? 'eventId' : 'key']) {
      final String value when value.isNotEmpty && value.length <= 128 => value,
      _ => _registry.newId(),
    };
    return (
      kind: isVoice ? NodeAskKind.voice : NodeAskKind.request,
      text: text,
      sessionKey: key,
      requestId: 'node:${from.nodeId}:$id',
    );
  }

  Future<bool> _start(NodeSession from, NodeAsk ask) async {
    try {
      return await _startTurn(from, ask);
    } on Object catch (error, stack) {
      // The text of the user stays out of the log.
      _log.warning(
        'A turn for a node failed: ${error.runtimeType}',
        null,
        stack,
      );
      return false;
    }
  }

  bool _alive(NodeSession from, String trigger) {
    final now = _registry.now();
    final last = _presence[from.nodeId];
    if (last != null && now.difference(last) < _presenceThrottle) return false;
    final record = _registry.store.find(from.nodeId);
    if (record == null) return false;
    _presence[from.nodeId] = now;
    _registry.update(record.seen(now, trigger));
    return true;
  }

  bool _hostStats(NodeSession from, JsonMap? payload) {
    if (payload == null) return false;
    int? count(String key) => switch (payload[key]) {
      final int value when value >= 0 => value,
      _ => null,
    };
    final cpus = count('cpuCount');
    final total = count('memoryTotalBytes');
    final free = count('memoryFreeBytes');
    if (cpus == null || cpus < 1 || cpus > 4096) return false;
    if (total == null || free == null || free > total) return false;
    final diskTotal = count('diskTotalBytes');
    final diskFree = count('diskAvailableBytes');
    if ((diskTotal == null) != (diskFree == null)) return false;
    if (diskTotal != null && diskFree! > diskTotal) return false;
    final load = switch (payload['loadAverage']) {
      [final num a, final num b, final num c] => [a, b, c],
      _ => null,
    };
    final model = payload['cpuModel'];
    final record = _registry.store.find(from.nodeId);
    if (record == null) return false;
    final stats = withoutNulls({
      'cpuCount': cpus,
      'loadAverage': load,
      'memoryTotalBytes': total,
      'memoryFreeBytes': free,
      'diskTotalBytes': diskTotal,
      'diskAvailableBytes': diskFree,
      'cpuModel': model is String && model.isNotEmpty && model.length <= 256
          ? model
          : null,
      'uptimeMs': count('uptimeMs'),
      'networkRxBytes': count('networkRxBytes'),
      'networkTxBytes': count('networkTxBytes'),
      'updatedAtMs': _registry.now().millisecondsSinceEpoch,
    });
    _registry.update(record.withHostStats(stats));
    _announce('node.hostStats', {'nodeId': from.nodeId, 'hostStats': stats});
    return true;
  }
}
