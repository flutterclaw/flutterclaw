import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// Epoch milliseconds at [key] as UTC, or null.
DateTime? readMs(JsonMap json, String key) {
  final ms = json.integer(key);
  return ms == null || ms.abs() > 8640000000000000
      ? null
      : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}

/// A connected client, device or the gateway itself.
@immutable
final class PresenceEntry {
  const PresenceEntry({
    this.host,
    this.deviceId,
    this.instanceId,
    this.platform,
    this.mode,
    this.version,
    this.roles = const [],
    this.at,
  });

  factory PresenceEntry.fromJson(JsonMap json) => PresenceEntry(
    host: json.text('host'),
    deviceId: json.text('deviceId'),
    instanceId: json.text('instanceId'),
    platform: json.text('platform'),
    mode: json.text('mode'),
    version: json.text('version'),
    roles: json.strings('roles'),
    at: readMs(json, 'ts'),
  );

  final String? host;
  final String? deviceId;
  final String? instanceId;
  final String? platform;

  /// `gateway`, `ui`, `node`, `cli` and others.
  final String? mode;
  final String? version;
  final List<String> roles;
  final DateTime? at;
}

/// The gateway's own report on its state.
@immutable
final class GatewayHealth {
  const GatewayHealth({required this.ok, this.isOverloaded = false, this.at});

  factory GatewayHealth.fromJson(JsonMap json) => GatewayHealth(
    ok: json.flag('ok', orElse: true),
    isOverloaded: json.object('eventLoop')?.flag('degraded') ?? false,
    at: readMs(json, 'ts'),
  );

  final bool ok;

  /// Whether the gateway reports that it is too busy to answer quickly.
  final bool isOverloaded;
  final DateTime? at;
}

/// The gateway is about to stop.
@immutable
final class GatewayShutdown {
  const GatewayShutdown({this.reason, this.restartExpected});

  factory GatewayShutdown.fromJson(JsonMap json) {
    final ms = json.integer('restartExpectedMs');
    return GatewayShutdown(
      reason: json.text('reason'),
      restartExpected: ms == null || ms < 0 ? null : Duration(milliseconds: ms),
    );
  }

  final String? reason;

  /// How long the restart should take; null if it does not come back by
  /// itself.
  final Duration? restartExpected;
}
