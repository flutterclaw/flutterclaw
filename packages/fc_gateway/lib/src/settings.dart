import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

/// Who can reach the gateway.
enum GatewayReach {
  /// Nobody. The app itself does not need the network.
  off,

  /// Programs on this phone.
  loopback,

  /// Machines on the same Wi-Fi network or VPN.
  network,
}

/// The `gateway` section of the configuration.
@immutable
final class GatewaySettings {
  const GatewaySettings({
    this.reach = GatewayReach.loopback,
    this.port = 9120,
    this.openClawPort = 18789,
    this.apiServerPort,
    this.allowedHosts = const [],
    this.allowedOrigins = const [],
  });

  factory GatewaySettings.of(ConfigService config) {
    int port(String name, int fallback) =>
        switch (config.value('gateway.$name')) {
          final int value when value >= 0 && value < 65536 => value,
          _ => fallback,
        };
    List<String> names(String name) => switch (config.value('gateway.$name')) {
      final List<Object?> values => [
        for (final value in values)
          if (value is String && value.trim().isNotEmpty) value.trim(),
      ],
      _ => const [],
    };
    return GatewaySettings(
      reach: switch ((
        config.value('gateway.enabled'),
        config.value('gateway.lan'),
      )) {
        (false, _) => GatewayReach.off,
        (_, true) => GatewayReach.network,
        _ => GatewayReach.loopback,
      },
      port: port('port', 9120),
      openClawPort: port('openclaw_port', 18789),
      apiServerPort: config.value('gateway.peer_api') == true
          ? port('peer_api_port', 8642)
          : null,
      allowedHosts: names('allowed_hosts'),
      allowedOrigins: names('allowed_origins'),
    );
  }

  final GatewayReach reach;

  /// For clients of Hermes, whose gateway usually has 9120. 0 picks a free one.
  final int port;

  /// For clients of OpenClaw, whose gateway usually has 18789.
  final int openClawPort;

  /// Null while the API server is off, which is the default.
  final int? apiServerPort;

  /// Names, besides addresses, under which the phone is reached, for example
  /// through a tunnel.
  final List<String> allowedHosts;

  /// Web pages from elsewhere that may connect, such as a Control UI on another
  /// machine.
  final List<String> allowedOrigins;

  @override
  bool operator ==(Object other) =>
      other is GatewaySettings &&
      other.reach == reach &&
      other.port == port &&
      other.openClawPort == openClawPort &&
      other.apiServerPort == apiServerPort &&
      _same(other.allowedHosts, allowedHosts) &&
      _same(other.allowedOrigins, allowedOrigins);

  @override
  int get hashCode => Object.hash(
    reach,
    port,
    openClawPort,
    apiServerPort,
    Object.hashAll(allowedHosts),
    Object.hashAll(allowedOrigins),
  );

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
