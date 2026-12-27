import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/event.dart';
import '../kernel/kernel.dart';
import '../kernel/phone_state.dart';

final Logger _log = Logger('fc.housekeeping');

/// Deletes what has served its purpose, at most once a day.
///
/// It never wakes the phone. When a day has passed it runs shortly after the
/// start, or after something else woke the runtime: the end of a turn, an alarm,
/// a charger. The time of the last run is stored, so that an app that is opened
/// often does not clean up each time.
final class Housekeeping {
  Housekeeping(this._kernel, this._chores);

  static const String _key = 'housekeeping.last_at';
  static const Duration _interval = Duration(days: 1);

  /// Leaves the first seconds to what the user opened the app for.
  static const Duration _delay = Duration(seconds: 20);

  final Kernel _kernel;

  /// Named for the log. They run one after the other, and a failure of one does
  /// not keep the others from running.
  final Map<String, FutureOr<void> Function()> _chores;

  final CancelToken _life = CancelToken();
  final List<StreamSubscription<void>> _subscriptions = [];
  Timer? _timer;
  Future<void>? _running;

  void start() {
    _subscriptions
      ..add(
        _kernel.events.stream
            .where((event) => event is TurnCompleted)
            .listen((_) => _consider()),
      )
      ..add(_kernel.host.wakes.wakes.listen((_) => _consider()))
      ..add(_kernel.host.statusChanges.listen((_) => _consider()));
    if (_isDue) _timer = Timer(_delay, _begin);
  }

  /// Waits for the chore under way, because it uses the database.
  Future<void> close() async {
    _life.cancel('The runtime closes.');
    _timer?.cancel();
    _timer = null;
    await Future.wait([
      for (final subscription in _subscriptions) subscription.cancel(),
    ]);
    _subscriptions.clear();
    await _running;
  }

  DateTime? _nextLook;

  bool get _isDue {
    final last = DateTime.tryParse(_kernel.store.meta.read(_key) ?? '');
    // A clock that was set back must not postpone it for years.
    return last == null || _kernel.now.difference(last).abs() >= _interval;
  }

  /// Called often, so the database is asked once an hour at most.
  void _consider() {
    if (_timer != null || _running != null || _life.isCancelled) return;
    final now = _kernel.now;
    if (_nextLook case final next? when now.isBefore(next)) return;
    if (!_isDue) {
      _nextLook = now.add(const Duration(hours: 1));
      return;
    }
    _begin();
  }

  void _begin() {
    _timer = null;
    // The next event that finds the phone in a better state tries again.
    if (_running != null ||
        _kernel.host.status.savesEnergy ||
        _kernel.store.sessions.withOpenAdmissions().isNotEmpty) {
      return;
    }
    _running = _run().whenComplete(() => _running = null);
  }

  Future<void> _run() async {
    void stamp() =>
        _kernel.store.meta.write(_key, _kernel.now.toIso8601String());
    final chores = {'stamp': stamp, ..._chores};
    for (final MapEntry(key: name, value: chore) in chores.entries) {
      // Lets prompts and packets through between two chores.
      await Future<void>.delayed(Duration.zero);
      if (_life.isCancelled) return;
      try {
        await _life.race(Future.sync(chore));
      } on CancelledException {
        return;
      } on Object catch (error, stack) {
        _log.warning('The chore "$name" failed', error, stack);
      }
    }
  }
}
