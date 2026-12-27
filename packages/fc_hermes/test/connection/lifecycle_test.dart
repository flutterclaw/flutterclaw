import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/fake_gateway.dart';
import '../support/rig.dart';

const _unreachable = HermesFailure(HermesFailureKind.unreachable);

Duration _delay(HermesConnection connection) =>
    (connection.state as HermesRetrying).retryIn;

void main() {
  test('greets with its identity and what it can answer', () async {
    await Rig.run((rig) async {
      final hello = rig.server.paramsOf('client.hello').single;
      final capabilities = hello.object('capabilities')!;
      expect(capabilities['server_requests'], isTrue);
      expect(capabilities['client'], {
        'name': 'flutterclaw',
        'version': '2.0.0',
        'kind': 'mobile',
      });
      expect(rig.connection.isCanonical, isTrue);
      expect(rig.states, [isA<HermesConnecting>(), isA<HermesConnected>()]);
    });
  });

  test('an idle client has no timer', () async {
    await Rig.run((rig) async => expect(rig.time.pending, 0));
  });

  test('delays double up to 15 seconds', () async {
    final server = FakeGateway()
      ..dialFailures.addAll([for (var i = 0; i < 8; i++) _unreachable]);
    await Rig.run(server: server, isConnected: false, (rig) async {
      rig.connection.start();
      final delays = <int>[];
      for (var i = 0; i < 8; i++) {
        await rig.time.settle();
        delays.add(_delay(rig.connection).inMilliseconds);
        await rig.time.elapse(_delay(rig.connection));
      }
      expect(delays, [300, 600, 1200, 2400, 4800, 9600, 15000, 15000]);
      expect(rig.connection.state, isA<HermesConnected>());
    });
  });

  test('only a stable connection starts the delays over', () async {
    await Rig.run((rig) async {
      for (final expected in [300, 600]) {
        await rig.time.elapse(const Duration(seconds: 1));
        await rig.server.drop();
        await rig.time.settle();
        expect(_delay(rig.connection).inMilliseconds, expected);
        await rig.time.elapse(_delay(rig.connection));
      }
      await rig.time.elapse(const Duration(seconds: 5));
      await rig.server.drop();
      await rig.time.settle();
      expect(_delay(rig.connection).inMilliseconds, 300);
    });
  });

  test('a dialer that breaks does not end the attempts', () async {
    final server = FakeGateway()
      ..dialFailures.addAll([
        const CancelledException('Closing'),
        StateError(''),
      ]);
    await Rig.run(server: server, isConnected: false, (rig) async {
      rig.connection.start();
      await rig.time.elapse(const Duration(seconds: 5));
      expect(server.dials, 3);
      expect(rig.connection.state, isA<HermesConnected>());
    });
  });

  test('tries at once when the network changes, never while offline', () async {
    final server = FakeGateway()
      ..dialFailures.addAll([for (var i = 0; i < 7; i++) _unreachable]);
    await Rig.run(server: server, isConnected: false, (rig) async {
      rig.connection.start();
      await rig.time.elapse(const Duration(seconds: 20));
      final dials = server.dials;
      rig.connection.networkChanged(isOnline: false);
      await rig.time.elapse(const Duration(hours: 1));
      expect(rig.connection.state, isA<HermesWaitingForNetwork>());
      expect(server.dials, dials);
      expect(rig.time.pending, 0);
      server.dialFailures.clear();
      rig.connection.networkChanged(isOnline: true);
      await rig.time.settle();
      expect(rig.connection.state, isA<HermesConnected>());
    });
  });

  test('suspended means no socket, no timer, no attempt', () async {
    await Rig.run((rig) async {
      await rig.connection.suspend();
      await rig.time.elapse(const Duration(hours: 1));
      expect(rig.server.isConnected, isFalse);
      expect(rig.server.dials, 1);
      expect(rig.time.pending, 0);
      rig.connection.networkChanged(isOnline: true);
      await rig.time.settle();
      expect(rig.server.dials, 1);
      rig.connection.start();
      await rig.time.settle();
      expect(rig.connection.state, isA<HermesConnected>());
    });
  });

  test('retries in the background are far apart', () async {
    await Rig.run((rig) async {
      rig.connection.isForeground = false;
      await rig.server.drop();
      await rig.time.settle();
      expect(_delay(rig.connection), const Duration(seconds: 30));
      rig.connection.isForeground = true;
      await rig.time.settle();
      expect(rig.connection.state, isA<HermesConnected>());
    });
  });

  test('failures that need the user stop the attempts', () async {
    for (final kind in [
      HermesFailureKind.tls,
      HermesFailureKind.wrongAddress,
      HermesFailureKind.signInNeeded,
      HermesFailureKind.refused,
      HermesFailureKind.serverTooOld,
      HermesFailureKind.redirected,
    ]) {
      final server = FakeGateway()..dialFailures.add(HermesFailure(kind));
      await Rig.run(server: server, isConnected: false, (rig) async {
        rig.connection.start();
        await expectLater(
          rig.connection.whenConnected(),
          throwsA(isA<HermesFailure>().having((f) => f.kind, 'kind', kind)),
        );
        await rig.time.elapse(const Duration(hours: 1));
        expect(server.dials, 1);
        rig.connection.retryNow();
        await rig.time.settle();
        expect(rig.connection.state, isA<HermesConnected>());
      });
    }
  });

  test('close codes say what happened', () async {
    for (final (code, kind) in [
      (1013, HermesFailureKind.serverBusy),
      (4513, HermesFailureKind.serverBusy),
      (1006, HermesFailureKind.connectionLost),
      (1009, HermesFailureKind.protocolError),
    ]) {
      await Rig.run((rig) async {
        await rig.server.drop(code);
        await rig.time.settle();
        final state = rig.connection.state as HermesRetrying;
        expect(state.failure.kind, kind);
        expect(state.failure.closeCode, code);
      });
    }
    await Rig.run((rig) async {
      await rig.server.drop(4403);
      await rig.time.settle();
      expect(
        (rig.connection.state as HermesBlocked).failure.kind,
        HermesFailureKind.refused,
      );
    });
  });

  test('a refused ticket is tried once more, then the user is asked', () async {
    await Rig.run((rig) async {
      await rig.server.drop(4401);
      await rig.time.settle();
      expect(rig.connection.state, isA<HermesConnected>());
      expect(rig.server.dials, 2);
      await rig.server.drop(4401);
      await rig.time.settle();
      expect(
        (rig.connection.state as HermesBlocked).failure.kind,
        HermesFailureKind.signInNeeded,
      );
    });
  });

  test('a server that does not introduce itself is given up', () async {
    final server = FakeGateway()..isSilent = true;
    await Rig.run(server: server, isConnected: false, (rig) async {
      rig.connection.start();
      await rig.time.elapse(const Duration(seconds: 15));
      expect(
        (rig.connection.state as HermesRetrying).failure.kind,
        HermesFailureKind.protocolError,
      );
      expect(server.isConnected, isFalse);
    });
  });

  test('falls back to the older greeting', () async {
    final server = FakeGateway();
    server.handlers['client.hello'] = (_) =>
        throw const RpcError(-32601, 'unknown');
    await Rig.run(server: server, (rig) async {
      expect(server.methods.take(3), [
        'client.hello',
        'client.capabilities',
        'client.capabilities',
      ]);
      expect(server.paramsOf('client.capabilities').first, {
        'server_requests': true,
      });
    });
  });

  test('closing during the handshake leaves nothing behind', () async {
    final server = FakeGateway()..isSilent = true;
    await Rig.run(server: server, isConnected: false, (rig) async {
      rig.connection.start();
      await rig.time.settle();
      await rig.connection.close();
      await rig.time.settle();
      expect(server.isConnected, isFalse);
      expect(rig.states.last, isA<HermesClosed>());
      rig.connection.start();
      expect(rig.connection.state, isA<HermesClosed>());
    });
  });

  test('a socket that opens after suspend is closed', () async {
    final server = FakeGateway();
    final gate = Completer<void>();
    final connection = HermesConnection(
      dial: (cancel) async {
        await gate.future;
        return server.dial(cancel);
      },
      identity: const HermesClientIdentity(version: '1'),
    )..start();
    await connection.suspend();
    gate.complete();
    await pumpEventQueue();
    expect(server.isConnected, isFalse);
    expect(connection.state, isA<HermesDisconnected>());
    await connection.close();
  });

  group('heartbeat', () {
    test('pings only while somebody is watching', () async {
      final server = FakeGateway(hasHeartbeat: true);
      await Rig.run(server: server, (rig) async {
        await rig.time.elapse(const Duration(seconds: 46));
        expect(server.pings, 3);
        rig.connection.isAttentive = false;
        await rig.time.elapse(const Duration(minutes: 10));
        expect(server.pings, 3);
        expect(rig.time.untilNext, isNot(const Duration(seconds: 15)));
      });
    });

    test('a silent server is given up after 45 seconds', () async {
      final server = FakeGateway(hasHeartbeat: true)..answersPings = false;
      await Rig.run(server: server, (rig) async {
        await rig.time.elapse(const Duration(seconds: 44));
        expect(rig.connection.state, isA<HermesConnected>());
        await rig.time.elapse(const Duration(seconds: 1));
        expect(rig.connection.state, isA<HermesRetrying>());
        expect(server.isConnected, isFalse);
      });
    });

    test('a phone that slept grants one more ping', () async {
      final server = FakeGateway(hasHeartbeat: true);
      await Rig.run(server: server, (rig) async {
        // Timers do not run during sleep, but the clock does.
        rig.time.clock.advance(const Duration(minutes: 20));
        await rig.time.elapse(Duration.zero);
        expect(rig.connection.state, isA<HermesConnected>());
        await rig.time.elapse(const Duration(seconds: 15));
        expect(rig.connection.state, isA<HermesConnected>());
        expect(server.dials, 1);
      });
    });

    test('a new network makes a dead socket obvious in 5 seconds', () async {
      final server = FakeGateway(hasHeartbeat: true)..answersPings = false;
      await Rig.run(server: server, (rig) async {
        await rig.time.elapse(const Duration(seconds: 6));
        rig.connection.networkChanged(isOnline: true);
        await rig.time.elapse(const Duration(seconds: 5));
        expect(rig.connection.state, isA<HermesRetrying>());
        await rig.time.elapse(const Duration(milliseconds: 300));
        expect(rig.connection.state, isA<HermesConnected>());
      });
    });
  });

  group('calls', () {
    test('without a connection fail with the reason', () async {
      final server = FakeGateway()..dialFailures.add(_unreachable);
      await Rig.run(server: server, isConnected: false, (rig) async {
        rig.connection.start();
        await rig.time.settle();
        await expectLater(
          rig.gateway.catalog.profiles(),
          throwsA(
            isA<HermesFailure>().having(
              (f) => f.kind,
              'kind',
              HermesFailureKind.unreachable,
            ),
          ),
        );
      });
    });

    test('that wait when the connection breaks end at once', () async {
      final server = FakeGateway();
      server.handlers['profiles.list'] = (_) => Completer<Object?>().future;
      await Rig.run(server: server, (rig) async {
        final call = expectLater(
          rig.gateway.catalog.profiles(),
          throwsA(isA<HermesFailure>()),
        );
        await rig.time.settle();
        await server.drop();
        await call;
      });
    });

    test('can be cancelled', () async {
      final server = FakeGateway();
      server.handlers['profiles.list'] = (_) => Completer<Object?>().future;
      await Rig.run(server: server, (rig) async {
        final token = CancelToken();
        final call = expectLater(
          rig.connection.call('profiles.list', cancel: token),
          throwsA(isA<CancelledException>()),
        );
        token.cancel();
        await call;
        // The timeout of the abandoned request may still be armed.
        await server.drop();
      });
    });
  });
}
