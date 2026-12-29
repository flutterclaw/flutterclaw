import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'openclaw/openclaw_lab.dart';
import 'support/free_ports.dart';

/// The WebSocket of version 1, on the port that OpenClaw clients use now.
void main() {
  const oldKey = '3f1c0a52-7c1d-4c62-9f6e-2a1f0f4d9b11';
  late TestRuntime phone;
  late ClientStore clients;
  late ClawGateway gateway;
  late int port;

  setUp(() async {
    final ports = await freePorts(3);
    port = ports[1];
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      config: {
        'gateway': {
          'port': ports[0],
          'openclaw_port': port,
          'peer_api_port': ports[2],
        },
      },
    );
    clients = ClientStore(GatewayDb.memory())
      ..importKey(label: 'Version 1', token: oldKey);
    gateway = ClawGateway(runtime: phone.runtime, clients: clients);
    addTearDown(gateway.close);
    await gateway.start();
  });

  Future<Wire> signedIn() async {
    final wire = await Wire.open(port);
    final hello = await wire.call('connect', {'token': oldKey});
    expect(hello, {
      'type': 'hello-ok',
      'protocol': 3,
      'policy': {'tickIntervalMs': 15000},
    });
    return wire;
  }

  test('a program signs in and sends messages as before', () async {
    phone.model
      ..says('One.')
      ..says('Two.')
      ..says('Three.');
    final wire = await signedIn();
    final chat = {'channelType': 'crm', 'chatId': '7', 'text': 'First'};
    final sent = await wire.call('chat.send', chat);
    expect(sent, {'messageId': startsWith('run_'), 'sessionKey': 'crm:7'});
    // The answer comes when the agent is done.
    expect(phone.runtime.sessions.active, isEmpty);
    await wire.call('chat.send', {...chat, 'text': 'Second'});
    expect(phone.model.requests.last.messages, hasLength(greaterThan(2)));
    final named = await wire.call('chat.send', {
      ...chat,
      'sessionKey': 'shop/orders',
    });
    expect(named['sessionKey'], 'shop/orders');
    expect(
      gateway.context.connections.all.single.caller?.client?.label,
      'Version 1',
    );
    await wire.close();
    await phone.until(() => gateway.context.connections.all.isEmpty);
  });

  test('says what it no longer does, and stays', () async {
    final wire = await signedIn();
    for (final (method, params) in <(String, JsonMap)>[
      ('config.patch', {'gateway': <String, Object?>{}}),
      ('tools.exec', {'name': 'x'}),
      ('chat.send', {'channelType': 'a', 'chatId': 'b', 'text': ' '}),
      ('chat.send', {'text': 'x'}),
    ]) {
      expect((await wire.refusal(method, params))['message'], isNotEmpty);
    }
    expect(wire.isClosed, isFalse);
    expect(phone.model.requests, isEmpty);
  });

  test('lets nobody in without the key of version 1', () async {
    final keys = [
      'wrong-key-of-somebody-else',
      '',
      clients.createKey(label: 'new').token,
      clients.createKey(label: 'agent', isPeer: true).token,
    ];
    for (final key in keys) {
      final wire = await Wire.open(port);
      final error = await wire.refusal('connect', {'token': key});
      expect(error['message'], startsWith('Unauthorized'));
      expect((await wire.closed).$1, 1008);
    }
    expect(gateway.context.connections.all, isEmpty);
  });

  test('ends when the owner deletes the key', () async {
    final wire = await signedIn();
    clients.revoke(gateway.context.connections.all.single.caller!.client!.id);
    expect((await wire.closed).$1, 4001);
    expect(phone.model.requests, isEmpty);
  });

  test('an OpenClaw client is told about the protocol as ever', () async {
    final wire = await Wire.open(port);
    // Its token is in `auth`, so this is no program of version 1.
    final error = await wire.refusal('connect', {
      'auth': {'token': oldKey},
    });
    expect(error['message'], contains('minProtocol'));
  });
}
