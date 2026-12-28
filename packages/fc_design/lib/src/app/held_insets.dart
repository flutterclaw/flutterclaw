import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// What the bars of the system covered while something was in front, and the size of
/// the window then. Below a sheet or another page it keeps that room, or it would
/// jump while the other one moves over it and away again.
final class HeldInsets {
  ({EdgeInsets insets, Size window})? _held;
  bool _active = false;

  /// In front again, but the bars are still those of the other page.
  bool _returning = false;

  /// The insets of the window, or for what is not in front the ones it had.
  MediaQueryData of(MediaQueryData media, {required bool active}) {
    if (active && !_active) _returning = _held != null;
    _active = active;
    final held = _held;
    if ((!active || _returning) && held?.window == media.size) {
      final insets = held!.insets;
      return media.copyWith(
        viewPadding: insets,
        padding: insets.copyWith(
          bottom: math.max(0, insets.bottom - media.viewInsets.bottom),
        ),
      );
    }
    if (active) _held = (insets: media.viewPadding, window: media.size);
    return media;
  }

  /// The bars are where they belong. True if the insets are other ones now.
  bool settled() {
    final was = _returning;
    _returning = false;
    return was;
  }

  void forget() => _held = null;
}
