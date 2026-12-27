import 'package:fc_openclaw/fc_openclaw.dart';

import 'phone.dart';
import 'support.dart';

/// Pairs a phone with the shared token and both approvals, uses it, changes
/// what it offers, and removes it.
Future<void> main() => live('pairing with a shared token', (lab, checks) async {
  final owner = OpenClawOperator(await lab.owner());
  final device = await ScriptedPhone.create(lab);
  final id = device.identity.deviceId;

  final waiting = await untilStatus<ConnectionBlocked>(device.connection);
  final problem = waiting.problem;
  checks.that(
    'the phone waits for approval and knows the request',
    problem is PairingRequired && problem.requestId != null,
    problem,
  );
  final pending = (await owner.devices.devices()).pending;
  final request = pending.firstWhere((d) => d.deviceId == id);
  checks.that(
    'the gateway shows the same request',
    problem is PairingRequired && request.requestId == problem.requestId,
    request.displayName,
  );
  await owner.devices.approveDevice(request.requestId!);
  await device.connection.whenReady();
  checks.that('the phone connects by itself after approval', true);

  Future<NodeInfo> node() async =>
      (await owner.devices.nodes()).firstWhere((n) => n.nodeId == id);
  final asks = await node();
  checks.that(
    'its commands need a second approval',
    asks.pendingRequestId != null && asks.commands.isEmpty,
    asks.pendingCommands,
  );
  await owner.devices.approveNode(asks.pendingRequestId!);
  checks.that('commands approved', (await node()).commands.isNotEmpty);

  await checkCommands(owner, device, checks);
  checks.that(
    'an event of the phone is used',
    await device.node.send(const NodeAlive(AliveTrigger.manual)),
  );
  checks.that(
    'statistics are used',
    await device.node.send(
      const NodeHostStats(
        cpuCount: 8,
        memoryTotalBytes: 8000000000,
        memoryFreeBytes: 3000000000,
      ),
    ),
  );

  final epoch = device.connection.epoch;
  device.node.updateDeclaration(permissions: {'camera': true});
  await nextWhere<ConnectionReady>(
    device.connection.statusChanges,
    (s) => s.epoch > epoch,
  );
  checks.that(
    'changed permissions arrive with a new connection',
    device.connection.epoch > epoch,
    'waits for approval again: ${(await node()).pendingRequestId != null}',
  );

  await owner.devices.removeDevice(id);
  final removed = await untilStatus<ConnectionBlocked>(device.connection);
  checks.that(
    'a removed phone knows it',
    removed.problem is DeviceRemoved || removed.problem is PairingRequired,
    removed.problem,
  );
  checks.that(
    'and forgets its token',
    await DeviceTokenStore(device.secrets)
            .read(gatewayId: 'lab', deviceId: id, role: 'node') ==
        null,
  );
  await device.close();
  await owner.close();
  await owner.connection.close();
});
