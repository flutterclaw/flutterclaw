import 'package:fc_runtime/fc_runtime.dart' show EnergyLevel, EnergyReason;
import 'package:flutter/foundation.dart' show immutable;

export 'package:fc_runtime/fc_runtime.dart' show EnergyLevel, EnergyReason;

/// Whether this phone holds back to spare the battery, and why. See
/// `docs/architecture/energy.md`.
@immutable
final class PhoneEnergy {
  const PhoneEnergy([
    this.level = EnergyLevel.balanced,
    this.reason = EnergyReason.usual,
  ]);

  final EnergyLevel level;
  final EnergyReason reason;

  /// The agents do less at the same time, and the screens leave out what only
  /// pleases.
  bool get isSaving => level == EnergyLevel.saver || isPaused;

  /// What nobody has just asked for waits as well.
  bool get isPaused => level == EnergyLevel.paused;

  @override
  bool operator ==(Object other) =>
      other is PhoneEnergy && other.level == level && other.reason == reason;

  @override
  int get hashCode => Object.hash(level, reason);
}
