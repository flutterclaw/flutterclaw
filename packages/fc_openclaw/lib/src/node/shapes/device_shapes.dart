import 'package:fc_core/fc_core.dart';

import '../node_operation.dart';

/// Result of `device.info`.
final class DeviceInfo {
  const DeviceInfo({
    required this.deviceName,
    required this.modelIdentifier,
    required this.systemName,
    required this.systemVersion,
    required this.appVersion,
    required this.appBuild,
    required this.locale,
  });

  final String deviceName;
  final String modelIdentifier;
  final String systemName;
  final String systemVersion;
  final String appVersion;
  final String appBuild;
  final String locale;

  JsonMap toJson() => {
    'deviceName': deviceName,
    'modelIdentifier': modelIdentifier,
    'systemName': systemName,
    'systemVersion': systemVersion,
    'appVersion': appVersion,
    'appBuild': appBuild,
    'locale': locale,
  };
}

enum BatteryState { unknown, unplugged, charging, full }

enum ThermalState { nominal, fair, serious, critical }

enum NetworkInterface { wifi, cellular, wired, other }

/// Result of `device.status`.
final class DeviceStatus {
  const DeviceStatus({
    required this.batteryState,
    required this.isLowPowerMode,
    required this.thermalState,
    required this.storageTotalBytes,
    required this.storageFreeBytes,
    required this.isOnline,
    required this.interfaces,
    required this.uptime,
    this.batteryLevel,
    this.isNetworkExpensive = false,
    this.isNetworkConstrained = false,
  });

  /// From 0 to 1.
  final double? batteryLevel;
  final BatteryState batteryState;
  final bool isLowPowerMode;
  final ThermalState thermalState;
  final int storageTotalBytes;
  final int storageFreeBytes;
  final bool isOnline;
  final List<NetworkInterface> interfaces;
  final bool isNetworkExpensive;
  final bool isNetworkConstrained;
  final Duration uptime;

  JsonMap toJson() {
    final level = batteryLevel?.clamp(0.0, 1.0);
    return {
      'battery': {
        'level': ?level,
        if (level != null) 'levelPercent': (level * 100).round(),
        'state': batteryState.name,
        'lowPowerModeEnabled': isLowPowerMode,
      },
      'thermal': {'state': thermalState.name},
      'storage': {
        'totalBytes': storageTotalBytes,
        'freeBytes': storageFreeBytes,
        'usedBytes': storageTotalBytes - storageFreeBytes,
      },
      'network': {
        'status': isOnline ? 'satisfied' : 'unsatisfied',
        'isExpensive': isNetworkExpensive,
        'isConstrained': isNetworkConstrained,
        'interfaces': [for (final i in interfaces) i.name],
      },
      'uptimeSeconds': uptime.inMilliseconds / 1000,
    };
  }
}

/// Whether a permission is granted and whether the system would still ask.
typedef PermissionStatus = ({bool isGranted, bool canAsk});

/// Result of `device.permissions`: every permission by its protocol name, such
/// as `camera`, `location` or `notificationListener`.
final class DevicePermissions {
  const DevicePermissions(this.permissions, {this.smsSend, this.smsRead});

  final Map<String, PermissionStatus> permissions;

  /// The two halves of `sms`; leave both null without telephony.
  final PermissionStatus? smsSend;
  final PermissionStatus? smsRead;

  JsonMap toJson() => {
    'permissions': {
      for (final e in permissions.entries) e.key: _status(e.value),
      if (smsSend case final send?)
        if (smsRead case final read?)
          'sms': {
            ..._status((
              isGranted: send.isGranted || read.isGranted,
              canAsk: send.canAsk || read.canAsk,
            )),
            'capabilities': {'send': _status(send), 'read': _status(read)},
          },
    },
  };

  static JsonMap _status(PermissionStatus status) => {
    'status': status.isGranted ? 'granted' : 'denied',
    'promptable': status.canAsk,
  };
}

/// Result of `device.health`.
final class DeviceHealth {
  const DeviceHealth({
    required this.totalRamBytes,
    required this.availableRamBytes,
    required this.lowMemoryThresholdBytes,
    required this.isLowMemory,
    required this.batteryState,
    required this.isDozing,
    required this.isLowPowerMode,
    this.chargingType = 'none',
    this.batteryTemperatureC,
    this.batteryCurrentMa,
    this.securityPatchLevel,
  });

  final int totalRamBytes;
  final int availableRamBytes;
  final int lowMemoryThresholdBytes;
  final bool isLowMemory;
  final BatteryState batteryState;

  /// `ac`, `usb`, `wireless`, `dock` or `none`.
  final String chargingType;
  final double? batteryTemperatureC;
  final double? batteryCurrentMa;
  final bool isDozing;
  final bool isLowPowerMode;

  /// ISO date.
  final String? securityPatchLevel;

  String get _pressure {
    if (totalRamBytes <= 0) return 'unknown';
    return switch (availableRamBytes / totalRamBytes) {
      <= 0.05 => 'critical',
      <= 0.15 => 'high',
      <= 0.30 => 'moderate',
      _ => 'normal',
    };
  }

  JsonMap toJson() => {
    'memory': {
      'pressure': _pressure,
      'totalRamBytes': totalRamBytes,
      'availableRamBytes': availableRamBytes,
      'usedRamBytes': totalRamBytes - availableRamBytes,
      'thresholdBytes': lowMemoryThresholdBytes,
      'lowMemory': isLowMemory,
    },
    'battery': {
      'state': batteryState.name,
      'chargingType': chargingType,
      'temperatureC': ?batteryTemperatureC,
      'currentMa': ?batteryCurrentMa,
    },
    'power': {
      'dozeModeEnabled': isDozing,
      'lowPowerModeEnabled': isLowPowerMode,
    },
    'system': {'securityPatchLevel': ?securityPatchLevel},
  };
}

/// Parameters of `device.apps`.
final class AppsQuery {
  const AppsQuery({
    this.query,
    this.limit = 100,
    this.includeSystem = false,
    this.includeDisabled = false,
    this.includeNonLaunchable = false,
  });

  factory AppsQuery.fromJson(JsonMap json) => AppsQuery(
    query: json.text('query')?.trim(),
    limit: clampedInt(json, 'limit', orElse: 100, min: 1, max: 200),
    includeSystem: json.flag('includeSystem'),
    includeDisabled: json.flag('includeDisabled'),
    includeNonLaunchable: json.flag('includeNonLaunchable'),
  );

  final String? query;
  final int limit;
  final bool includeSystem;
  final bool includeDisabled;
  final bool includeNonLaunchable;
}

typedef InstalledApp = ({
  String label,
  String packageName,
  bool isSystem,
  bool isEnabled,
  bool isLaunchable,
});

/// Result of `device.apps`.
final class InstalledApps {
  const InstalledApps({
    required this.query,
    required this.apps,
    required this.totalMatched,
  });

  final AppsQuery query;

  /// At most `query.limit`.
  final List<InstalledApp> apps;
  final int totalMatched;

  JsonMap toJson() => {
    'count': apps.length,
    'totalMatched': totalMatched,
    'truncated': totalMatched > apps.length,
    'visibility': query.includeNonLaunchable ? 'android-visible' : 'launcher',
    'includeSystem': query.includeSystem,
    'includeDisabled': query.includeDisabled,
    'apps': [
      for (final app in apps)
        {
          'label': app.label,
          'packageName': app.packageName,
          'system': app.isSystem,
          'enabled': app.isEnabled,
          'launchable': app.isLaunchable,
        },
    ],
  };
}
