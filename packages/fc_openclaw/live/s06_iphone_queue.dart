import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// An iPhone in the background: the gateway keeps the command until the app is
/// on screen again.
Future<void> main() => live('queue of an iPhone', (lab, checks) async {
  final owner = OpenClawOperator(await lab.owner());
  final created = await owner.devices.createSetupCode(
    publicUrl: '${lab.address}',
    withQr: false,
  );
  final code = SetupCode.parse(created.code, clock: const SystemClock());
  final recorded = <NodeInvocation>[];
  final handlers = NodeHandlers()
    ..on(NodeOperations.screenRecord, (request, invocation) async {
      recorded.add(invocation);
      return ScreenVideo(
        base64: 'QUJD',
        duration: request.duration,
        framesPerSecond: request.framesPerSecond,
        hasAudio: false,
      );
    });
  final connection = OpenClawConnection(
    target: GatewayTarget.fromSetupCode(code, id: 'lab'),
    identity: await DeviceIdentity.fromSeed(randomBytes(32)),
    client: ClientIdentity.ios(
      appVersion: '2.0.0',
      deviceName: 'Live iPhone',
      osVersion: '26.1',
      modelIdentifier: 'iPhone17,1',
    ),
    profile: handlers.profile(NodePlatform.ios),
    tokens: DeviceTokenStore(MemorySecretStore()),
    credential: BootstrapToken(code.bootstrapToken),
  );
  final node = OpenClawNode(
    connection,
    platform: NodePlatform.ios,
    handlers: handlers,
    isForeground: false,
  );
  connection.start();
  await connection.whenReady();
  checks.that('the iPhone is paired', true, connection.client.platform);
  final id = connection.identity.deviceId;

  GatewayError? refusal;
  try {
    await owner.devices.invoke(
      nodeId: id,
      command: 'screen.record',
      params: {'durationMs': 1500},
    );
  } on GatewayRejected catch (error) {
    refusal = error.error;
  }
  checks.that(
    'the command is queued',
    refusal?.detailCode == 'QUEUED_UNTIL_FOREGROUND',
    refusal?.message,
  );
  checks.that('and has not run', recorded.isEmpty);

  node.isForeground = true;
  await Future<void>.delayed(const Duration(seconds: 1));
  checks.that(
    'it runs once the app is on screen',
    recorded.length == 1 && recorded.single.isDelayed,
    recorded.map((r) => r.params),
  );
  node
    ..isForeground = false
    ..isForeground = true;
  await Future<void>.delayed(const Duration(seconds: 1));
  checks.that('and only once', recorded.length == 1);

  await owner.devices.removeDevice(id);
  final removed = await untilStatus<ConnectionBlocked>(connection);
  checks.that('removed', removed.problem is DeviceRemoved, removed.problem);
  await node.close();
  await connection.close();
  await owner.close();
  await owner.connection.close();
});
