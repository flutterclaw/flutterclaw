import '../api/energy.dart';
import '../api/host.dart';

/// Where the charge of the battery stands. Remembered between two looks, so
/// that a battery around a limit does not change the level again and again.
enum BatteryBand { fine, low, empty }

/// The one place that decides what the state of the phone means for work. Pure
/// functions: no clock, no timer and nothing remembered.
abstract final class EnergyPolicy {
  /// Below the first number a band begins, from the second one on it is over.
  /// The gauge of a phone can jump by a few percent when the load ends.
  static const int _lowBelow = 20;
  static const int _lowUntil = 25;
  static const int _emptyBelow = 5;
  static const int _emptyUntil = 8;

  /// The band after [before]. Charging ends it at once, and so does a battery
  /// that cannot be read: unknown is never taken for low.
  static BatteryBand bandOf(
    DeviceStatus status, {
    BatteryBand before = BatteryBand.fine,
  }) {
    final percent = status.batteryPercent;
    if (percent == null || (status.isCharging ?? false)) {
      return BatteryBand.fine;
    }
    if (percent < _emptyBelow ||
        before == BatteryBand.empty && percent < _emptyUntil) {
      return BatteryBand.empty;
    }
    if (percent < _lowBelow ||
        before != BatteryBand.fine && percent < _lowUntil) {
      return BatteryBand.low;
    }
    return BatteryBand.fine;
  }

  /// The first line that fits decides.
  ///
  /// Heat has no memory of its own: the system reports it in steps that are
  /// smoothed already.
  static EnergyState stateOf(DeviceStatus status, BatteryBand battery) {
    final (level, reason) = switch (status) {
      DeviceStatus(thermal: ThermalLevel.critical) => (
        EnergyLevel.paused,
        EnergyReason.overheated,
      ),
      _ when battery == BatteryBand.empty => (
        EnergyLevel.paused,
        EnergyReason.emptyBattery,
      ),
      DeviceStatus(thermal: ThermalLevel.serious) => (
        EnergyLevel.saver,
        EnergyReason.warm,
      ),
      DeviceStatus(isLowPowerMode: true) => (
        EnergyLevel.saver,
        EnergyReason.lowPowerMode,
      ),
      _ when battery == BatteryBand.low => (
        EnergyLevel.saver,
        EnergyReason.lowBattery,
      ),
      DeviceStatus(isCharging: true) => (
        EnergyLevel.performance,
        EnergyReason.charging,
      ),
      _ => (EnergyLevel.balanced, EnergyReason.usual),
    };
    return EnergyState(
      level: level,
      reason: reason,
      limits: limitsOf(level, status),
    );
  }

  static EnergyLimits limitsOf(EnergyLevel level, DeviceStatus status) {
    final isSaving = level.index <= EnergyLevel.saver.index;
    return EnergyLimits(
      sessions: isSaving ? 2 : 3,
      parallelTools: switch (level) {
        EnergyLevel.paused => 1,
        EnergyLevel.saver => 2,
        _ => 3,
      },
      runsUnattended: level != EnergyLevel.paused,
      runsMaintenance: !isSaving,
      prefetches:
          level == EnergyLevel.performance &&
          status.isOnline &&
          !status.isMetered,
      longestRetry: switch (level) {
        _ when status.isForeground =>
          isSaving ? const Duration(minutes: 1) : const Duration(seconds: 15),
        EnergyLevel.performance => const Duration(minutes: 1),
        EnergyLevel.balanced => const Duration(minutes: 5),
        _ => const Duration(minutes: 15),
      },
      textInterval: isSaving
          ? const Duration(milliseconds: 100)
          : const Duration(milliseconds: 60),
    );
  }
}
