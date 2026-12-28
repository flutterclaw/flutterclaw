import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/auth/client_record.dart';
import 'package:fc_gateway/src/hermes/wire/hermes_connection.dart';
import 'package:fc_gateway/src/hermes/wire/hermes_hub.dart';
import 'package:fc_gateway/src/hermes/wire/method_table.dart';
import 'package:fc_gateway/src/server/request.dart';
import 'package:test/test.dart';

import '../../support/hermes_lab.dart';

void main() {
  late Lab lab;
  setUp(() async => lab = await Lab.open());

  Future<JsonMap> answerTo(Talk client, Object? frame) async {
    final before = client.frames.length;
    if (frame is String) {
      client.socket.send(frame);
    } else {
      client.send(frame);
    }
    // A call that is answered after everything before it.
    await client.call('ping');
    return client.frames[before];
  }

  test('the first frame says who answers', () async {
    final client = await lab.connect();
    final ready = client.events.first;
    expect(client.frames, hasLength(1));
    expect(ready.type, 'gateway.ready');
    expect(ready.payload.str('skin_etag'), isNotEmpty);
    expect(ready.payload.str('skin_profile'), 'default');
    expect(ready.payload['profile_skins'], isEmpty);
    expect(ready.sessionId, anyOf(isNull, isEmpty));
  });

  group('JSON-RPC', () {
    late Talk client;
    setUp(() async => client = await lab.connect());

    for (final id in <Object?>[7, 'seven', 1.5, null, true]) {
      test('gives the id $id back', () async {
        final answer = await answerTo(client, {
          'jsonrpc': '2.0',
          'id': id,
          'method': 'ping',
        });
        expect(answer, {
          'jsonrpc': '2.0',
          'id': id,
          'result': {'pong': true},
        });
      });
    }

    test('does without the version and takes empty lists as params', () async {
      for (final params in <Object?>[null, const <Object?>[]]) {
        final answer = await answerTo(client, {
          'id': 1,
          'method': 'ping',
          'params': params,
        });
        expect(answer['result'], {'pong': true});
      }
    });

    test('refuses other params', () async {
      for (final params in <Object?>[
        [1],
        'text',
        5,
      ]) {
        final answer = await answerTo(client, {
          'id': 'x',
          'method': 'ping',
          'params': params,
        });
        expect(answer.object('error')!['code'], 4001);
        expect(answer.object('error')!['message'], 'invalid_params');
      }
    });

    test('answers what is no JSON, no object and no request', () async {
      final broken = await answerTo(client, '{"id": 1, ');
      expect(broken['id'], isNull);
      expect(broken.object('error')!['code'], -32700);
      for (final frame in ['[1]', '"text"', '{"id":1}', '{"method":5}']) {
        final answer = await answerTo(client, frame);
        expect(answer.object('error')!['code'], -32600, reason: frame);
      }
    });

    test('names a method it does not have', () async {
      final refused = await client.refusalOf('kanban.fly', {'a': 1});
      expect(refused.code, -32601);
      expect(
        refused.message,
        'unknown method: kanban.fly — not available on this Hermes backend',
      );
      expect(refused.data, {'reason': 'unknown_method'});
    });

    test('says nothing to an answer nobody waits for', () async {
      final answer = await answerTo(client, {
        'jsonrpc': '2.0',
        'id': 'srq-000000000000',
        'result': <String, Object?>{},
      });
      expect(answer['result'], {'pong': true});
    });

    test('a defect is an internal error without its text', () async {
      await lab.phone.runtime.close();
      final refused = await client.refusalOf('session.create', {
        'source': 'tui',
      });
      expect(refused.message, isNot(contains('Exception')));
      expect(refused.message, isNot(contains('#0')));
    });
  });

  test('calls are answered as they finish, those of a session in order, and a '
      'stop overtakes', () async {
    final client = await lab.connect();
    final id = await client.create();
    lab.model.says('One.');
    await client.ask(id, 'one');
    final waiting = lab.model.waits(first: 'Two');
    final running = await client.submit(id, 'two');
    await waiting.reached;
    final done = <String>[];
    final slow = lab
        .change(client, id, 'rename', {'title': 'New'})
        .then((_) => done.add('rename'));
    final next = client
        .request('session.history', {'session_id': id})
        .then((_) => done.add('history'));
    final stop = client
        .request('session.interrupt', {
          'session_id': id,
          'execution_generation': 2,
        })
        .then((_) => done.add('stop'));
    await Future.wait([slow, next, stop]);
    expect(done.indexOf('rename'), lessThan(done.indexOf('history')));
    expect((await client.endOf(running)).payload['outcome'], 'cancelled');
  });

  test('greets with what the client can do and what it missed', () async {
    final client = await lab.connect();
    final hello = await client.call('client.hello', {
      'capabilities': {
        'server_requests': true,
        'client': {
          'name': 'hermes-desktop',
          'version': '1.0',
          'kind': 'desktop',
        },
      },
      'watermarks': <String, Object?>{},
    });
    expect(hello.object('capabilities_result')!['server_requests'], [
      'clarify',
    ]);
    expect(hello['per_session_replay'], isEmpty);
    expect(hello['open_requests'], isEmpty);
    expect(lab.context.connections.all.single.app, 'hermes-desktop 1.0');
    final refused = await client.refusalOf('client.hello', {
      'capabilities': {
        'client': {'name': 'Bad Name'},
      },
    });
    expect(refused.reason, 'invalid_params');
    expect(refused.data['field'], 'capabilities.client');
  });

  test('describes itself truthfully', () async {
    final client = await lab.connect();
    final about = await client.call('runtime.describe');
    expect(about['profile_id'], 'default');
    expect(about['capabilities'], contains('event-replay-v1'));
    expect(
      about.object('session_create')!['sources'],
      containsAll(<String>['cli', 'tui', 'gui']),
    );
  });

  test('a client the owner removes is signed out', () async {
    final caller = lab.guest();
    final client = await lab.connect(caller: caller);
    lab.context.connections.signOut(caller.client!.id);
    final closed = await client.socket.done;
    expect(closed.code, 4401);
    expect(closed.reason, 'Signed out');
    expect(lab.context.connections.all, isEmpty);
  });

  test('a client that lost its access is noticed with its next call', () async {
    final caller = lab.guest();
    final client = await lab.connect(caller: caller);
    lab.context.clients.revoke(caller.client!.id);
    client.send({'id': 1, 'method': 'ping'});
    expect((await client.socket.done).code, 4401);
    expect(client.frames, hasLength(1));
  });

  test('the end of the gateway ends the connection', () async {
    final client = await lab.connect();
    await lab.module.close();
    // The code that Hermes itself ends with, and that makes clients come back.
    expect('${await client.socket.done}', '1012 service restart');
  });

  test('a client that asks faster than it gets answers is dropped', () async {
    final never = Completer<Object?>();
    final hub = HermesHub(
      lab.context,
      MethodTable(lab.context)
        ..add('slow', required: const {}, handler: (_) => never.future),
    );
    addTearDown(hub.close);
    final pair = MessageSocketPair();
    hub.connect(pair.server, Caller.app, peer: Peer.thisApp);
    for (var i = 0; i <= HermesConnection.maxOpenRequests; i++) {
      pair.client.send('{"id": $i, "method": "slow"}');
    }
    expect((await pair.client.done).code, 1008);
    expect(lab.context.connections.all, isEmpty);
  });

  test('a guest without rights cannot approve or administer', () async {
    final client = await lab.connect(caller: lab.guest(canApprove: false));
    final id = await client.create();
    lab.addMailTool();
    lab.model.calls('send_mail', {'to': 'Ben'});
    await client.submit(id, 'Write to Ben');
    final asked = await client.event('approval.request');
    final refused = await client.refusalOf('approval.respond', {
      'session_id': id,
      'execution_generation': 1,
      'prompt_id': asked.payload['prompt_id'],
      'choice': 'once',
    });
    expect(refused.reason, 'permission_denied');
  });
}
