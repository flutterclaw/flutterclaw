import 'dart:async';

import 'package:collection/collection.dart';

import '../api/asks.dart';
import '../api/live.dart';
import '../api/machine.dart';

/// What waits for the user on any machine, oldest first.
///
/// The machines are only listened to while somebody listens here, because each
/// may have to do something to know its requests.
final class MergedAsks implements Live<List<Ask>> {
  MergedAsks(this._machines) {
    _changes = StreamController.broadcast(onListen: _start, onCancel: _stop);
  }

  final Live<List<Machine>> _machines;
  late final StreamController<List<Ask>> _changes;
  StreamSubscription<List<Machine>>? _fleet;
  final Map<Machine, StreamSubscription<List<Ask>>> _sources = {};
  List<Ask> _last = const [];

  @override
  Stream<List<Ask>> get changes => _changes.stream;

  /// The same list as long as nothing changed.
  @override
  List<Ask> get value {
    final next = [for (final machine in _machines.value) ...machine.asks.value];
    // Those without a time keep their order at the end.
    mergeSort(
      next,
      compare: (a, b) => switch ((a.askedAt, b.askedAt)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final x?, final y?) => x.compareTo(y),
      },
    );
    return _isSame(next) ? _last : _last = List.unmodifiable(next);
  }

  bool _isSame(List<Ask> next) {
    if (next.length != _last.length) return false;
    for (var i = 0; i < next.length; i++) {
      if (!identical(next[i], _last[i])) return false;
    }
    return true;
  }

  void _start() {
    value;
    _fleet = _machines.changes.listen((_) => _follow());
    _follow();
  }

  void _follow() {
    final machines = _machines.value.toSet();
    _sources.removeWhere((machine, subscription) {
      if (machines.contains(machine)) return false;
      unawaited(subscription.cancel());
      return true;
    });
    for (final machine in machines) {
      _sources[machine] ??= machine.asks.changes.listen((_) => _emit());
    }
    _emit();
  }

  void _emit() {
    final last = _last;
    final next = value;
    if (!identical(last, next) && !_changes.isClosed) _changes.add(next);
  }

  void _stop() {
    unawaited(_fleet?.cancel());
    for (final subscription in _sources.values) {
      unawaited(subscription.cancel());
    }
    _sources.clear();
  }

  void close() {
    _stop();
    unawaited(_changes.close());
  }
}
