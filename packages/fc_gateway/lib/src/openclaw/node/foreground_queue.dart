import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// A command that waits until the app of an iPhone is on screen again.
@immutable
final class ForegroundAction {
  const ForegroundAction({
    required this.id,
    required this.command,
    required this.paramsJson,
    required this.idempotencyKey,
    required this.enqueuedAt,
  });

  final String id;
  final String command;
  final String? paramsJson;
  final String idempotencyKey;
  final DateTime enqueuedAt;

  JsonMap toJson() => {
    'id': id,
    'command': command,
    'paramsJSON': paramsJson,
    'enqueuedAtMs': enqueuedAt.millisecondsSinceEpoch,
  };
}

/// The commands that wait for each node, kept in memory like the reference
/// does. Old ones are dropped when the queue is looked at, so no timer runs.
final class ForegroundQueue {
  ForegroundQueue(this._clock, this._newId);

  static const Duration ttl = Duration(minutes: 10);
  static const int maxPerNode = 64;

  final Clock _clock;
  final String Function() _newId;
  final Map<String, List<ForegroundAction>> _queues = {};

  List<ForegroundAction> of(String nodeId) {
    final queue = _queues[nodeId];
    if (queue == null) return const [];
    final oldest = _clock.now().subtract(ttl);
    queue.removeWhere((action) => !action.enqueuedAt.isAfter(oldest));
    if (queue.isEmpty) _queues.remove(nodeId);
    return List.unmodifiable(queue);
  }

  /// Adds a command once per [idempotencyKey].
  ForegroundAction add(
    String nodeId, {
    required String command,
    required String? paramsJson,
    required String idempotencyKey,
  }) {
    for (final action in of(nodeId)) {
      if (action.idempotencyKey == idempotencyKey) return action;
    }
    final action = ForegroundAction(
      id: _newId(),
      command: command,
      paramsJson: paramsJson,
      idempotencyKey: idempotencyKey,
      enqueuedAt: _clock.now(),
    );
    final queue = _queues.putIfAbsent(nodeId, () => [])..add(action);
    if (queue.length > maxPerNode) queue.removeAt(0);
    return action;
  }

  /// Drops what the node says it did. Returns the ids that were waiting.
  List<String> acknowledge(String nodeId, List<String> ids) {
    final known = {for (final action in of(nodeId)) action.id};
    final done = [
      for (final id in ids)
        if (known.contains(id)) id,
    ];
    _queues[nodeId]?.removeWhere((action) => done.contains(action.id));
    return done;
  }

  void removeWhere(
    String nodeId,
    bool Function(ForegroundAction action) test,
  ) => _queues[nodeId]?.removeWhere(test);

  void forget(String nodeId) => _queues.remove(nodeId);
}
