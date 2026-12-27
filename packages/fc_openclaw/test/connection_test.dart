import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/setup.dart';

void main() {
  late Bench bench;
  late FakeGateway gateway;
  late FakeTime time;

  setUp(() async {
    bench = await Bench.create();
    gateway = bench.gateway;
    time = bench.time;
  });

  Future<OpenClawConnection> ready([OpenClawConnection? made]) async {
    final connection = made ?? bench.connection();
    addTearDown(connection.close);
    connection.start();
    await settle();
    expect(connection.status, isA<ConnectionReady>());
    return connection;
  }

  group('requests', () {
    test('match answers that arrive out of order', () async {
      gateway.methods['slow'] = (_, _) => noAnswer;
      gateway.methods['fast'] = (_, _) => {'n': 2};
      final connection = await ready();
      final slow = connection.request('slow');
      expect(await connection.request('fast'), {'n': 2});
      gateway.peer.respond(gateway.peer.requests.last.id, {'n': 99});
      final slowId = gateway.peer.requests
          .firstWhere((r) => r.method == 'slow')
          .id;
      gateway.peer.respond(slowId, {'n': 1});
      expect(await slow, {'n': 1});
    });

    test('carry no params key when there are none', () async {
      expect(jsonDecode(encodeRequest(id: '1', method: 'health')), {
        'type': 'req',
        'id': '1',
        'method': 'health',
      });
    });

    test('report the error of the gateway', () async {
      gateway.methods['config.set'] = (_, _) => throw const Refusal(
        'FORBIDDEN',
        'missing scope: operator.admin',
        details: {'code': 'MISSING_SCOPE', 'missingScope': 'operator.admin'},
      );
      final connection = await ready();
      await expectLater(
        connection.request('config.set'),
        throwsA(
          isA<GatewayRejected>().having(
            (e) => e.error.missingScope,
            'missingScope',
            'operator.admin',
          ),
        ),
      );
    });

    test('time out, and a late answer does no harm', () async {
      gateway.methods['slow'] = (_, _) => noAnswer;
      final connection = await ready();
      final failure = expectLater(
        connection.request('slow', timeout: const Duration(seconds: 3)),
        throwsA(isA<GatewayTimeout>()),
      );
      await time.advance(const Duration(seconds: 3));
      await failure;
      gateway.peer.respond(gateway.peer.requests.last.id, {});
      await settle();
      expect(connection.status, isA<ConnectionReady>());
    });

    test('are repeated while the gateway is starting', () async {
      const starting = Refusal(
        'UNAVAILABLE',
        'x unavailable during gateway startup',
        retryable: true,
        retryAfterMs: 500,
        details: {'reason': 'startup-sidecars', 'method': 'x'},
      );
      var calls = 0;
      gateway.methods['x'] = (_, _) => ++calls < 3 ? throw starting : {'a': 1};
      final connection = await ready();
      final answer = connection.request('x');
      await time.advance(const Duration(milliseconds: 999));
      expect(calls, 2);
      await time.advance(const Duration(milliseconds: 1));
      expect(await answer, {'a': 1});

      // Between two attempts the request is known not to have been carried
      // out, which allows the caller to send it again.
      gateway.methods['x'] = (_, _) => throw starting;
      final armed = time.armed;
      final failure = expectLater(
        connection.request('x'),
        throwsA(isA<NotConnected>().having((e) => e.wasSent, 'sent', false)),
      );
      await settle();
      expect(time.armed, armed + 2);
      await gateway.peer.close(1012);
      await failure;
    });

    test('stop waiting at once when cancelled', () async {
      gateway.methods['slow'] = (_, _) => noAnswer;
      final connection = await ready();
      final cancel = CancelToken();
      final failure = expectLater(
        connection.request('slow', cancel: cancel),
        throwsA(isA<CancelledException>()),
      );
      cancel.cancel('user');
      await failure;
    });

    test('hand out both answers of a method that answers twice', () async {
      gateway.methods['agent'] = (_, peer) => {
        'status': 'accepted',
        'runId': 'r1',
      };
      final connection = await ready();
      final accepted = <JsonMap>[];
      final result = connection.requestValue('agent', onAccepted: accepted.add);
      await settle();
      expect(accepted.single['runId'], 'r1');
      // The first timeout no longer applies.
      await time.advance(const Duration(seconds: 50));
      gateway.peer.respond(gateway.peer.requests.last.id, {
        'status': 'ok',
        'summary': 'completed',
      });
      expect(await result, containsPair('summary', 'completed'));
    });

    test('are not repeated once they were accepted', () async {
      gateway.methods['agent'] = (_, _) => {'status': 'accepted'};
      final connection = await ready();
      final result = connection.requestValue(
        'agent',
        onAccepted: (_) {},
        isIdempotent: true,
      );
      await settle();
      gateway.peer.refuse(
        gateway.peer.requests.last.id,
        const Refusal('UNAVAILABLE', 'model overloaded', retryable: true),
      );
      await expectLater(result, throwsA(isA<GatewayRejected>()));
      await time.advance(const Duration(seconds: 5));
      expect(gateway.peer.paramsOf('agent'), hasLength(1));
    });

    test('fail when they are larger than the gateway accepts', () async {
      final connection = await ready();
      await expectLater(
        connection.request('chat.send', params: {'message': 'x' * 100001}),
        throwsA(isA<RequestTooLarge>()),
      );
      expect(gateway.peer.paramsOf('chat.send'), isEmpty);
    });

    test('tell whether they had left when the connection ends', () async {
      gateway.methods['slow'] = (_, _) => noAnswer;
      final connection = await ready();
      final sent = expectLater(
        connection.request('slow'),
        throwsA(isA<NotConnected>().having((e) => e.wasSent, 'wasSent', true)),
      );
      await settle();
      await gateway.peer.close(1006);
      await sent;
      await expectLater(
        connection.request('slow'),
        throwsA(isA<NotConnected>().having((e) => e.wasSent, 'wasSent', false)),
      );
    });
  });

  group('keepalive', () {
    test('drops a gateway that is silent for two ticks', () async {
      final connection = await ready();
      await time.advance(const Duration(seconds: 59));
      expect(gateway.peer.isOpen, isTrue);
      final silent = gateway.peer;
      await time.advance(const Duration(seconds: 1));
      expect(silent.closedWith!.code, 4000);
      expect(silent.closedWith!.reason, 'tick timeout');
      await time.advance(const Duration(seconds: 1));
      expect(gateway.peers, hasLength(2));
      expect(connection.status, isA<ConnectionReady>());
    });

    test('is satisfied by ticks, with a single timer', () async {
      final connection = await ready();
      for (var i = 0; i < 20; i++) {
        await time.advance(const Duration(seconds: 30));
        gateway.peer.broadcast('tick', {'ts': 1});
      }
      expect(gateway.peers, hasLength(1));
      expect(time.armed, 1);
      await connection.close();
      expect(time.armed, 0);
    });

    test('checks an open connection after the network changed', () async {
      gateway.methods['health.ping'] = (_, _) => noAnswer;
      final connection = await ready();
      connection.networkChanged(online: true);
      await settle();
      expect(gateway.peer.paramsOf('health.ping'), hasLength(1));
      await time.advance(const Duration(seconds: 6));
      expect(gateway.peers.first.isOpen, isFalse);
      expect(gateway.peers, hasLength(2));
    });

    test('takes any answer as a sign of life', () async {
      final connection = await ready();
      connection.resume();
      await time.advance(const Duration(seconds: 6));
      expect(gateway.peers, hasLength(1));
    });
  });

  group('events', () {
    test('that overtake the welcome are held back until it is known', () async {
      gateway.onConnect = (params) {
        gateway.peer.event('voicewake.changed', {'triggers': <String>[]});
        return {'role': 'operator', 'scopes': <String>[]};
      };
      final connection = bench.connection();
      addTearDown(connection.close);
      final seen = <String>[];
      connection.statusChanges.listen((s) => seen.add('${s.runtimeType}'));
      connection.events.listen((e) => seen.add(e.event.name));
      connection.start();
      await settle();
      expect(seen, [
        'ConnectionOpening',
        'ConnectionReady',
        'voicewake.changed',
      ]);
    });

    test('a gap delivers the end of a run and starts over', () async {
      final connection = await ready();
      final seen = <LinkEvent>[];
      connection.events.listen(seen.add);
      gateway.peer
        ..broadcast('chat', {'state': 'delta'})
        ..broadcast('chat', {'state': 'final'}, skip: 3)
        ..broadcast('chat', {'state': 'delta'});
      final broken = gateway.peer;
      await settle();
      expect(seen.map((e) => e.event.data['state']), ['delta', 'final']);
      expect(broken.closedWith!.reason, 'event sequence gap');
      expect(
        connection.status,
        isA<ConnectionWaiting>().having(
          (s) => s.cause,
          'cause',
          DisconnectCause.eventsLost,
        ),
      );
      await time.advance(const Duration(seconds: 1));
      final status = connection.status as ConnectionReady;
      expect(status.epoch, 2);
      expect(status.isReconnection, isTrue);
      // The new connection counts from the start again.
      gateway.peer.broadcast('chat', {'state': 'delta'});
      await settle();
      expect(seen.last.epoch, 2);
      expect(gateway.peer.isOpen, isTrue);
    });
  });

  test('close ends everything', () async {
    final connection = await ready();
    final done = expectLater(connection.statusChanges, emitsThrough(emitsDone));
    await connection.close();
    await done;
    expect(gateway.peer.closedWith!.code, 1000);
    expect(connection.status, isA<ConnectionIdle>());
    expect(time.armed, 0);
    expect(connection.start, throwsStateError);
  });

  test('scopes cover each other as on the gateway', () {
    const read = OperatorScope.read;
    const write = OperatorScope.write;
    const admin = OperatorScope.admin;
    bool covers(String granted, String scope) =>
        OperatorScope.covers([granted], scope);

    expect(covers(write, read), isTrue);
    expect(covers(read, write), isFalse);
    expect(covers(admin, OperatorScope.approvals), isTrue);
    expect(covers(write, OperatorScope.approvals), isFalse);
    expect(covers(write, 'operator.sessions.write'), isTrue);
    expect(covers(read, 'operator.sessions.read'), isTrue);
    expect(covers(read, 'operator.sessions.write'), isFalse);
    expect(covers('operator.sessions.write', read), isFalse);
    // Scopes of other roles are not the operator's to give.
    expect(covers(admin, 'node.exec'), isFalse);
  });
}
