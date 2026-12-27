import '../api/host.dart';

/// What the state of the phone means for work, as in
/// `docs/architecture/energy.md`.
extension PhoneState on DeviceStatus {
  bool get _isOnBattery => !(isCharging ?? false);

  /// Battery saver, or below 20 percent: less at a time and no maintenance.
  bool get savesEnergy =>
      isLowPowerMode || ((batteryPercent ?? 100) < 20 && _isOnBattery);

  /// Below 5 percent, or overheating: nothing starts that nobody waits for.
  bool get isExhausted =>
      thermal == ThermalLevel.critical ||
      ((batteryPercent ?? 100) < 5 && _isOnBattery);
}
