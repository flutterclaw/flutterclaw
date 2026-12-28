import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

/// A phone that is lent to one Hermes server. It knows only where it is.
final class LentPhone implements Loans, DeviceCapabilities {
  final List<DeviceOperation> executed = [];
  final StreamController<String> _changes = StreamController.broadcast();
  LentThings? _things;
  String? _machineId;

  /// Lends [things], or takes everything back.
  void lend(LentThings? things) {
    _things = things;
    if (_machineId case final id?) _changes.add(id);
  }

  @override
  HermesLoan? toHermes(String machineId) {
    _machineId = machineId;
    return _things;
  }

  @override
  OpenClawLoan? toOpenClaw(String machineId) => null;

  @override
  Stream<String> get changes => _changes.stream;

  @override
  Future<DeviceData> execute(
    DeviceOperation operation,
    DeviceSharing sharing,
    CancelToken cancel, {
    required Future<void> Function() begin,
  }) async {
    executed.add(operation);
    if (operation is! ReadLocation) {
      throw CapabilityFailed('Not part of this test: ${operation.name}');
    }
    return LocationData(
      latitude: 1.5,
      longitude: 2.5,
      accuracyMetres: 12,
      measuredAt: DateTime.now(),
    );
  }

  /// Lets the agent use [shell] without asking.
  DeviceBridge bridgeTo(DeviceShell shell) => DeviceBridge(
    shell: shell,
    askConsent: (_, _) => throw StateError('Nobody should be asked'),
    facts: const DeviceFacts(
      osVersion: 'Alpine Linux v3.21 on Android 16',
      arch: 'arm64',
      hostname: 'test-phone',
      shell: 'bash',
      isShellAvailable: true,
      home: '/root',
      workingDirectory: '/root',
      hardware: DeviceHardware(cpu: 'Test', cores: 8, memoryGb: 8),
    ),
    settings: const DeviceBridgeSettings(
      deviceId: 'fc-live-phone-2',
      connectionId: 'live',
      agents: {'default': DeviceAccess.allow},
    ),
  );
}

final class LentThings implements HermesLoan {
  LentThings({required DeviceCapabilities data, this.shell})
    : capabilities = data;

  @override
  final Map<String, DeviceSharing> sharing = const {
    'default': DeviceSharing(
      deviceName: 'Test phone',
      grants: {DeviceGrant.readLocation},
    ),
  };

  @override
  final DeviceCapabilities capabilities;

  @override
  final DeviceJournal journal = MemoryDeviceJournal();

  @override
  final DeviceBridge? shell;
}
