import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:fc_runtime/fc_runtime.dart' show Principal;
import 'package:test/test.dart';

import '../openclaw_lab.dart';

final String _picture = base64Encode([0xff, 0xd8, 0xff, 0xd9]);

/// The node of `fc_openclaw`, as the phone app runs it, against the gateway.
/// With [tokens] of an earlier visit it comes back without a new code.
Future<(OpenClawNode, OpenClawConnection)> joinPhone(
  Lab lab,
  Wire operator, {
  DeviceTokenStore? tokens,
  SetupCode? code,
}) async {
  var scanned = code;
  if (scanned == null && tokens == null) {
    final setup = await operator.call('device.pair.setupCode', {
      'publicUrl': 'ws://127.0.0.1:${lab.port}',
    });
    scanned = SetupCode.parse(setup['setupCode']! as String);
  }
  final handlers = NodeHandlers()
    ..on(
      NodeOperations.cameraList,
      (_, _) async => const CameraDevices([
        (id: '0', name: 'Back', position: 'back', deviceType: 'wide'),
      ]),
    )
    ..on(
      NodeOperations.cameraSnap,
      (_, _) async => CameraPhoto(base64: _picture, width: 4, height: 3),
    );
  final connection = OpenClawConnection(
    target: GatewayTarget(
      id: 'phone',
      addresses: [GatewayAddress.parse('ws://127.0.0.1:${lab.port}')],
    ),
    identity: await identityOf(7),
    client: ClientIdentity.android(appVersion: '1.0.0', deviceName: 'Pocket'),
    profile: handlers.profile(NodePlatform.android),
    tokens: tokens ?? DeviceTokenStore(MemorySecretStore()),
    credential: scanned == null ? null : BootstrapToken(scanned.bootstrapToken),
  );
  final node = OpenClawNode(
    connection,
    platform: NodePlatform.android,
    handlers: handlers,
  );
  addTearDown(node.close);
  addTearDown(connection.close);
  final ready = connection.statusChanges
      .firstWhere((status) => status is ConnectionReady)
      .timeout(const Duration(seconds: 5));
  connection.start();
  await ready;
  return (node, connection);
}

void main() {
  test('a phone that scanned a setup code offers its commands', () async {
    final lab = await Lab.open();
    final operator = await lab.operator();
    final (_, connection) = await joinPhone(lab, operator);
    final nodeId = connection.identity.deviceId;

    await operator.event('node.pair.resolved');
    final listed = await operator.call('node.list');
    final node = (listed['nodes']! as List<Object?>).single! as JsonMap;
    expect(node['nodeId'], nodeId);
    expect(node['connected'], isTrue);
    expect(node['approvalState'], 'approved');
    expect(node['commands'], contains('camera.list'));

    final answer = await operator.call('node.invoke', {
      'nodeId': nodeId,
      'command': 'camera.list',
      'params': <String, Object?>{},
      'idempotencyKey': 'one',
    });
    expect(answer['ok'], isTrue);
    expect(
      (asJsonMap(answer['payload'])!['devices']! as List<Object?>).length,
      1,
    );
  });

  test('a photo is off until the owner allows it and approves', () async {
    final lab = await Lab.open();
    final operator = await lab.operator();
    // The store of a phone that comes back later.
    final tokens = DeviceTokenStore(MemorySecretStore());
    final setup = await operator.call('device.pair.setupCode', {
      'publicUrl': 'ws://127.0.0.1:${lab.port}',
    });
    final code = SetupCode.parse(setup['setupCode']! as String);
    final (node, connection) = await joinPhone(
      lab,
      operator,
      tokens: tokens,
      code: code,
    );
    final nodeId = connection.identity.deviceId;
    JsonMap snap(String key) => {
      'nodeId': nodeId,
      'command': 'camera.snap',
      'params': <String, Object?>{},
      'idempotencyKey': key,
    };

    final refused = await operator.refusal('node.invoke', snap('a'));
    expect(refused['code'], 'INVALID_REQUEST');
    expect(refused['message'], contains('camera.snap'));

    final config = await operator.call('config.get');
    await operator.call('config.patch', {
      'raw': jsonEncode({
        'gateway': {
          'nodes': {
            'commands': {
              'allow': ['camera.snap'],
            },
          },
        },
      }),
      'baseHash': config['hash'],
    });
    await operator.event('config.changed');

    // The phone says again what it offers, which now is more than before.
    await node.close();
    await connection.close();
    await joinPhone(lab, operator, tokens: tokens);
    final asked = await operator.event(
      'node.pair.requested',
      (data) => data['nodeId'] == nodeId,
    );
    await operator.call('node.pair.approve', {'requestId': asked['requestId']});
    final answer = await operator.call('node.invoke', snap('b'));
    expect(asJsonMap(answer['payload'])!['width'], 4);
  });

  test('the word of the owner is enough for a photo', () async {
    final lab = await Lab.open();
    final operator = await lab.operator();
    final (_, connection) = await joinPhone(lab, operator);
    final nodeId = connection.identity.deviceId;
    final nodes = lab.module.hub.nodes;
    JsonMap snap(String key) => {
      'nodeId': nodeId,
      'command': 'camera.snap',
      'params': <String, Object?>{},
      'idempotencyKey': key,
    };
    expect(nodes.nodes.single.sensitive, {'camera.snap': false});

    await nodes.allow(nodeId, 'camera.snap', isAllowed: true);
    expect(nodes.nodes.single.sensitive, {'camera.snap': true});
    expect(nodes.nodes.single.isWaiting, isFalse);
    final answer = await operator.call('node.invoke', snap('a'));
    expect(asJsonMap(answer['payload'])!['width'], 4);

    await nodes.allow(nodeId, 'camera.snap', isAllowed: false);
    expect(nodes.nodes.single.sensitive, {'camera.snap': false});
    final refused = await operator.refusal('node.invoke', snap('b'));
    expect(refused['message'], contains('camera.snap'));

    // Nothing but these commands is decided here.
    await nodes.allow(nodeId, 'system.run', isAllowed: true);
    expect(
      lab.phone.runtime.config.value('gateway.nodes.commands.allow'),
      isEmpty,
    );
  });

  test('the setting takes only lists of names', () async {
    final lab = await Lab.open();
    final operator = await lab.operator();
    final config = await operator.call('config.get');
    final refused = await operator.refusal('config.patch', {
      'raw': jsonEncode({
        'gateway': {
          'nodes': {
            'commands': {'allow': 'camera.snap'},
          },
        },
      }),
      'baseHash': config['hash'],
    });
    expect(refused['message'], contains('gateway.nodes.commands.allow'));
  });

  test('the agent uses the phone, after it was asked', () async {
    final lab = await Lab.open(
      config: {
        'approvals': {'mode': 'off'},
      },
    );
    await lab.phone.runtime.config.patch({
      'gateway': {
        'nodes': {
          'commands': {
            'allow': ['camera.snap'],
          },
        },
      },
    });
    final operator = await lab.operator();
    final (_, connection) = await joinPhone(lab, operator);
    final runtime = lab.phone.runtime;
    bool offered() => runtime.tools
        .toolsOf('default')
        .singleWhere((view) => view.descriptor.name == 'nodes')
        .isAvailable;
    expect(offered(), isTrue);

    final result = await runtime.tools.invoke(
      'nodes',
      {'action': 'camera_snap', 'node': 'Pocket (FlutterClaw)'},
      agentId: 'default',
      by: Principal.owner,
    );
    expect(result.isError, isFalse, reason: result.text);
    expect(result.media.single.mimeType, 'image/jpeg');

    await connection.close();
    // The gateway learns of it when the socket is gone.
    for (var i = 0; i < 100 && offered(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(offered(), isFalse);
  });

  test('what a node publishes about itself is politely not known', () async {
    final lab = await Lab.open();
    final operator = await lab.operator();
    final (_, connection) = await joinPhone(lab, operator);
    for (final method in const [
      'node.skills.update',
      'node.pluginTools.update',
      'node.runnerInventory.update',
    ]) {
      await expectLater(
        connection.request(method, params: const {}),
        throwsA(
          isA<Object>().having(
            (e) => '$e',
            'text',
            contains('unknown method: $method'),
          ),
        ),
      );
    }
  });

  test('is renamed by a device that may do everything', () async {
    final lab = await Lab.open();
    final operator = await lab.operator();
    final (_, connection) = await joinPhone(lab, operator);
    final nodeId = connection.identity.deviceId;
    // The command line asks only for what a command needs.
    final sameDevice = await lab.operator(scopes: ['operator.pairing']);
    final renamed = await sameDevice.call('node.rename', {
      'nodeId': nodeId,
      'displayName': 'Desk',
    });
    expect(renamed['displayName'], 'Desk');

    final other = await lab.operator(seed: 5, scopes: ['operator.pairing']);
    final refusal = await other.refusal('node.rename', {
      'nodeId': nodeId,
      'displayName': 'Mine',
    });
    expect(refusal['message'], 'node rename denied');
  });

  test('a removed node is signed out and forgotten', () async {
    final lab = await Lab.open();
    final operator = await lab.operator();
    final (_, connection) = await joinPhone(lab, operator);
    final nodeId = connection.identity.deviceId;
    final gone = connection.statusChanges.firstWhere(
      (status) => status is! ConnectionReady,
    );

    await operator.call('node.pair.remove', {'nodeId': nodeId});
    await gone.timeout(const Duration(seconds: 5));
    final listed = await operator.call('node.list');
    expect(listed['nodes'], isEmpty);
    // The phone had also been let in as an operator, which it stays.
    final roles = lab.clients.findDevice(nodeId)?.device?.roles;
    expect(roles?.keys, isNot(contains('node')));
  });
}
