import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../foundation/motion.dart';
import '../../material/motion.dart';
import '../haptics.dart';

/// How much of a sheet can be seen, in logical pixels, and where it may rest.
///
/// The header and the list inside of the sheet both move it, so it knows nothing
/// about either.
class SheetExtent {
  SheetExtent({
    required TickerProvider vsync,
    required this.onClose,
    required this.stretches,
  }) : height = SpringValue(vsync: vsync, initial: 0, visibleDelta: 0.3);

  final SpringValue height;

  /// The user pulled it down so far that it should go.
  final VoidCallback onClose;

  /// Gives way a little when it is pulled beyond its greatest height, as on iOS.
  final bool stretches;

  /// The spring after a drag, softer than the one that opens the sheet.
  static const _settles = SpringDescription(
    mass: 1,
    stiffness: 166,
    damping: 21.8,
  );

  /// Where it rests, from low to high.
  List<double> _stops = const [];

  /// The stop it is at or on its way to.
  var _stop = 0;
  var _held = false;
  var _closing = false;
  FcMotion motion = const FcMotion.ios();

  bool get isPlaced => _stops.isNotEmpty;
  double get min => _stops.isEmpty ? 0 : _stops.first;
  double get max => _stops.isEmpty ? 0 : _stops.last;
  bool get isResizable => _stops.length > 1;
  bool get isAtMax => _stop == _stops.length - 1;

  /// 0 at the lowest stop, 1 at full height.
  double get openness => max <= min
      ? 0
      : ((height.value - min) / (max - min)).clamp(0.0, 1.0).toDouble();

  /// New stops, for example because the keyboard has come. [initial] is the one
  /// to open with.
  void place(List<double> stops, {required int initial}) {
    if (_closing) return;
    final first = _stops.isEmpty;
    final same =
        !first &&
        stops.length == _stops.length &&
        [for (var i = 0; i < stops.length; i++) (stops[i] - _stops[i]).abs()]
            .every((change) => change < 0.5);
    if (same) return;
    _stops = stops;
    if (first) _stop = initial;
    _stop = math.min(_stop, stops.length - 1);
    if (!_held) _go(first ? motion.spring(FcMove.regular) : null);
  }

  void _go(SpringDescription? spring, {double? velocity}) => height.animateTo(
    _stops[_stop],
    spring ?? motion.spring(FcMove.regular),
    velocity: velocity,
    jump: motion.reduced,
  );

  /// A finger is on the sheet.
  void hold() {
    if (_closing || _held || !isPlaced) return;
    _held = true;
    if (height.value != height.target) height.jumpTo(height.value);
  }

  bool get isHeld => _held;

  /// Moves with the finger; positive makes it higher.
  void dragBy(double delta) {
    if (_closing || !isPlaced) return;
    final next = height.value + delta;
    if (next <= max) {
      height.jumpTo(math.max(0, next));
    } else if (stretches) {
      final over = math.max(0, height.value - max);
      height.jumpTo(
        math.max(max, height.value) + delta * 0.3 / (1 + over / 20),
      );
    } else {
      height.jumpTo(max);
    }
  }

  /// The finger is gone, with [velocity] in pixels per second; positive is up.
  void release(double velocity) {
    if (_closing || !_held) return;
    _held = false;
    // Where a scroll with this velocity would come to rest.
    final goal = height.value + velocity * 0.2;
    final flungDown = velocity < -700 && height.value <= min + 1;
    if (flungDown || goal < min / 2) {
      onClose();
      return;
    }
    var nearest = 0;
    for (var i = 1; i < _stops.length; i++) {
      if ((_stops[i] - goal).abs() < (_stops[nearest] - goal).abs()) {
        nearest = i;
      }
    }
    moveTo(nearest, velocity: velocity);
  }

  void moveTo(int stop, {double? velocity}) {
    if (_closing || !isPlaced) return;
    if (stop != _stop) FcHaptics.selection();
    _stop = stop;
    _go(velocity == null ? null : _settles, velocity: velocity);
  }

  /// Between the stops, for those who cannot drag.
  void toggle() => moveTo(isAtMax ? 0 : _stops.length - 1);

  /// It should have gone, but somebody wants the user to stay.
  void stay() => moveTo(0);

  void close() {
    _closing = true;
    height.animateTo(0, motion.spring(FcMove.regular), jump: motion.reduced);
  }

  void dispose() => height.dispose();
}
