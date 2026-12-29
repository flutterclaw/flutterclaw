import 'package:fc_openclaw/fc_openclaw.dart';

import '../../consent/borrower.dart';
import '../../phone/phone.dart';
import 'openclaw_desk.dart';
import 'openclaw_permissions.dart';

/// `device.*`.
final class OpenClawDevice {
  const OpenClawDevice(this._desk);

  final OpenClawDesk _desk;

  Phone get _phone => _desk.phone;

  void offer(Offer offer) {
    offer(NodeOperations.deviceInfo, LentAction.readStatus, _info);
    offer(NodeOperations.deviceStatus, LentAction.readStatus, _status);
    if (!_phone.facts.isAndroid) return;
    offer(
      NodeOperations.devicePermissions,
      LentAction.readStatus,
      _permissions,
    );
    offer(NodeOperations.deviceHealth, LentAction.readStatus, _health);
    offer(NodeOperations.deviceApps, LentAction.listApps, _apps);
  }

  Future<DeviceInfo> _info(NoParams _, NodeInvocation invocation) => _desk.pass(
    NodeArea.device,
    invocation,
    LentAction.readStatus,
    (_, _) async {
      final facts = _phone.facts;
      return DeviceInfo(
        deviceName: facts.name,
        modelIdentifier: facts.model,
        systemName: facts.system,
        systemVersion: facts.systemVersion,
        appVersion: facts.appVersion,
        appBuild: facts.appBuild,
        locale: facts.language,
      );
    },
  );

  Future<DeviceStatus> _status(NoParams _, NodeInvocation invocation) => _desk
      .pass(NodeArea.device, invocation, LentAction.readStatus, (_, _) async {
        final now = await _phone.readings();
        final upSince = now.upSince;
        final uptime = upSince == null
            ? Duration.zero
            : _desk.clock.now().difference(upSince);
        return DeviceStatus(
          batteryLevel: now.battery,
          batteryState: _battery(now),
          isLowPowerMode: now.isPowerSaving,
          thermalState: switch (now.heat) {
            Heat.normal => ThermalState.nominal,
            Heat.warm => ThermalState.fair,
            Heat.hot => ThermalState.serious,
            Heat.critical => ThermalState.critical,
          },
          storageTotalBytes: now.storageTotal ?? 0,
          storageFreeBytes: now.storageFree ?? 0,
          isOnline: now.network != PhoneNetwork.none,
          interfaces: switch (now.network) {
            PhoneNetwork.none => const [],
            PhoneNetwork.wifi => const [NetworkInterface.wifi],
            PhoneNetwork.cellular => const [NetworkInterface.cellular],
            PhoneNetwork.wired => const [NetworkInterface.wired],
            PhoneNetwork.other => const [NetworkInterface.other],
          },
          isNetworkExpensive: now.isMetered,
          uptime: uptime.isNegative ? Duration.zero : uptime,
        );
      });

  Future<DevicePermissions> _permissions(
    NoParams _,
    NodeInvocation invocation,
  ) => _desk.pass(
    NodeArea.device,
    invocation,
    LentAction.readStatus,
    (rules, _) async => DevicePermissions(permissionStatuses(_phone, rules)),
  );

  Future<DeviceHealth> _health(NoParams _, NodeInvocation invocation) => _desk
      .pass(NodeArea.device, invocation, LentAction.readStatus, (_, _) async {
        final now = await _phone.readings();
        return DeviceHealth(
          totalRamBytes: now.memoryTotal ?? 0,
          availableRamBytes: now.memoryFree ?? 0,
          lowMemoryThresholdBytes: now.lowMemoryLimit ?? 0,
          isLowMemory: now.isMemoryLow,
          batteryState: _battery(now),
          isDozing: now.isDozing,
          isLowPowerMode: now.isPowerSaving,
        );
      });

  static BatteryState _battery(PhoneReadings now) => now.battery == null
      ? BatteryState.unknown
      : now.isFull
      ? BatteryState.full
      : now.isCharging
      ? BatteryState.charging
      : BatteryState.unplugged;

  Future<InstalledApps> _apps(AppsQuery query, NodeInvocation invocation) =>
      _desk.pass(NodeArea.apps, invocation, LentAction.listApps, (_, _) async {
        final text = query.query?.toLowerCase() ?? '';
        final found = [
          for (final app in await _phone.apps.list(
            isAll: query.includeNonLaunchable,
          ))
            // Nobody elsewhere needs to know which bank somebody has.
            if (!app.isProtected &&
                app.care == null &&
                (query.includeSystem || !app.isSystem) &&
                (app.name.toLowerCase().contains(text) ||
                    app.id.toLowerCase().contains(text)))
              app,
        ];
        return InstalledApps(
          // Those that are switched off are not known, and the answer says so.
          query: AppsQuery(
            query: query.query,
            limit: query.limit,
            includeSystem: query.includeSystem,
            includeNonLaunchable: query.includeNonLaunchable,
          ),
          totalMatched: found.length,
          apps: [
            for (final app in found.take(query.limit))
              (
                label: app.name,
                packageName: app.id,
                isSystem: app.isSystem,
                isEnabled: true,
                isLaunchable: app.hasIcon,
              ),
          ],
        );
      }, detail: query.query);
}
