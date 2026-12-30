import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/fc_runtime.dart' show NewSession, Principal;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/free_ports.dart';
import '../support/raw_http.dart';

/// The web address of version 1: `POST /v1/tasks` on the port of its gateway,
/// open without anybody turning it on, for who has the key.
void main() {
  const oldKey = '3f1c0a52-7c1d-4c62-9f6e-2a1f0f4d9b11';
  late TestRuntime phone;
  late int openClaw;
  late int apiServer;

  Future<void> start([JsonMap settings = const {}]) async {
    final [hermes, clawPort, apiPort] = await freePorts(3);
    openClaw = clawPort;
    apiServer = apiPort;
    phone = await TestRuntime.open(
      tearDown: addTearDown,
      config: {
        'gateway': {
          'port': hermes,
          'openclaw_port': clawPort,
          'peer_api_port': apiPort,
          ...settings,
        },
      },
    );
    final clients = ClientStore(GatewayDb.memory())
      ..importKey(label: 'Version 1', token: oldKey);
    final gateway = ClawGateway(runtime: phone.runtime, clients: clients);
    addTearDown(gateway.close);
    await gateway.start();
  }

  Future<RawReply> task(
    int port, {
    String key = oldKey,
    String path = '/v1/tasks',
    String? host,
    String? session,
  }) => rawHttp(
    port,
    method: 'POST',
    path: path,
    headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $key',
      'Host': ?host,
    },
    body: jsonEncode({'message': 'Sum up', 'session_key': ?session}),
  );

  test('is open by default, at the old port and at its own', () async {
    await start();
    phone.model
      ..says('One.')
      ..says('Two.');
    for (final port in [openClaw, apiServer]) {
      final reply = await task(port);
      expect(reply.status, 202);
      expect((reply.json! as Map)['session_key'], 'webhook:default');
      await phone.until(() => phone.runtime.sessions.active.isEmpty);
    }
    // Both are the same conversation.
    expect(phone.model.requests.last.messages, hasLength(greaterThan(2)));
  });

  test('a tunnel may bring it under a name of its own', () async {
    await start();
    phone.model.says('One.');
    expect((await task(openClaw, host: 'phone.example.com')).status, 202);
    await phone.until(() => phone.runtime.sessions.active.isEmpty);
    // The key decides, and nothing else is open under such a name.
    for (final port in [openClaw, apiServer]) {
      final wrong = await task(port, key: 'x' * 36, host: 'phone.example.com');
      expect(wrong.status, 401);
      final other = await task(
        port,
        path: '/v1/runs',
        host: 'phone.example.com',
      );
      expect(other.status, 400);
      final page = await rawHttp(port, headers: {'Host': 'phone.example.com'});
      expect(page.status, 400);
    }
  });

  test('goes on in the conversation of version 1', () async {
    await start();
    final old = await phone.runtime.sessions.create(
      const NewSession(requestId: 'old', agentId: 'default'),
      by: Principal.owner,
    );
    phone.runtime.storage.write('api.alias.\ndefault\nwebhook:default', old.id);
    phone.model.says('One.');
    await task(openClaw);
    await phone.until(() => phone.runtime.sessions.active.isEmpty);
    expect(phone.runtime.sessions.find(old.id)!.messageCount, 2);
  });

  test('goes on in a chat on a messenger that a program had named', () async {
    await start();
    final chat = await phone.runtime.sessions.create(
      const NewSession(
        requestId: 'chat',
        agentId: 'default',
        source: 'telegram',
        chatId: '123',
        chatType: 'direct',
      ),
      by: Principal.owner,
    );
    phone.runtime.storage.write('api.alias.\ndefault\ntelegram:123', chat.id);
    phone.model.says('One.');
    await task(openClaw, session: 'telegram:123');
    await phone.until(() => phone.runtime.sessions.active.isEmpty);
    expect(phone.runtime.sessions.find(chat.id)!.messageCount, 2);
  });

  test('is closed with the API server', () async {
    await start({'peer_api': false});
    expect((await task(openClaw)).status, 404);
  });
}
