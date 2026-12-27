import 'package:flutter/gestures.dart';

/// Knows whether the user is using the app right now. iOS gives time for long
/// work only to what the user has just started.
final class LastTouch {
  LastTouch(this._now);

  /// From the tap to the request the agent makes for it.
  static const Duration recent = Duration(seconds: 5);

  final DateTime Function() _now;
  DateTime? _last;

  bool get isRecent => switch (_last) {
    null => false,
    final last => _now().difference(last).abs() < recent,
  };

  void start() =>
      GestureBinding.instance.pointerRouter.addGlobalRoute(_touched);

  void stop() =>
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_touched);

  void _touched(PointerEvent event) {
    if (event is PointerUpEvent) _last = _now();
  }
}
