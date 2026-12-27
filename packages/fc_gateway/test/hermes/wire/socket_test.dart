import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/methods/attachments.dart';
import 'package:fc_gateway/src/server/guards.dart';
import 'package:fc_gateway/src/server/http_listener.dart';
import 'package:test/test.dart';

import '../../support/hermes_lab.dart';

/// The protocol over real sockets.
void main() {
  late Lab lab;
  late HttpListener listener;
  late String token;

  setUp(() async {
    lab = await Lab.open();
    token = lab.context.clients.createKey(label: 'Laptop').token;
    listener = HttpListener(
      name: 'test',
      port: 0,
      modules: [lab.module],
      hosts: HostRule(),
      origins: OriginRule(),
    );
    addTearDown(listener.close);
    await listener.listenOn([InternetAddress.loopbackIPv4]);
  });

  Future<WebSocket> dial([String query = '']) => WebSocket.connect(
    'ws://127.0.0.1:${listener.boundPort}/api/ws?token=$token$query',
  );

  test('a turn over the network', () async {
    final client = Talk(IoMessageSocket(await dial()));
    await client.event('gateway.ready');
    final id = await client.create();
    lab.model.says('Grüße. \u{1F980}');
    final end = await client.ask(id, 'hi');
    expect(end.payload['text'], 'Grüße. \u{1F980}');
    await client.hangUp();
  });

  test('without a credential there is no connection', () async {
    await expectLater(
      WebSocket.connect('ws://127.0.0.1:${listener.boundPort}/api/ws'),
      throwsA(isA<WebSocketException>()),
    );
  });

  test(
    'a client of a profile that does not exist is told with every call',
    () async {
      final client = Talk(IoMessageSocket(await dial('&profile=nobody')));
      final refused = await client.refusalOf('session.create');
      expect(refused.reason, 'profile_mismatch');
      await client.hangUp();
    },
  );

  test('a file of the largest size fits', () async {
    final client = Talk(IoMessageSocket(await dial()));
    final id = await client.create();
    final data = base64Encode(List.filled(maxUploadBytes, 32));
    final answer = await client.call('file.attach', {
      'session_id': id,
      'name': 'big.txt',
      'data_url': 'data:text/plain;base64,$data',
    });
    expect(answer['attached'], isTrue);
    await client.hangUp();
  });

  test(
    'a client that does not read is dropped, and the others do not notice',
    () async {
      final client = Talk(IoMessageSocket(await dial()));
      final id = await client.create();
      lab.model.says('A long answer. ' * 20000, chunk: 1 << 20);
      await client.ask(id, 'hi');

      final slow = await dial();
      final reading = slow.listen((_) {})..pause();
      await pumpEventQueue();
      expect(lab.context.connections.all, hasLength(2));
      for (var call = 0; call < 200; call++) {
        slow.add(
          jsonEncode({
            'id': call,
            'method': 'session.history',
            'params': {'session_id': id},
          }),
        );
      }
      lab.model.says('Still here.');
      expect((await client.ask(id, 'and now?')).payload['text'], 'Still here.');
      while (lab.context.connections.all.length > 1) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await reading.cancel();
      await slow.close();
      await client.hangUp();
    },
  );
}
