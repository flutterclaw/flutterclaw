import 'package:fc_core/fc_core.dart';

import '../auth/pairing_desk.dart';
import '../wire/connection.dart';
import '../wire/hub.dart';

/// Who is connected, this phone first. The address of the phone is left out:
/// clients know the one that works for them.
List<JsonMap> presenceRows(OpenClawHub hub) {
  final runtime = hub.context.runtime;
  final phone = runtime.host.status;
  final name = hub.context.deviceName;
  final version = runtime.identity.version;
  return [
    withoutNulls({
      'host': name,
      'version': version,
      'platform': '${phone.platform} ${phone.osVersion}'.trim(),
      'deviceFamily': familyOf(phone.platform),
      'modelIdentifier': phone.model.isEmpty ? null : phone.model,
      'mode': 'gateway',
      'reason': 'self',
      'instanceId': runtime.identity.installId,
      'text': 'Gateway: $name · app $version · mode gateway · reason self',
      'ts': hub.nowMs,
    }),
    for (final connection in hub.connections) presenceRow(connection),
  ];
}

JsonMap presenceRow(OpenClawConnection connection) {
  final client = connection.client;
  final host = client.displayName ?? client.id;
  return withoutNulls({
    'connectionId': connection.id,
    'deviceId': connection.deviceId,
    'instanceId': client.instanceId,
    'host': host,
    'clientId': client.id,
    'version': client.version,
    'platform': client.platform,
    'deviceFamily': client.deviceFamily,
    'modelIdentifier': client.modelIdentifier,
    'mode': client.mode,
    'roles': [connection.connect.role],
    'scopes': connection.scopes.names,
    'onlineSince': connection.connectedAt.millisecondsSinceEpoch,
    'ts': connection.connectedAt.millisecondsSinceEpoch,
    'text': 'Node: $host · mode ${client.mode}',
    'reason': 'connect',
  });
}

/// The word OpenClaw uses for a kind of device.
String? familyOf(String platform) => switch (platform) {
  'android' => 'Android',
  'ios' => 'iPhone',
  'linux' => 'Linux',
  'macos' => 'Mac',
  'windows' => 'Windows',
  _ => null,
};

/// A device that waits, as `device.pair.list` and its event show it.
JsonMap pairingRow(PairingRequest request) => withoutNulls({
  'requestId': request.id,
  'deviceId': request.device.deviceId,
  'publicKey': request.device.publicKey,
  'displayName': request.label,
  'platform': request.device.platform,
  'deviceFamily': request.device.family,
  'clientId': request.device.clientId,
  'clientMode': request.clientMode,
  'role': request.role,
  'roles': [request.role],
  'scopes': request.scopes,
  'silent': false,
  'isRepair': request.isRepair,
  'ts': request.createdAt.millisecondsSinceEpoch,
});
