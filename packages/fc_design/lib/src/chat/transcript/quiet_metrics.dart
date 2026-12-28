import 'package:flutter/widgets.dart';

import '../../material/step_clock.dart';

/// Tells how long the list has become together with what moves next.
///
/// Flutter tells it after each layout, and what listens for assistive technology
/// asks for a picture then. While an answer grows that was a second picture for
/// every few words, in which nothing had changed, for everybody who has turned on
/// a service that reads or controls the screen. Without anything that moves it is
/// told at once.
mixin QuietMetrics on ScrollPosition {
  var _waits = false;

  @override
  void didUpdateScrollMetrics() {
    if (!StepClock.instance.isRunning) return super.didUpdateScrollMetrics();
    _waits = true;
    StepClock.instance.add(_tell, every: 3);
  }

  void _tell() {
    _rest();
    super.didUpdateScrollMetrics();
  }

  void _rest() {
    if (!_waits) return;
    _waits = false;
    StepClock.instance.remove(_tell);
  }

  @override
  void dispose() {
    _rest();
    super.dispose();
  }
}
