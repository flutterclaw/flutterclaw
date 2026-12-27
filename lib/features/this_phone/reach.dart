import 'package:flutter/foundation.dart';

import '../../local/this_phone.dart';

/// Under which addresses others find this phone, out of what the gateway
/// reports.
@immutable
final class Reach {
  const Reach(this.status);

  final GatewayStatus status;

  /// Whether machines in the same network may connect at all.
  bool get isOpen => status.reach == GatewayReach.network;

  /// Allowed, but there is no network where somebody could be.
  bool get isAlone => isOpen && status.networks.isEmpty;

  /// Best first.
  List<LocalAddress> get networks => status.networks;

  /// All addresses under which [use] answers, best first.
  List<(LocalAddress, String)> addressesOf(GatewayPort use) => [
    for (final network in networks)
      if (addressFor(use, on: network) case final address?) (network, address),
  ];

  PortStatus? portOf(GatewayPort use) {
    for (final port in status.ports) {
      if (port.use == use) return port;
    }
    return null;
  }

  /// `http://192.168.1.34:9120`. Null while nobody would answer there.
  ///
  /// An IPv6 address gets its brackets.
  String? addressFor(GatewayPort use, {LocalAddress? on, String path = ''}) {
    final network = on ?? networks.firstOrNull;
    final port = portOf(use);
    if (!isOpen ||
        network == null ||
        port == null ||
        !port.addresses.contains(network.address.address)) {
      return null;
    }
    final uri = Uri(
      scheme: 'http',
      host: network.address.address,
      port: port.port,
      path: path,
    );
    return '$uri';
  }

  /// Ports that do not work.
  List<PortStatus> get problems => [
    for (final port in status.ports)
      if (port.problem != null) port,
  ];

  /// A port for [broken] that nothing of this app uses.
  int freePortFor(PortStatus broken) {
    final taken = {for (final port in status.ports) port.port};
    var next = broken.port + 1;
    while (taken.contains(next)) {
      next++;
    }
    return next < 65536 ? next : 9120;
  }
}

/// Where the settings keep the port for [use].
String settingOf(GatewayPort use) => switch (use) {
  GatewayPort.hermes => 'gateway.port',
  GatewayPort.openClaw => 'gateway.openclaw_port',
  GatewayPort.apiServer => 'gateway.peer_api_port',
};

/// Those who are connected, then those who were here last.
List<ClientRecord> sortClients(List<ClientRecord> clients, Set<String> online) {
  final never = DateTime.fromMillisecondsSinceEpoch(0);
  return [...clients]..sort((a, b) {
    final isOnline = online.contains(a.id);
    if (isOnline != online.contains(b.id)) return isOnline ? -1 : 1;
    final byUse = (b.lastUsedAt ?? never).compareTo(a.lastUsedAt ?? never);
    return byUse != 0 ? byUse : b.createdAt.compareTo(a.createdAt);
  });
}

/// A name for this phone that `hermes peer add` accepts: small letters, digits,
/// `-` and `_`, 64 at most.
String peerNameOf(String deviceName) {
  final plain = deviceName
      .toLowerCase()
      .replaceAll(RegExp("['’]"), '')
      .replaceAll(RegExp('[^a-z0-9_]+'), '-')
      .replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
  if (plain.isEmpty) return 'phone';
  return plain.length <= 64 ? plain : plain.substring(0, 64);
}

/// The line for a terminal in which the TUI of Hermes uses this phone.
String terminalCommand(String address, String key, {required bool isWindows}) {
  final http = Uri.parse(address);
  final target = http.replace(
    scheme: http.scheme == 'https' ? 'wss' : 'ws',
    path: '/api/ws',
    queryParameters: {'token': key},
  );
  return isWindows
      ? "\$env:HERMES_TUI_GATEWAY_URL='$target'; hermes --tui"
      : "HERMES_TUI_GATEWAY_URL='$target' hermes --tui";
}
