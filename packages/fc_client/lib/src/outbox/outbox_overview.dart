import 'package:collection/collection.dart';

import '../api/chat.dart';
import '../api/live.dart';
import 'chat_queue.dart';

/// What the outside sees of all queues together.
final class OutboxOverview {
  /// [_queues] is the map the outbox works with.
  OutboxOverview(this._queues);

  final Map<ChatRef, ChatQueue> _queues;
  final Map<String, LiveValue<List<ChatRef>>> _unborn = {};
  final LiveValue<Set<String>> _machinesWithWork = LiveValue(const {});

  Live<Set<String>> get machinesWithWork => _machinesWithWork;

  Live<List<ChatRef>> unborn(String machineId) =>
      _unborn.putIfAbsent(machineId, () => LiveValue(_unbornOf(machineId)));

  Set<ChatQueue> of(String machineId) => {
    for (final queue in _queues.values)
      if (queue.ref.machineId == machineId) queue,
  };

  List<ChatRef> _unbornOf(String machineId) => [
    for (final queue in of(machineId))
      if (queue.isUnborn && queue.parcels.isNotEmpty) queue.ref,
  ];

  /// To be called after every change.
  void review() {
    for (final MapEntry(:key, :value) in _unborn.entries) {
      final next = _unbornOf(key);
      if (!const ListEquality<ChatRef>().equals(next, value.value)) {
        value.value = next;
      }
    }
    final busy = {
      for (final queue in _queues.values)
        if (queue.hasWork) queue.ref.machineId,
    };
    if (!const SetEquality<String>().equals(busy, _machinesWithWork.value)) {
      _machinesWithWork.value = busy;
    }
  }

  void forgetMachine(String machineId) {
    review();
    _unborn.remove(machineId)?.close();
  }

  void close() {
    for (final live in _unborn.values) {
      live.close();
    }
    _machinesWithWork.close();
  }
}
