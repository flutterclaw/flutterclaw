import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'phone.dart';
import 'support.dart';

/// Pairs a phone with a setup code: no approval, and a token for the operator
/// role in the same step.
Future<void> main() => live('pairing with a setup code', (lab, checks) async {
  final owner = OpenClawOperator(await lab.owner());
  final created = await owner.devices.createSetupCode(
    publicUrl: '${lab.address}',
    withQr: false,
  );
  final code = SetupCode.parse(created.code, clock: const SystemClock());
  checks.that('the code is readable', code.addresses.isNotEmpty, code);
  checks.that(
    'and encodes to the same content',
    SetupCode.parse(code.toQrPayload(), clock: const SystemClock()).encode() ==
        code.encode(),
  );

  final device = await ScriptedPhone.create(
    lab,
    target: GatewayTarget.fromSetupCode(code, id: 'lab'),
    credential: BootstrapToken(code.bootstrapToken),
  );
  await device.connection.whenReady();
  checks.that(
    'the phone connects without approval',
    true,
    device.connection.hello?.auth.role,
  );
  final nodes = await owner.devices.nodes();
  final node = nodes.firstWhere((n) => n.nodeId == device.identity.deviceId);
  checks.that('its commands are usable', node.commands.isNotEmpty);
  await checkCommands(owner, device, checks);
  await _checkAgent(owner, device, checks);

  // The same phone signs in as an operator with the token it was given.
  final second = OpenClawConnection(
    target: GatewayTarget(id: 'lab', addresses: [lab.address]),
    identity: device.identity,
    client: phone('Live phone'),
    profile: const OperatorProfile(),
    tokens: DeviceTokenStore(device.secrets),
  )..start();
  await second.whenReady();
  checks.that(
    'the operator role works with the token from the code',
    second.hello!.auth.role == 'operator',
    second.hello!.auth.scopes,
  );
  final chats = await SessionApi(second).list(limit: 1);
  checks.that('and reads chats', chats.total >= 0, '${chats.total} chats');

  await device.connection.close();
  final again = await ScriptedPhone.create(
    lab,
    target: GatewayTarget.fromSetupCode(code, id: 'lab'),
    credential: BootstrapToken(code.bootstrapToken),
  );
  final refused = await untilStatus<ConnectionBlocked>(again.connection);
  checks.that(
    'a used code does not pair a second phone',
    refused.problem is CredentialRejected || refused.problem is PairingRequired,
    refused.problem,
  );
  await again.close();
  await device.close();
  await owner.devices.removeDevice(device.identity.deviceId);
  final removed = await untilStatus<ConnectionBlocked>(second);
  checks.that('removal ends the operator role too', true, removed.problem);
  await second.close();
  await owner.close();
  await owner.connection.close();
});

/// Lets the scripted model use the phone in the middle of an answer.
Future<void> _checkAgent(
  OpenClawOperator owner,
  ScriptedPhone device,
  Checks checks,
) async {
  final key = await owner.sessions.create(label: 'Agent ${newUuid()}');
  final chat = owner.sessions.open(key);
  await nextWhere<ChatLoaded>(chat.updates, (_) => true);
  final before = ScriptedPhone.searches;
  final call = jsonEncode({
    'action': 'invoke',
    'node': device.identity.deviceId,
    'invokeCommand': 'contacts.search',
    'invokeParamsJson': '{"query":"Ann"}',
  });
  final ended = nextWhere<ChatRunEnded>(chat.updates, (_) => true);
  await chat.send('[[json:nodes $call]]');
  final run = (await ended).run;
  checks
    ..that('the agent uses the phone', ScriptedPhone.searches == before + 1)
    ..that('and gets the answer', run.text.contains('Example Ann'), run.text);
  await chat.close();
  await owner.sessions.delete(key);
}
