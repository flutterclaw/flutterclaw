import 'dart:async';

import 'package:fc_native/fc_native.dart'
    show NativeException, NativeSystem, NativeWakeReason;
import 'package:fc_runtime/fc_runtime.dart' show WakeScheduler, WorkLease;
import 'package:logging/logging.dart';

import '../host_failure.dart';
import '../kept_events.dart';

final Logger _log = Logger('host.wakes');

typedef _Alarm = ({DateTime? at});

/// The one alarm of the app. The native side remembers it over a restart of the
/// phone and an update of the app; here it is only kept from being set twice.
final class WakeBell implements WakeScheduler {
  /// [hold] keeps the phone awake for a moment.
  WakeBell(this._system, {required this._hold});

  /// How long an agent may take to start, when the wake started the process.
  /// iOS gives half a minute in all, Android twenty seconds for the first
  /// lease.
  static const Duration patience = Duration(seconds: 25);

  /// How long the agent has to take a lease of its own after it heard the bell.
  static const Duration handover = Duration(seconds: 3);

  final NativeSystem _system;
  final Future<WorkLease> Function(Duration atMost) _hold;

  /// Several wakes before the agent listens are one.
  final KeptEvents<Object> _rings = KeptEvents(capacity: 1);
  _Alarm? _wanted;

  /// What the native side has. Null when that is unknown.
  _Alarm? _set;
  Future<void>? _setting;
  bool _isHolding = false;
  bool _isClosed = false;

  @override
  late final Stream<void> wakes = _rings.stream.map<void>((_) {});

  /// Only the latest of several requests is sent, so whoever asked for another
  /// moment before hears how that one went.
  @override
  Future<void> schedule(DateTime? at) async {
    _wanted = (at: at?.toUtc());
    if (_setting == null && _wanted == _set || _isClosed) return;
    await (_setting ??= _catchUp());
  }

  Future<void> _catchUp() async {
    try {
      do {
        final next = _wanted!;
        // Unknown until it is certain: a failure is not a success next time.
        _set = null;
        try {
          await _system.scheduleWake(next.at);
          _set = next;
        } on NativeException catch (error, stack) {
          if (_wanted == next) {
            Error.throwWithStackTrace(HostFailure.of(error), stack);
          }
        }
      } while (_wanted != _set && !_isClosed);
    } finally {
      _setting = null;
    }
  }

  /// The system woke the process.
  void ring(NativeWakeReason reason) {
    if (_isClosed) return;
    // The alarm is used up, or belongs to another time zone now. A look at the
    // connections has nothing to do with it.
    if (reason != NativeWakeReason.pulse) _set = null;
    _rings.add(reason);
    unawaited(_bridge());
  }

  /// The system lets the phone sleep again as soon as nobody holds a lease.
  Future<void> _bridge() async {
    if (_isHolding) return;
    _isHolding = true;
    try {
      final lease = await _hold(patience);
      await Future.any([_rings.listened, lease.expired]);
      if (_rings.hasListener) {
        await Future.any([Future<void>.delayed(handover), lease.expired]);
      }
      await lease.release();
    } on HostFailure catch (error) {
      _log.info('No time after a wake: $error');
    } finally {
      _isHolding = false;
    }
  }

  void close() {
    _isClosed = true;
    _rings.close();
  }
}
