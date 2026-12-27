import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// A phone whose answers are scripted.
final class ScriptedPhone {
  ScriptedPhone._(this.connection, this.node, this.identity, this.secrets);

  static Future<ScriptedPhone> create(
    Lab lab, {
    GatewayTarget? target,
    GatewayCredential? credential,
    DeviceIdentity? identity,
  }) async {
    final secrets = MemorySecretStore();
    final device = identity ?? await DeviceIdentity.fromSeed(randomBytes(32));
    final connection = OpenClawConnection(
      target: target ?? GatewayTarget(id: 'lab', addresses: [lab.address]),
      identity: device,
      client: phone('Live phone'),
      profile: handlers.profile(NodePlatform.android),
      tokens: DeviceTokenStore(secrets),
      credential: credential ?? SharedToken(lab.sharedToken),
    );
    final node = OpenClawNode(
      connection,
      platform: NodePlatform.android,
      handlers: handlers,
    );
    connection.start();
    return ScriptedPhone._(connection, node, device, secrets);
  }

  final OpenClawConnection connection;
  final OpenClawNode node;
  final DeviceIdentity identity;
  final MemorySecretStore secrets;

  static int searches = 0;

  static final NodeHandlers handlers = NodeHandlers()
    ..on(
      NodeOperations.deviceInfo,
      (_, _) async => const DeviceInfo(
        deviceName: 'Live phone',
        modelIdentifier: 'Pixel 9',
        systemName: 'Android',
        systemVersion: '16',
        appVersion: '2.0.0',
        appBuild: '1',
        locale: 'en-US',
      ),
    )
    ..on(
      NodeOperations.locationGet,
      (query, _) async => LocationFix(
        latitude: 48.2,
        longitude: 16.37,
        accuracyMeters: query.accuracy == LocationAccuracy.coarse ? 2000 : 12,
        time: DateTime.utc(2026, 12, 27),
        isPrecise: true,
        source: 'gps',
      ),
    )
    ..on(NodeOperations.contactsSearch, (query, _) async {
      searches++;
      return [Contact(identifier: '1', displayName: 'Example ${query.query}')];
    })
    ..on(
      NodeOperations.photosLatest,
      (_, _) => throw NodeCommandException.permission(
        'PHOTOS',
        'grant Photos permission',
        capabilities: ['photos'],
      ),
    )
    ..on(
      NodeOperations.cameraSnap,
      (_, _) async => const CameraPhoto(base64: 'QUJD', width: 1, height: 1),
    );

  Future<void> close() async {
    await node.close();
    await connection.close();
  }
}

/// Exercises the commands of [device] through the gateway.
Future<void> checkCommands(
  OpenClawOperator owner,
  ScriptedPhone device,
  Checks checks,
) async {
  final id = device.identity.deviceId;
  final devices = owner.devices;
  Future<Object?> invoke(String command, [JsonMap? params, String? key]) =>
      devices.invoke(
        nodeId: id,
        command: command,
        params: params,
        idempotencyKey: key,
      );
  Future<GatewayError?> refusal(String command) async {
    try {
      await invoke(command);
      return null;
    } on GatewayRejected catch (error) {
      return error.error;
    }
  }

  final info = asJsonMap(await invoke('device.info'));
  checks.that('device.info', info?['modelIdentifier'] == 'Pixel 9', info);
  final place = asJsonMap(
    await invoke('location.get', {'desiredAccuracy': 'coarse'}),
  );
  checks.that('location.get', place?['accuracyMeters'] == 2000, place);
  final found = asJsonMap(await invoke('contacts.search', {'query': 'Ann'}));
  checks.that('contacts.search', '$found'.contains('Example Ann'), found);

  final before = ScriptedPhone.searches;
  await Future.wait([
    for (var i = 0; i < 3; i++) invoke('contacts.search', {'query': 'B'}, 'k'),
  ]);
  checks.that(
    'one key, one execution',
    ScriptedPhone.searches == before + 1,
    '3 requests',
  );

  final permission = await refusal('photos.latest');
  checks.that(
    'a missing permission',
    permission?.message.contains('PHOTOS_PERMISSION_REQUIRED') ?? false,
    '${permission?.code} ${permission?.message}',
  );
  device.node.isForeground = false;
  final background = await refusal('camera.snap');
  checks.that(
    'the camera in the background',
    '${background?.message} ${background?.details}'.contains(
      'NODE_BACKGROUND_UNAVAILABLE',
    ),
    '${background?.code} ${background?.message}',
  );
  device.node.isForeground = true;
  checks.that(
    'the camera in the foreground',
    asJsonMap(await invoke('camera.snap'))?['base64'] == 'QUJD',
  );
  final unknown = await refusal('sms.send');
  checks.that('a command not offered', unknown != null, unknown?.message);
}
