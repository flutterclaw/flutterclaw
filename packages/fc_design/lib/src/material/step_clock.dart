import 'dart:async';

import 'package:flutter/widgets.dart';

/// Drives the few things that move for a long time, such as a spinner and the orb
/// of a working agent, with [rate] steps per second instead of one per display
/// frame.
///
/// There is one clock for all of them: three orbs with a timer each would ask for
/// three times as many frames. It stands still without a listener and while the
/// app is not on the screen, which matters because the process keeps running in
/// the background.
final class StepClock with WidgetsBindingObserver {
  StepClock._();

  static final StepClock instance = StepClock._();

  /// Steps per second at the finest stride.
  static const rate = 24;

  static const _period = Duration(microseconds: 1000000 ~/ rate);

  final _listeners = <VoidCallback, int>{};
  Timer? _timer;
  var _stride = 0;
  var _count = 0;

  /// Calls [listener] at every [every]th step until [remove].
  void add(VoidCallback listener, {int every = 1}) {
    if (_listeners.isEmpty) WidgetsBinding.instance.addObserver(this);
    _listeners[listener] = every;
    _update();
  }

  void remove(VoidCallback listener) {
    if (_listeners.remove(listener) == null) return;
    if (_listeners.isEmpty) WidgetsBinding.instance.removeObserver(this);
    _update();
  }

  @visibleForTesting
  bool get isRunning => _timer != null;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _update();

  void _update() {
    final visible = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    // Wakes only as often as the most demanding listener needs.
    final stride = visible && _listeners.isNotEmpty
        ? _listeners.values.reduce((a, b) => a.gcd(b))
        : 0;
    if (stride == _stride) return;
    _stride = stride;
    _timer?.cancel();
    _timer = stride == 0 ? null : Timer.periodic(_period * stride, _step);
  }

  void _step(Timer _) {
    _count += _stride;
    _count -= _count % _stride;
    for (final MapEntry(key: listener, value: every)
        in _listeners.entries.toList()) {
      if (_count % every == 0 && _listeners.containsKey(listener)) listener();
    }
  }
}
