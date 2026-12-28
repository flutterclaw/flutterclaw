import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../openclaw_lab.dart';

void main() {
  late Lab lab;

  setUp(() async => lab = await Lab.open());

  JsonMap errorOf(JsonMap reply) {
    expect(reply['ok'], isFalse, reason: '$reply');
    return reply['error']! as JsonMap;
  }

  Object? codeOf(JsonMap reply) =>
      (errorOf(reply)['details'] as JsonMap?)?['code'];

  group('greeting', () {
    test('holds what the official clients decode', () async {
      final wire = await lab.wire(path: '/some/path');
      final challenge = await wire.frame((_) => true);
      expect(challenge['event'], 'connect.challenge');
      expect(challenge, isNot(contains('seq')));
      final reply = await wire.connect(
        identity: await identityOf(1),
        auth: {'token': lab.key},
      );
      final hello = reply['payload']! as JsonMap;
      expect(hello['type'], 'hello-ok');
      expect(hello['protocol'], 4);
      expect((hello['server']! as JsonMap)['version'], '2.0.0');
      final snapshot = hello['snapshot']! as JsonMap;
      expect(
        (snapshot['sessionDefaults']! as JsonMap)['mainSessionKey'],
        'agent:${lab.phone.runtime.agents.defaultAgent.id}:main',
      );
      final presence = (snapshot['presence']! as List).cast<JsonMap>();
      expect(presence.first['mode'], 'gateway');
      expect(presence.last['deviceId'], (await identityOf(1)).deviceId);
      final auth = hello['auth']! as JsonMap;
      expect(auth['method'], 'token');
      expect(auth['role'], 'operator');
      expect(auth['scopes'], allScopes);
      expect(auth['deviceToken'], isA<String>());
      expect(auth['recoveryScope'], hasLength(43));
      expect(jsonEncode(hello), isNot(contains(lab.phone.home)));
    });

    test('promises what the command line insists on', () async {
      Future<List<Object?>> promised(List<String> caps) async {
        final wire = await lab.wire();
        final reply = await wire.connect(
          identity: await identityOf(1),
          auth: {'token': lab.key},
          caps: caps,
        );
        final hello = reply['payload']! as JsonMap;
        return (hello['features']! as JsonMap)['capabilities']! as List;
      }

      const scoped = 'session-scoped-stream-deltas';
      expect(
        await promised(const []),
        allOf(
          // `openclaw models list` and `openclaw agent --session-id`.
          contains('published-model-catalog'),
          contains('agent-session-id-create-v1'),
          // Messages the phone apps keep for later.
          contains('chat-send-routing-contract'),
          isNot(contains(scoped)),
        ),
      );
      expect(await promised(const [scoped]), contains(scoped));
    });

    test('every accepted way to sign in', () async {
      final device = await identityOf(1);
      Future<JsonMap> auth(Map<String, Object?> auth, {int version = 3}) async {
        final wire = await lab.wire();
        final reply = await wire.connect(
          identity: device,
          auth: auth,
          version: version,
        );
        expect(reply['ok'], isTrue, reason: '$reply');
        await wire.close();
        return (reply['payload']! as JsonMap)['auth']! as JsonMap;
      }

      final first = await auth({'token': lab.key});
      final token = first['deviceToken'];
      expect((await auth({'deviceToken': token}))['method'], 'device-token');
      final again = await auth({'token': token});
      expect(again['method'], 'device-token');
      expect(again['deviceToken'], token);
      expect(again['recoveryScope'], first['recoveryScope']);
      expect((await auth({'password': lab.key}))['method'], 'password');
      await auth({'token': lab.key}, version: 2);
      // A command that signs in with the key does not end what a terminal on
      // the same computer has stored.
      final stored = await auth({'deviceToken': token});
      expect(stored['method'], 'device-token');
      expect(lab.clients.findDevice(device.deviceId)!.canAdminister, isTrue);
    });

    test('accepts binary frames and requests that did not wait', () async {
      final wire = await lab.wire();
      final challenge = await wire.event('connect.challenge');
      expect(challenge['nonce'], isA<String>());
      wire.sendRaw(
        utf8.encode(
          jsonEncode({
            'type': 'req',
            'id': 'c',
            'method': 'connect',
            'params': {
              'minProtocol': 4,
              'maxProtocol': 4,
              'client': {
                'id': 'cli',
                'version': '1',
                'platform': 'linux',
                'mode': 'cli',
              },
              'scopes': ['operator.read'],
              'auth': {'token': lab.key},
            },
          }),
        ),
      );
      wire.sendRaw('{"type":"req","id":"early","method":"nope"}');
      final reply = await wire.frame((f) => f['id'] == 'early');
      expect(errorOf(reply)['message'], 'missing scope: operator.admin');
      final hello = await wire.frame((f) => f['id'] == 'c');
      final auth = (hello['payload']! as JsonMap)['auth']! as JsonMap;
      expect(auth['scopes'], ['operator.read']);
      expect(auth, isNot(contains('deviceToken')));
    });

    test('a client without a device has scopes only as local CLI', () async {
      final wire = await lab.wire();
      final reply = await wire.connect(auth: {'token': lab.key});
      expect(
        ((reply['payload']! as JsonMap)['auth']! as JsonMap)['scopes'],
        isEmpty,
      );
      final refused = await wire.refusal('health');
      expect(
        refused['message'],
        allOf(
          startsWith('missing scope: operator.read ('),
          contains('openclaw tui'),
          contains('on the phone'),
        ),
      );
    });

    test('rights the key lacks are left out', () async {
      final key = lab.newKey(canApprove: false, canAdminister: false);
      final wire = await lab.operator(auth: {'token': key});
      final hello = await wire.frame((f) => f['type'] == 'res');
      final auth = (hello['payload']! as JsonMap)['auth']! as JsonMap;
      expect(auth['scopes'], [
        'operator.read',
        'operator.write',
        'operator.questions',
      ]);
      expect(auth['roleAllowsAdmin'], isFalse);
      // The owner changes his mind.
      lab.clients.update(
        lab.clients.findDevice((await identityOf(1)).deviceId)!.id,
        canAdminister: true,
      );
      expect(await wire.closed, (4001, 'operator role changed'));
    });
  });

  group('refusals', () {
    Future<(JsonMap, (int?, String))> attempt({
      Map<String, Object?>? auth,
      bool hasDevice = true,
      int protocol = 4,
      int skewMs = 0,
      Map<String, Object?> client = const {},
      String role = 'operator',
      Map<String, Object?> extra = const {},
      void Function(JsonMap params)? spoil,
    }) async {
      final wire = await lab.wire();
      final reply = await wire.connect(
        identity: hasDevice ? await identityOf(1) : null,
        auth: auth,
        protocol: protocol,
        skewMs: skewMs,
        client: client,
        role: role,
        extra: extra,
        spoil: spoil,
      );
      return (errorOf(reply), await wire.closed);
    }

    test('credentials', () async {
      final (wrong, closed) = await attempt(auth: {'token': 'wrong'});
      expect(wrong, {
        'code': 'INVALID_REQUEST',
        'message':
            'unauthorized: gateway token mismatch (provide gateway auth token)',
        'details': {
          'code': 'AUTH_TOKEN_MISMATCH',
          'authReason': 'token_mismatch',
          'canRetryWithDeviceToken': true,
          'recommendedNextStep': 'retry_with_device_token',
        },
      });
      expect(closed, (1008, wrong['message']));

      final (none, _) = await attempt();
      expect(none['message'], contains('gateway token missing'));
      expect((none['details']! as JsonMap)['code'], 'AUTH_TOKEN_MISSING');

      final (device, _) = await attempt(auth: {'deviceToken': 'wrong'});
      expect(
        (device['details']! as JsonMap)['code'],
        'AUTH_DEVICE_TOKEN_MISMATCH',
      );
      final (setup, _) = await attempt(auth: {'bootstrapToken': 'wrong'});
      expect(
        (setup['details']! as JsonMap)['code'],
        'AUTH_BOOTSTRAP_TOKEN_INVALID',
      );
    });

    test('identity', () async {
      Future<Object?> code(void Function(JsonMap device) spoil) async {
        final (error, close) = await attempt(
          auth: {'token': lab.key},
          spoil: (params) => spoil(params['device']! as JsonMap),
        );
        expect(close.$1, 1008);
        expect(close.$2, error['message']);
        return (error['details']! as JsonMap)['code'];
      }

      expect(
        await code((d) => d['id'] = 'x'),
        'DEVICE_AUTH_DEVICE_ID_MISMATCH',
      );
      expect(
        await code((d) => d['nonce'] = 'other'),
        'DEVICE_AUTH_NONCE_MISMATCH',
      );
      expect(
        await code((d) => d['signature'] = 'AAAA'),
        'DEVICE_AUTH_SIGNATURE_INVALID',
      );
      expect(
        await code(
          (d) => d['signedAt'] = (d['signedAt']! as int) - 10 * 60 * 1000,
        ),
        'DEVICE_AUTH_SIGNATURE_EXPIRED',
      );
      final (error, _) = await attempt(
        auth: {'token': lab.key},
        spoil: (p) => p['scopes'] = ['operator.admin'],
      );
      expect(error['message'], 'device signature invalid');
      expect(lab.clients.clients.where((c) => c.device != null), isEmpty);
    });

    test('versions, roles and shapes', () async {
      final (version, close) = await attempt(protocol: 5);
      expect(version, {
        'code': 'INVALID_REQUEST',
        'message': 'protocol mismatch',
        'retryable': false,
        'details': {
          'code': 'PROTOCOL_MISMATCH',
          'clientMinProtocol': 5,
          'clientMaxProtocol': 5,
          'expectedProtocol': 4,
          'minimumProbeProtocol': 3,
          'minProtocol': 4,
          'maxProtocol': 4,
        },
      });
      expect(close, (1002, 'protocol mismatch'));

      final (role, _) = await attempt(role: 'worker');
      expect(role['message'], 'invalid role');
      final (client, _) = await attempt(client: {'id': 'nope'});
      expect(
        client['message'],
        startsWith('invalid connect params: at /client/id: must be one of: "'),
      );
      final (control, _) = await attempt(
        client: {'id': 'openclaw-control-ui', 'mode': 'webchat'},
      );
      expect(
        (control['details']! as JsonMap)['code'],
        'CONTROL_UI_ORIGIN_NOT_ALLOWED',
      );
      final (node, _) = await attempt(
        role: 'node',
        hasDevice: false,
        auth: {'token': lab.key},
        client: {'mode': 'node'},
      );
      expect(node['code'], 'NOT_PAIRED');
      expect(node['message'], 'device identity required');
    });

    test('unknown members of a request are not an error', () async {
      final wire = await lab.wire();
      final reply = await wire.connect(
        identity: await identityOf(1),
        auth: {'token': lab.key},
        extra: {'futureThing': 1},
      );
      expect(reply['ok'], isTrue);
    });

    test('frames that are not a connect request', () async {
      Future<(int?, String)> after(String text) async {
        final wire = await lab.wire();
        wire.sendRaw(text);
        return wire.closed;
      }

      expect(await after('{nope'), (1007, 'invalid JSON'));
      expect(await after('[]'), (1008, 'invalid request frame'));
      expect(await after('{"type":"event"}'), (1008, 'invalid request frame'));
      expect(await after('{"type":"req","id":"1","method":"health"}'), (
        1008,
        'invalid handshake: first request must be connect',
      ));
      final big = await after('{"pad":"${'x' * 70000}"}');
      expect(big.$1, 1009);
    });

    test('too many requests before the answer', () async {
      final wire = await lab.wire();
      final connected = wire.connect(
        identity: await identityOf(1),
        auth: {'token': 'wrong'},
      );
      unawaited(connected.then((_) {}, onError: (_) {}));
      await wire.event('connect.challenge');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      for (var i = 0; i < 40; i++) {
        wire.sendRaw('{"type":"req","id":"x$i","method":"health"}');
      }
      final (code, _) = await wire.closed;
      expect(code, 1008);
    });
  });

  group('after the greeting', () {
    test('bad frames and unknown methods', () async {
      final wire = await lab.operator();
      wire.sendRaw('{"type":"req","id":"m"}');
      expect(
        errorOf(await wire.frame((f) => f['id'] == 'm'))['message'],
        "invalid request frame: must have required property 'method'",
      );
      expect(
        (await wire.refusal('no.such'))['message'],
        'unknown method: no.such',
      );
      expect(
        (await wire.refusal('node.invoke.result', {}))['message'],
        'unauthorized role: operator',
      );
      wire.sendRaw('nope');
      expect(await wire.closed, (1007, 'invalid JSON'));
    });

    test('a client that insists on the wrong role is disconnected', () async {
      final wire = await lab.operator();
      for (var i = 0; i < 12; i++) {
        wire.sendRaw('{"type":"req","id":"w$i","method":"node.invoke.result"}');
      }
      expect(await wire.closed, (1008, 'repeated unauthorized calls'));
      expect(
        wire.frames.where((f) => '${f['id']}'.startsWith('w')),
        hasLength(1),
      );
    });

    test('says goodbye when the phone stops', () async {
      final wire = await lab.operator();
      await lab.module.close();
      expect(await wire.closed, (1012, 'service restart'));
      expect(wire.events.last['event'], 'shutdown');
      final numbers = [for (final event in wire.events) ?event['seq']];
      expect(numbers, [for (var i = 1; i <= numbers.length; i++) i]);
    });

    test('a client the owner removes hears that it is over', () async {
      final wire = await lab.operator();
      lab.clients.revoke(
        lab.clients.findDevice((await identityOf(1)).deviceId)!.id,
      );
      expect((await wire.closed).$1, 4001);
      final again = await lab.wire();
      final reply = await again.connect(
        identity: await identityOf(1),
        auth: {'deviceToken': 'gone'},
      );
      expect(codeOf(reply), 'AUTH_DEVICE_TOKEN_MISMATCH');
    });

    test('is listed among the connections of the phone', () async {
      await lab.operator();
      final live = lab.gateway.context.connections.all.single;
      expect(live.protocol, 'openclaw');
      expect(live.app, 'gateway-client 2026.12.21');
      expect(live.caller!.principal.surface.name, 'client');
    });
  });
}
