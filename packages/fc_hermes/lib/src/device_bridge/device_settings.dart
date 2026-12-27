import 'package:fc_core/fc_core.dart';

import '../wire/server_info.dart';

/// Whether an agent may run commands on this phone.
enum DeviceAccess {
  off,

  /// The user decides about every action, or once for a chat.
  ask,
  allow,
}

/// What the user has decided for the agents of one server.
final class DeviceBridgeSettings {
  const DeviceBridgeSettings({
    required this.deviceId,
    this.connectionId = '',
    this.otherAgents = DeviceAccess.off,
    this.agents = const {},
  });

  /// Random and permanent for this installation, 8 to 64 letters, digits, `_`
  /// or `-`. Agents lose their grants when it changes.
  final String deviceId;

  /// How this app calls the server, so that switching off one of several
  /// connections to it leaves the others alone.
  final String connectionId;

  /// For agents that are not in [agents].
  final DeviceAccess otherAgents;

  /// By profile.
  final Map<String, DeviceAccess> agents;

  bool get isOff =>
      otherAgents == DeviceAccess.off &&
      agents.values.every((access) => access == DeviceAccess.off);

  /// Older servers do not say which agent asks. Then the strictest decision
  /// holds for all.
  DeviceAccess accessOf(String? profile) => profile == null
      ? agents.values.fold(
          otherAgents,
          (strictest, access) =>
              access.index < strictest.index ? access : strictest,
        )
      : agents[profile] ?? otherAgents;

  /// The agents that had access with [before] and have none now. Null stands
  /// for all agents.
  Iterable<String?> switchedOffSince(DeviceBridgeSettings before) {
    if (isOff) return before.isOff ? const [] : const [null];
    return {...before.agents.keys, ...agents.keys}.where(
      (profile) =>
          accessOf(profile) == DeviceAccess.off &&
          before.accessOf(profile) != DeviceAccess.off,
    );
  }

  List<String> _profilesThatAre({required bool isOff}) => [
    for (final MapEntry(:key, :value) in agents.entries)
      if ((value == DeviceAccess.off) == isOff) key,
  ];
}

/// How the shell of this phone looks to an agent.
///
/// Keep the values constant while the app runs: a change makes the server
/// build the agent anew, which costs money.
final class DeviceFacts {
  const DeviceFacts({
    required this.osVersion,
    required this.arch,
    required this.hostname,
    required this.shell,
    required this.isShellAvailable,
    this.username = 'root',
    this.home = '/root',
    this.workingDirectory = '/root',
    this.temporaryDirectory = '/tmp',
    this.appVersion = '',
    this.hardware,
  });

  /// For example `Alpine Linux v3.21 on Android 16`.
  final String osVersion;

  /// `arm64`, `x64` or `riscv64`.
  final String arch;
  final String hostname;

  /// Shown to the agent word for word, and thus the place to mention what is
  /// special here.
  final String shell;

  /// False while there is nothing to run commands with yet.
  final bool isShellAvailable;
  final String username;
  final String home;
  final String workingDirectory;
  final String temporaryDirectory;
  final String appVersion;
  final DeviceHardware? hardware;
}

final class DeviceHardware {
  const DeviceHardware({
    required this.cpu,
    required this.cores,
    required this.memoryGb,
  });

  final String cpu;
  final int cores;
  final int memoryGb;
}

/// The announcement of this phone in the form a server understands, or null if
/// it cannot be made without giving agents more than the user allowed.
JsonMap? describeDevice(
  DeviceFacts facts,
  DeviceBridgeSettings settings,
  HermesServerFeatures features,
) {
  if (!features.deviceBridge) return null;
  final connectionId = features.deviceConnections && settings.connectionId != ''
      ? settings.connectionId
      : null;
  if (settings.isOff) {
    return {
      'device_id': settings.deviceId,
      'mode': 'off',
      'connection_id': ?connectionId,
    };
  }
  final isAllowlist = settings.otherAgents == DeviceAccess.off;
  if (isAllowlist && !features.deviceAllowlist) return null;
  final offProfiles = settings._profilesThatAre(isOff: true);
  if (!isAllowlist && offProfiles.isNotEmpty && !features.deviceProfiles) {
    return null;
  }
  return {
    'device_id': settings.deviceId,
    // Who asks whom is decided here, not on the server.
    'mode': 'always',
    // There is no name for phones, and the shell really is Linux.
    'os': 'linux',
    'os_version': _short(facts.osVersion),
    'arch': _short(facts.arch, 32),
    'hostname': _short(facts.hostname),
    'username': _short(facts.username),
    'home': _short(facts.home),
    'shell': _short(facts.shell),
    'shell_available': facts.isShellAvailable,
    'cwd': _short(facts.workingDirectory),
    'temp_dir': _short(facts.temporaryDirectory),
    'app_version': _short(facts.appVersion, 64),
    if (facts.hardware case final hardware? when features.deviceHardware)
      'hardware': {
        'cpu': _short(hardware.cpu),
        'cores': hardware.cores,
        'memory_gb': hardware.memoryGb,
      },
    if (isAllowlist)
      'on_profiles': settings._profilesThatAre(isOff: false)
    else if (offProfiles.isNotEmpty)
      'off_profiles': offProfiles,
    'connection_id': ?connectionId,
  };
}

String _short(String text, [int limit = 512]) =>
    text.length <= limit ? text : text.substring(0, limit);
