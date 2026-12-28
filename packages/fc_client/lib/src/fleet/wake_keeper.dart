import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart' show TimerFactory, systemTimer;

import '../ports/managed_machine.dart';

/// Decides which machines are connected.
///
/// On the screen all of them are, because the Inbox shows what any of them
/// wants. In the background each rests as soon as it has nothing to do for a
/// while. A timer runs only between leaving the screen and that moment.
final class WakeKeeper {
  WakeKeeper({
    required this._isSendingTo,
    this._clock = const SystemClock(),
    this._startTimer = systemTimer,
  });

  /// How long a machine stays connected in the background with nothing to do.
  static const Duration grace = Duration(seconds: 30);

  /// Machines say when they are done. This is for one that forgets it.
  static const Duration recheck = Duration(minutes: 5);

  final bool Function(String machineId) _isSendingTo;
  final Clock _clock;
  final TimerFactory _startTimer;
  final Map<String, _Watched> _machines = {};
  Timer? _timer;
  bool _isForeground = false;
  bool? _isOnline;

  /// Null as long as the system has not said it.
  bool? get isOnline => _isOnline;

  /// [neverRests] is for the machine on this phone, which needs no network.
  void add(ManagedMachine machine, {bool neverRests = false}) {
    final watched = _watch(machine)
      ..isMember = true
      ..neverRests = neverRests;
    if (_isForeground || neverRests) _wake(watched);
  }

  /// Tells a machine somebody is signing in to how things are, and nothing
  /// else: it has a connection of its own for that.
  void inform(ManagedMachine machine) => _watch(machine);

  _Watched _watch(ManagedMachine machine) {
    if (_machines[machine.id] case final known?) return known;
    machine.isForeground = _isForeground;
    if (_isOnline case final isOnline?) {
      machine.networkChanged(isOnline: isOnline);
    }
    return _machines[machine.id] = _Watched(machine);
  }

  void remove(String machineId) {
    _machines.remove(machineId);
    _schedule();
  }

  set isForeground(bool value) {
    if (value == _isForeground) return;
    _isForeground = value;
    for (final watched in _machines.values) {
      watched.machine.isForeground = value;
      if (value) {
        _wake(watched);
      } else {
        watched.restsAt = _clock.elapsed() + grace;
      }
    }
    _schedule();
  }

  void networkChanged({required bool isOnline}) {
    _isOnline = isOnline;
    for (final watched in _machines.values) {
      watched.machine.networkChanged(isOnline: isOnline);
    }
  }

  /// Ends the grace of all machines that have nothing to do. Does nothing while
  /// the app is on the screen, where the Inbox needs them.
  void restNow() {
    if (_isForeground) return;
    final now = _clock.elapsed();
    for (final watched in _machines.values) {
      if (watched.restsAt > now) watched.restsAt = now;
    }
    _review();
  }

  /// There is something to do for the machine, or it has just finished.
  void need(String machineId, {bool wakes = true}) {
    final watched = _machines[machineId];
    if (watched == null || _isForeground) return;
    if (wakes) _wake(watched);
    watched.restsAt = _clock.elapsed() + grace;
    _schedule();
  }

  void _wake(_Watched watched) {
    if (watched.isAwake || !watched.isMember) return;
    watched.isAwake = true;
    watched.machine.wake();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (_isForeground) return;
    Duration? next;
    for (final watched in _machines.values) {
      if (!watched.isAwake || watched.neverRests) continue;
      if (next == null || watched.restsAt < next) next = watched.restsAt;
    }
    if (next == null) return;
    final wait = next - _clock.elapsed();
    _timer = _startTimer(wait.isNegative ? Duration.zero : wait, _review);
  }

  void _review() {
    final now = _clock.elapsed();
    for (final watched in _machines.values.toList()) {
      if (!watched.isAwake || watched.neverRests || watched.restsAt > now) {
        continue;
      }
      final machine = watched.machine;
      if (machine.isBusy || _isSendingTo(machine.id)) {
        watched.restsAt = now + recheck;
      } else {
        watched.isAwake = false;
        unawaited(machine.rest());
      }
    }
    _schedule();
  }

  void close() {
    _timer?.cancel();
    _machines.clear();
  }
}

final class _Watched {
  _Watched(this.machine);

  final ManagedMachine machine;
  bool isMember = false;
  bool neverRests = false;
  bool isAwake = false;

  /// On the monotonic clock. Only meaningful in the background.
  Duration restsAt = Duration.zero;
}
