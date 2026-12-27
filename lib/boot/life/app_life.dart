import 'dart:async';

import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart' show WorkLease;
import 'package:logging/logging.dart';

import '../../host/host_failure.dart';
import 'life_policy.dart';

final Logger _log = Logger('app.life');

/// Tells the parts of the app what they may do, whenever that changes. The rules
/// are in [ordersFor].
final class AppLife {
  AppLife({
    required this._isAndroid,
    required this._isVisible,
    required this._isServed,
    required this._isBusy,
    required this._isInTalk,
    required this._attend,
    required this._suspend,
    required this._resume,
    required this._hold,
  });

  /// Somebody who looks at another app for a moment finds everything as it was.
  static const Duration grace = Duration(seconds: 5);

  /// The system is asked to wait until the goodbye is said. iOS gives about
  /// half a minute.
  static const Duration patience = Duration(seconds: 20);

  final bool _isAndroid;
  final Live<bool> _isVisible;
  final Live<bool> _isServed;
  final Live<bool> _isBusy;
  final Live<bool> _isInTalk;

  final void Function({required bool isAttentive}) _attend;
  final Future<void> Function() _suspend;
  final Future<void> Function() _resume;
  final Future<WorkLease> Function(Duration atMost) _hold;

  final List<StreamSubscription<Object?>> _listening = [];
  LifeOrders? _orders;

  /// What the agents of this phone have been told. New ones serve.
  bool _isServing = true;
  bool _isSettling = false;
  bool _isClosed = false;

  /// Completed when the orders have changed, which ends the [grace].
  Completer<void> _changed = Completer();

  LifeOrders get orders => ordersFor(
    LifeFacts(
      isAndroid: _isAndroid,
      isVisible: _isVisible.value,
      isServed: _isServed.value,
      isBusy: _isBusy.value,
      isInTalk: _isInTalk.value,
    ),
  );

  void start() {
    for (final fact in [_isVisible, _isServed, _isBusy, _isInTalk]) {
      _listening.add(fact.changes.listen((_) => _review()));
    }
    _review();
  }

  /// Other agents run in place of the ones before. They serve, whatever those
  /// were told.
  void agentsStarted() {
    _isServing = true;
    _review(isForced: true);
  }

  void _review({bool isForced = false}) {
    if (_isClosed) return;
    final orders = this.orders;
    if (orders == _orders && !isForced) return;
    _log.info('$orders');
    if (orders.isAttentive != _orders?.isAttentive) {
      _attend(isAttentive: orders.isAttentive);
    }
    _orders = orders;
    _changed.complete();
    _changed = Completer();
    if (!_isSettling) unawaited(_settle());
  }

  bool get _isDone => _isClosed || _orders!.isServing == _isServing;

  Future<void> _settle() async {
    _isSettling = true;
    while (!_isDone) {
      if (_orders!.isServing) {
        _isServing = true;
        await _resume();
      } else {
        await _sayGoodbye();
      }
    }
    _isSettling = false;
  }

  Future<void> _sayGoodbye() async {
    WorkLease? lease;
    try {
      lease = await _hold(patience);
      final timer = Completer<void>();
      final waiting = Timer(grace, timer.complete);
      await Future.any([timer.future, lease.expired, _changed.future]);
      waiting.cancel();
    } on HostFailure catch (error) {
      _log.info('No time to wait: $error');
    }
    if (!_isDone) {
      _isServing = false;
      await _suspend();
    }
    await lease?.release();
  }

  Future<void> close() async {
    _isClosed = true;
    if (!_changed.isCompleted) _changed.complete();
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}
