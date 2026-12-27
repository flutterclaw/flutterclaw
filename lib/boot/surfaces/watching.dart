import 'dart:async';

import 'package:fc_client/fc_client.dart' show Fleet, Live, Machine;

/// Listens to something of every machine, also of those that are added later.
final class WatchMachines {
  WatchMachines(this._fleet, {required this._of, required this._onChange}) {
    _machines = _fleet.machines.changes.listen((_) {
      _follow();
      _onChange();
    });
    _follow();
  }

  final Fleet _fleet;
  final Iterable<Live<Object?>> Function(Machine machine) _of;
  final void Function() _onChange;
  late final StreamSubscription<List<Machine>> _machines;
  Map<Live<Object?>, StreamSubscription<Object?>> _sources = {};

  /// Which values count has changed for another reason.
  void review() => _follow();

  void _follow() {
    final before = _sources;
    _sources = {
      for (final machine in _fleet.machines.value)
        for (final live in _of(machine))
          live: before.remove(live) ?? live.changes.listen((_) => _onChange()),
    };
    for (final subscription in before.values) {
      unawaited(subscription.cancel());
    }
  }

  Future<void> close() async {
    await _machines.cancel();
    for (final subscription in _sources.values) {
      unawaited(subscription.cancel());
    }
  }
}
