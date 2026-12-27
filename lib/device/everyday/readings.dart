import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';

import '../permissions/guard.dart';

final _log = Logger('phone.readings');

/// How the phone is doing now. Agents read it, and those can be models on the
/// servers of somebody.
Future<PhoneReadings> readPhone(
  NativeSystem system, {
  required bool isAndroid,
  required DateTime Function() now,
}) => guard('read its status', () async {
  final (status, resources) = await (system.status(), _resources(system)).wait;
  final percent = status.batteryPercent;
  final isCharging = status.isCharging ?? false;
  return PhoneReadings(
    network: !status.isOnline
        ? PhoneNetwork.none
        : switch (status.transport) {
            NativeTransport.none => PhoneNetwork.none,
            NativeTransport.wifi => PhoneNetwork.wifi,
            NativeTransport.cellular => PhoneNetwork.cellular,
            NativeTransport.ethernet => PhoneNetwork.wired,
            NativeTransport.other => PhoneNetwork.other,
          },
    battery: percent == null ? null : percent.clamp(0, 100) / 100,
    isCharging: isCharging,
    isFull: isCharging && percent != null && percent >= 100,
    isPowerSaving: status.isLowPowerMode,
    isMetered: status.isMetered,
    heat: switch (status.thermal) {
      NativeThermal.nominal => Heat.normal,
      NativeThermal.fair => Heat.warm,
      NativeThermal.serious => Heat.hot,
      NativeThermal.critical => Heat.critical,
    },
    memoryTotal: _known(resources?.totalMemory),
    memoryFree: _known(resources?.availableMemory),
    isMemoryLow: resources?.isMemoryLow ?? false,
    lowMemoryLimit: resources?.lowMemoryLimit,
    isDozing: resources?.isDozing ?? false,
    // Apple allows apps to show the user the space on the disk, but not to send
    // it away.
    storageTotal: isAndroid ? _known(resources?.totalStorage) : null,
    storageFree: isAndroid ? _known(resources?.freeStorage) : null,
    // On iOS it is the time since the app was started.
    upSince: isAndroid && resources != null
        ? now().subtract(Duration(seconds: resources.uptimeSeconds))
        : null,
  );
});

int? _known(int? bytes) => bytes == null || bytes <= 0 ? null : bytes;

/// Null when it cannot be read. The rest is worth having all the same.
Future<NativeResources?> _resources(NativeSystem system) async {
  try {
    return await system.resources();
  } on NativeException catch (error) {
    _log.warning('resources: ${error.code.name}');
    return null;
  }
}
