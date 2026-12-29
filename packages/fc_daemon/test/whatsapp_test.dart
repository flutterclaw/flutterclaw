import 'dart:async';
import 'dart:io';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

void main() {
  late Directory home;
  late FakeHost host;
  late FakeWhatsApp client;
  final places = <WhatsAppPlace>[];

  setUp(() {
    home = Directory.systemTemp.createTempSync('fc_whatsapp_');
    host = FakeHost();
    client = FakeWhatsApp();
    places.clear();
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<LocalNode> start({
    ScriptedModel? model,
    HostServices? on,
    bool hasWhatsApp = true,
  }) async {
    final node = await LocalNode.start(
      NodeOptions(home: '${home.path}/data', version: '2.0.0'),
      host: on ?? host,
      configure: {
        'gateway': {'enabled': false},
      },
      llm: ({required providers, required credentials, required environment}) =>
          model ?? ScriptedModel(),
      whatsApp: hasWhatsApp
          ? (place) async {
              places.add(place);
              return client;
            }
          : null,
    );
    addTearDown(node.close);
    return node;
  }

  Future<void> link(LocalNode node) async {
    final steps = node.channels
        .link('whatsapp', const LinkByCode('+34 600 000 000'))
        .drain<void>();
    await client.linkAsked;
    client.finishLink();
    await steps;
    await client.connected;
  }

  test('the owner links the phone and gets an answer', () async {
    final node = await start(model: ScriptedModel()..says('Hello Eva.'));
    await node.runtime.models.connect('fake', apiKey: 'key');
    expect(node.channels.channels.first.id, 'whatsapp');
    expect(places, isEmpty, reason: 'nothing is opened before it is needed');
    await link(node);
    await client.ownerWrites('Hello');
    await _until(() => client.sent.isNotEmpty);
    expect(client.sent.single.message.text, contains('Hello Eva.'));
    expect(places.single.database, '${home.path}/data/whatsapp/whatsapp.db');
  });

  test('a phone that woke up, or has another network, looks whether it is '
      'still connected', () async {
    final node = await start();
    await link(node);
    host.wakes.wake();
    await _until(() => client.checks == 1);
    await _until(() => host.leases.held.isEmpty);

    client.isDead = true;
    final before = client.connections;
    await node.networkChanged();
    await _until(() => client.connections == before + 1);
    await _until(() => client.isRunning);
  });

  test('its key stays in the keychain', () async {
    var node = await start();
    await link(node);
    await node.close();
    expect(client.isClosed, isTrue);
    node = await start();
    await client.connected;
    expect(places, hasLength(2));
    expect(places.first.key, hasLength(32));
    expect(places.last.key, places.first.key);
  });

  test('it holds the phone awake no longer than it says', () async {
    final time = FakeTime();
    final node = await start();
    await link(node);
    await _until(() => host.leases.held.isEmpty);
    final end = await places.single.stayAwake(const Duration(seconds: 10));
    expect(host.leases.held, hasLength(1));
    end();
    end();
    expect(host.leases.held, isEmpty);

    await time.run(() => places.single.stayAwake(const Duration(seconds: 10)));
    expect(host.leases.held, hasLength(1));
    await time.elapse(const Duration(seconds: 10));
    expect(host.leases.held, isEmpty);
  });

  test('without a client the phone does not offer it', () async {
    final node = await start(hasWhatsApp: false);
    expect(
      node.channels.channels.map((channel) => channel.id),
      isNot(contains('whatsapp')),
    );
  });
}

Future<void> _until(bool Function() condition) async {
  final limit = Stopwatch()..start();
  while (!condition()) {
    if (limit.elapsed > const Duration(seconds: 20)) {
      throw TimeoutException('The condition did not come true');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}
