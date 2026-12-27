import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/setup.dart';

void main() {
  late Bench bench;
  late FakeGateway gateway;
  late FakeTime time;
  late OpenClawConnection connection;

  setUp(() async {
    bench = await Bench.create();
    gateway = bench.gateway;
    time = bench.time;
    connection = bench.connection();
    addTearDown(connection.close);
  });

  Future<void> start() async {
    connection.start();
    await settle();
  }

  Duration waitOf(ConnectionStatus status) =>
      (status as ConnectionWaiting).retryAt.difference(time.clock.now());

  test('waits longer after each failure, up to 15 seconds', () async {
    gateway.isDown = true;
    await start();
    final waits = <int>[];
    for (var i = 0; i < 8; i++) {
      final wait = waitOf(connection.status);
      waits.add(wait.inMilliseconds);
      await time.advance(wait);
    }
    expect(waits, [300, 600, 1200, 2400, 4800, 9600, 15000, 15000]);
  });

  test('uses the whole range below the ceiling', () async {
    gateway.isDown = true;
    final other = bench.connection(random: const FixedRandom(0.5));
    addTearDown(other.close);
    other.start();
    await settle();
    expect(waitOf(other.status), const Duration(milliseconds: 150));
  });

  test('a connection that dies early does not reset the delay', () async {
    await start();
    for (final expected in [300, 600, 1200]) {
      await time.advance(const Duration(seconds: 4));
      await gateway.peer.close(1006);
      await settle();
      expect(waitOf(connection.status).inMilliseconds, expected);
      await time.advance(waitOf(connection.status));
      expect(connection.status, isA<ConnectionReady>());
    }
    await time.advance(const Duration(seconds: 5));
    await gateway.peer.close(1006);
    await settle();
    expect(waitOf(connection.status).inMilliseconds, 300);
  });

  test('reports a restart until the gateway is back', () async {
    await start();
    gateway.peer.broadcast('shutdown', {
      'reason': 'service restart',
      'restartExpectedMs': 1500,
    });
    await gateway.peer.close(1012, 'service restart');
    gateway.isDown = true;
    await settle();
    final first = connection.status as ConnectionWaiting;
    expect(first.cause, DisconnectCause.gatewayRestarting);
    expect(waitOf(first), const Duration(milliseconds: 1500));
    await time.advance(const Duration(seconds: 2));
    expect(
      (connection.status as ConnectionWaiting).cause,
      DisconnectCause.gatewayRestarting,
    );
    gateway.isDown = false;
    await time.advance(const Duration(seconds: 15));
    expect(connection.status, isA<ConnectionReady>());
  });

  test('honors the delay a starting gateway asks for', () async {
    gateway.onConnect = (_) => throw const Refusal(
      'UNAVAILABLE',
      'gateway starting',
      retryable: true,
      retryAfterMs: 5000,
    );
    await start();
    expect(waitOf(connection.status), const Duration(seconds: 5));
    expect(
      (connection.status as ConnectionWaiting).cause,
      DisconnectCause.gatewayStarting,
    );
  });

  test('gives up on a gateway that never sends its challenge', () async {
    gateway.isSilent = true;
    await start();
    await time.advance(const Duration(seconds: 6));
    expect(
      (connection.status as ConnectionWaiting).cause,
      DisconnectCause.timedOut,
    );
    expect(gateway.peer.isOpen, isFalse);
  });

  test('a network change retries at once from the shortest delay', () async {
    gateway.isDown = true;
    await start();
    for (var i = 0; i < 6; i++) {
      await time.advance(waitOf(connection.status));
    }
    final before = gateway.dialed.length;
    connection.networkChanged(online: true);
    await settle();
    expect(gateway.dialed, hasLength(before + 1));
    expect(waitOf(connection.status).inMilliseconds, 300);
  });

  test('does nothing while offline, except for its own phone', () async {
    final remote = bench.connection(addresses: ['wss://gw.example:443']);
    addTearDown(remote.close);
    remote
      ..networkChanged(online: false)
      ..start();
    connection
      ..networkChanged(online: false)
      ..start();
    await time.advance(const Duration(minutes: 10));
    expect(
      remote.status,
      isA<ConnectionPaused>().having(
        (s) => s.reason,
        'reason',
        PauseReason.offline,
      ),
    );
    expect(gateway.dialed.map((u) => u.host), everyElement('127.0.0.1'));
    remote.networkChanged(online: true);
    await settle();
    expect(remote.status, isA<ConnectionReady>());
  });

  test('is quiet while suspended and returns at once', () async {
    await start();
    connection.suspend();
    await settle();
    expect(gateway.peer.isOpen, isFalse);
    expect(time.armed, 0);
    await time.advance(const Duration(hours: 1));
    expect(gateway.peers, hasLength(1));
    connection.resume();
    await settle();
    expect(connection.status, isA<ConnectionReady>());
    expect(gateway.peers, hasLength(2));
  });

  test('suspending during an attempt stops it', () async {
    gateway.isSilent = true;
    await start();
    connection.suspend();
    await settle();
    expect(connection.status, isA<ConnectionPaused>());
    expect(gateway.peer.isOpen, isFalse);
    expect(time.armed, 0);
  });

  test('tries every address of the gateway before it waits', () async {
    gateway.isDown = true;
    final many = bench.connection(
      addresses: ['ws://192.168.1.5:18789', 'wss://gw.example'],
    );
    addTearDown(many.close);
    many.start();
    await settle();
    expect(gateway.dialed.map((u) => u.host), ['192.168.1.5', 'gw.example']);
    expect(waitOf(many.status).inMilliseconds, 300);
  });

  test('never sends tokens in clear text to a public address', () async {
    final unsafe = bench.connection(addresses: ['ws://gw.example']);
    addTearDown(unsafe.close);
    unsafe.start();
    await settle();
    expect(gateway.dialed, isEmpty);
    expect((unsafe.status as ConnectionBlocked).problem, isA<UnsafeAddress>());
  });

  test('a new profile takes effect on a new connection', () async {
    await start();
    connection.useProfile(const OperatorProfile(scopes: ['operator.read']));
    await settle();
    expect(gateway.peers, hasLength(2));
    expect(gateway.peer.connectParams!['scopes'], ['operator.read']);
    expect(
      () => connection.useProfile(const NodeProfile(caps: [], commands: [])),
      throwsArgumentError,
    );
  });
}
