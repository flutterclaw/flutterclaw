import 'dart:async';

import 'package:flutter/services.dart';

/// Taps the user can feel, by what they mean. The platform decides how they
/// feel, and the system's own setting for touch feedback applies on top.
abstract final class FcHaptics {
  /// Turned off by the setting of the app. Nothing is played then.
  static bool enabled = true;

  static void _play(Future<void> Function() effect) {
    if (enabled) unawaited(effect());
  }

  /// A message left the composer.
  static void sent() => _play(HapticFeedback.lightImpact);

  /// The user answered an approval or a question.
  static void answered() => _play(HapticFeedback.mediumImpact);

  /// A long task or a routine is done while the app is in front.
  static void finished() => _play(HapticFeedback.successNotification);

  /// Something failed and needs action.
  static void failed() => _play(HapticFeedback.errorNotification);

  /// Another segment, another step of a slider, another detent of a sheet.
  static void selection() => _play(HapticFeedback.selectionClick);

  /// A switch flipped.
  static void toggled() => _play(HapticFeedback.lightImpact);

  /// A gesture reached the point at which letting go does something.
  static void threshold() => _play(HapticFeedback.mediumImpact);

  /// A long press opened something.
  static void lifted() => _play(HapticFeedback.heavyImpact);
}
