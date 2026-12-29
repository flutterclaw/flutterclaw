import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
// What only the page of a sign-in sees.
// ignore: implementation_imports
import 'package:fc_gateway/src/auth/sign_in.dart' show SignInWaiting;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/local/this_phone.dart';

import 'support.dart';

void main() {
  test('access keys', () async {
    final test = await TestPhone.start();
    var connections = test.now.connections;
    final made = await connections.createKey(' Laptop ', canAdminister: true);
    expect(made.key, hasLength(greaterThan(20)));
    expect(made.client.label, 'Laptop');
    expect(connections.clients.value.single.id, made.client.id);
    final other = await connections.renewKey(made.client.id);
    expect(other.key, isNot(made.key));
    expect(other.client.id, made.client.id);
    await connections.rename(made.client.id, 'Desk');
    await connections.setPowers(
      made.client.id,
      canApprove: false,
      canAdminister: false,
    );
    final peer = await connections.createKey('Agent', isForAgent: true);
    expect(peer.client.kind, ClientKind.peerKey);

    await test.reopen();
    connections = test.now.connections;
    final client = connections.clients.value.firstWhere(
      (client) => client.id == made.client.id,
    );
    expect(
      (client.label, client.canApprove, client.canAdminister),
      ('Desk', false, false),
    );
    await Future.wait([
      connections.revoke(client.id),
      connections.revoke(client.id),
    ]);
    expect(connections.clients.value.single.label, 'Agent');
    for (final call in [
      connections.rename(client.id, 'Nobody'),
      connections.renewKey(client.id),
      connections.setPowers(client.id, canApprove: true, canAdminister: true),
    ]) {
      await expectLater(call, throwsTrouble(TroubleKind.notFound));
    }
  });

  test('the reach, and who is connected', () async {
    final test = await TestPhone.start();
    final connections = test.now.connections;
    expect(connections.status.value.reach, GatewayReach.off);
    await expectLater(
      connections.createSetupCode(),
      throwsTrouble(TroubleKind.notReady),
    );
    await connections.setReach(GatewayReach.loopback);
    final status = connections.status.value;
    expect(status.reach, GatewayReach.loopback);
    expect(status.ports, everyElement(isA<PortStatus>()));
    final hermes = status.ports.firstWhere(
      (port) => port.use == GatewayPort.hermes,
    );
    expect(hermes.isListening, isTrue);

    final key = await connections.createKey('Laptop');
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:${hermes.port}/api/ws?token=${key.key}',
    );
    await next(connections.online, (all) => all.contains(key.client.id));
    await connections.revoke(key.client.id);
    await next(connections.online, (all) => all.isEmpty);
    await socket.close();

    await connections.setReach(GatewayReach.off);
    expect(connections.status.value.ports.where((p) => p.isListening), isEmpty);
    await test.reopen();
    expect(test.now.connections.status.value.reach, GatewayReach.off);
  });

  test('a setup code is used once', () async {
    final test = await TestPhone.start();
    final connections = test.now.connections;
    await connections.setReach(GatewayReach.loopback);
    final view = await connections.createSetupCode();
    final code = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(view.text))),
    ) as Map;
    expect(code['url'], startsWith('ws://127.0.0.1:'));
    expect(view.expiresAt.isAfter(DateTime.now()), isTrue);
    await test.now.there(_useCode(code['bootstrapToken'] as String));
    final client = await view.used;
    expect(client.label, 'Tablet');
    expect(
      connections.clients.value.map((client) => client.id),
      contains(client.id),
    );
  });

  test('sign-ins from a browser', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final connections = phone.connections;
    final right = await phone.there(_beginSignIn);
    final waiting = await next(connections.signIns, (all) => all.isNotEmpty);
    expect(await connections.approveSignIn(waiting.single.id, right), isTrue);
    expect(connections.signIns.value, isEmpty);
    await expectLater(
      connections.approveSignIn(waiting.single.id, right),
      throwsTrouble(TroubleKind.notFound),
    );

    final other = await phone.there(_beginSignIn);
    final request = (await next(
      connections.signIns,
      (all) => all.isNotEmpty,
    )).single;
    final wrong = request.choices.firstWhere((choice) => choice != other);
    expect(await connections.approveSignIn(request.id, wrong), isFalse);
    expect(connections.signIns.value, isEmpty);

    await phone.there(_beginSignIn);
    final third = (await next(
      connections.signIns,
      (all) => all.isNotEmpty,
    )).single;
    await connections.denySignIn(third.id);
    expect(connections.signIns.value, isEmpty);
  });

  test('devices that ask to be paired', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final connections = phone.connections;
    await phone.there(_askToPair('one'));
    await phone.there(_askToPair('two'));
    final both = await next(connections.pairings, (all) => all.length == 2);
    await connections.decidePairing(both.first.id, allow: true);
    await connections.decidePairing(both.last.id, allow: false);
    expect(connections.pairings.value, isEmpty);
    expect(connections.clients.value.single.device!.deviceId, 'one');
    await expectLater(
      connections.decidePairing(both.first.id, allow: true),
      throwsTrouble(TroubleKind.notFound),
    );
    await expectLater(
      connections.decideHelper('nobody', allow: true),
      throwsTrouble(TroubleKind.notFound),
    );
    await connections.removeHelper('nobody');
    expect(connections.helpers.value, isEmpty);
  });

  test(
    'an app never has more than the user allows, not even at first',
    () async {
      final test = await TestPhone.start();
      final phone = test.now;
      final connections = phone.connections;
      final seen = <ClientRecord>[];
      final following = connections.clients.changes.listen(seen.addAll);
      await phone.there(_askToPair('one', canAdminister: true));
      await phone.there(_askToPair('two', canAdminister: true));
      final both = await next(connections.pairings, (all) => all.length == 2);
      await connections.decidePairing(
        both.first.id,
        allow: true,
        canApprove: false,
        canAdminister: false,
      );
      expect(seen, isNotEmpty);
      expect(seen.any((app) => app.canApprove || app.canAdminister), isFalse);
      // Without a word about it, the request decides.
      await connections.decidePairing(both.last.id, allow: true);
      final last = connections.clients.value.firstWhere(
        (app) => app.device!.deviceId == 'two',
      );
      expect((last.canApprove, last.canAdminister), (true, true));
      await following.cancel();
    },
  );

  test('settings follow whoever changes them', () async {
    final test = await TestPhone.start();
    final phone = test.now;
    final settings = phone.settings;
    expect(settings['gateway.enabled'], isFalse);
    final turns = settings['agent.max_turns'];
    expect(turns, isNotNull, reason: 'a default');
    final before = settings.all.value.hash;
    await settings.set('agent.max_turns', 33);
    expect(settings['agent.max_turns'], 33);
    expect(settings.all.value.hash, isNot(before));

    await phone.there(
      _patch({
        'agent': {'max_turns': 44},
      }),
    );
    await next(settings.all, (_) => settings['agent.max_turns'] == 44);

    await Future.wait([
      settings.set('agent.max_turns', 55),
      settings.set('gateway.lan', true),
    ]);
    await test.reopen();
    final again = test.now.settings;
    expect((again['agent.max_turns'], again['gateway.lan']), (55, true));
    await again.set('agent.max_turns', null);
    expect(again['agent.max_turns'], turns);
    await expectLater(
      again.set('agent.max_turns', 'many'),
      throwsTrouble(TroubleKind.refusedByMachine, detail: contains('agent')),
    );
  });

  test('a map in the settings is replaced, not merged', () async {
    final test = await TestPhone.start();
    final settings = test.now.settings;
    await settings.set('approvals.tools', {'terminal': 'ask', 'memory': 'ask'});
    await settings.set('approvals.tools', {'memory': 'allow'});
    expect(settings['approvals.tools'], {'memory': 'allow'});
  });

  test('services', () async {
    final test = await TestPhone.start();
    var services = test.now.services;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final keys = <String?>[];
    server.listen((request) {
      keys.add(request.headers.value('authorization'));
      request.response.statusCode = 500;
      unawaited(request.response.close());
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/mcp');
    final saved = await services.save(
      McpServer(name: 'tools', url: url),
      credential: 'secret-token',
    );
    expect(saved.hasCredential, isTrue);
    expect(saved.state, isNot(McpConnectionState.ready));
    expect(keys, contains('Bearer secret-token'));
    expect(services.all.value.single.name, 'tools');
    await services.save(McpServer(name: 'tools', url: url, isEnabled: false));

    await test.reopen();
    services = test.now.services;
    final again = services.all.value.single;
    expect((again.isEnabled, again.hasCredential), (false, true));
    expect((await services.reconnect('tools')).name, 'tools');
    await services.remove('tools');
    expect(services.all.value, isEmpty);
    await expectLater(
      services.reconnect('tools'),
      throwsTrouble(TroubleKind.notFound),
    );
    await expectLater(
      services.save(McpServer(name: 'No Name', url: url)),
      throwsTrouble(TroubleKind.refusedByMachine),
    );
    expect(
      File('${test.root.path}/keychain').readAsStringSync(),
      isNot(contains('secret-token')),
    );
  });

  test('a service keeps its key, and shows its tools to nobody in '
      'particular', () async {
    final test = await TestPhone.start();
    final services = test.now.services;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? key;
    server.listen((request) async {
      key = request.headers.value('authorization');
      final body = await utf8.decoder.bind(request).join();
      final call = body.isEmpty ? const <String, Object?>{} : jsonDecode(body);
      final result = switch (call) {
        {
          'method': 'initialize',
          'params': {'protocolVersion': final version},
        } =>
          {
            'protocolVersion': version,
            'capabilities': {'tools': <String, Object?>{}},
            'serverInfo': {'name': 'notes', 'version': '1'},
          },
        {'method': 'tools/list'} => {
          'tools': [
            {
              'name': 'find',
              'description': 'Finds a note.',
              'inputSchema': {'type': 'object'},
            },
          ],
        },
        _ => null,
      };
      final response = request.response;
      if (result == null) {
        response.statusCode = call is Map && call['id'] == null ? 202 : 404;
      } else {
        response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': (call as Map)['id'],
              'result': result,
            }),
          );
      }
      await response.close();
    });
    final service = McpServer(
      name: 'notes',
      url: Uri.parse('http://127.0.0.1:${server.port}/mcp'),
      agentIds: const {},
    );
    await services.save(service, credential: 'secret-token');
    expect(services.all.value.single.agentIds, isEmpty);
    final tools = await services.toolsOf('notes');
    expect(tools.single.description, contains('Finds a note.'));

    // Without a credential, the stored one stays.
    final saved = await services.save(service);
    expect(saved.hasCredential, isTrue);
    expect(key, 'Bearer secret-token');
    final bare = await services.removeCredential('notes');
    expect(bare.hasCredential, isFalse);
    expect(key, isNull);
    expect(
      File('${test.root.path}/keychain').readAsStringSync(),
      isNot(contains('secret-token')),
    );
  });

  test('the texts of the settings come in the language of the app', () async {
    final test = await TestPhone.start();
    final schema = await test.now.settings.schema();
    expect((schema['properties']! as Map)['gateway'], contains('title'));
  });

  test('channels', () async {
    final test = await TestPhone.start();
    var phone = test.now;
    final channels = phone.channels;
    expect(channels.all.value.map((channel) => channel.id), [
      'whatsapp',
      'telegram',
      'signal',
      'discord',
      'slack',
    ]);
    for (final channel in channels.all.value) {
      expect(channels.fieldsOf(channel.id), isNotEmpty);
    }
    expect(
      () => channels.fieldsOf('pigeon'),
      throwsTrouble(TroubleKind.notFound),
    );
    await expectLater(
      channels.save('pigeon'),
      throwsTrouble(TroubleKind.notFound),
    );
    await expectLater(
      channels.setEnabled('telegram', enabled: true),
      throwsA(isA<Trouble>()),
    );
    await expectLater(
      channels.save('telegram', settings: {'nonsense': 1}),
      throwsTrouble(TroubleKind.refusedByMachine),
    );
    // Settings that need no connection are kept without one.
    await channels.save(
      'telegram',
      settings: {
        'allow_from': ['7'],
      },
    );
    phone = await test.reopen();
    expect(await phone.channels.settingsOf('telegram'), {
      'allow_from': ['7'],
    });
    await phone.channels.remove('telegram');
    expect(await phone.channels.settingsOf('telegram'), isEmpty);
    await expectLater(
      phone.channels.decide('nobody', allow: true),
      throwsTrouble(TroubleKind.notFound),
    );
    expect(phone.channels.requests.value, isEmpty);
  });
}

Future<void> Function(LocalNode node) _patch(Map<String, Object?> patch) =>
    (node) => node.runtime.config.patch(patch);

/// Does what a program does that wants to sign in, and returns the number on its
/// page.
String _beginSignIn(LocalNode node) {
  final broker = node.gateway.context.signIns;
  final page = broker.begin(
    challenge: 'challenge',
    redirectUri: Uri.parse('http://127.0.0.1:1/callback'),
    state: 'state',
    address: '192.168.1.9',
    browser: 'Chrome on macOS',
  );
  return (broker.stepOf(page) as SignInWaiting).code;
}

DeviceFacts _device(String id) => DeviceFacts(deviceId: id, publicKey: 'k$id');

void Function(LocalNode node) _askToPair(
  String id, {
  bool canAdminister = false,
}) => (node) {
  node.gateway.context.pairing.ask(
    device: _device(id),
    label: 'Phone $id',
    clientMode: 'ui',
    role: 'operator',
    scopes: const [],
    reason: PairingReason.values.first,
    address: '192.168.1.9',
    isRepair: false,
    canApprove: true,
    canAdminister: canAdminister,
  );
};

/// Does what an OpenClaw app does with a code.
void Function(LocalNode node) _useCode(String token) => (node) {
  final context = node.gateway.context;
  final code = context.setupCodes.redeem(token)!;
  final client = context.clients.saveDevice(
    _device('tablet'),
    label: 'Tablet',
    canApprove: code.canApprove,
    canAdminister: code.canAdminister,
  );
  context.setupCodes.completed(code, clientId: client.id);
};
