import 'package:fc_core/fc_core.dart';

import '../../auth/client_record.dart';

/// A paired device as `device.pair.list` shows it. Tokens are listed without
/// their value, which is not stored either.
JsonMap deviceRow(ClientRecord client, {bool? isConnected}) {
  final device = client.device!;
  final created = client.createdAt.millisecondsSinceEpoch;
  final roles = [...device.roles.keys];
  return withoutNulls({
    'deviceId': device.deviceId,
    'publicKey': device.publicKey,
    'displayName': client.label,
    'platform': device.platform,
    'deviceFamily': device.family,
    'clientId': device.clientId,
    'role': roles.firstOrNull,
    'roles': roles,
    'scopes': device.roles['operator'] ?? const <String>[],
    'approvedVia': 'owner',
    'createdAtMs': created,
    'approvedAtMs': created,
    'lastSeenAtMs': client.lastUsedAt?.millisecondsSinceEpoch,
    'lastSeenReason': client.lastUsedAt == null ? null : 'connect',
    'connected': isConnected,
    'tokens': [
      for (final MapEntry(key: role, value: scopes) in device.roles.entries)
        {
          'role': role,
          'scopes': [...scopes]..sort(),
          'createdAtMs': created,
        },
    ],
  });
}
