import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import 'fake_gateway.dart';
import 'fake_time.dart';

/// A connection to a [FakeGateway] with time in the hands of the test.
final class Rig {
  Rig._(this.time, this.server, this.connection) {
    connection.frames.listen(frames.add);
    connection.states.listen(states.add);
    connection.serverRequests.listen(requests.add);
  }

  final FakeTime time;
  final FakeGateway server;
  final HermesConnection connection;
  final List<HermesFrame> frames = [];
  final List<HermesConnectionState> states = [];
  final List<ServerRequest> requests = [];

  HermesGateway get gateway => HermesGateway(connection);

  /// Everything that waits for the longest delay a backoff can choose.
  static ReconnectPolicy longestDelays() => ReconnectPolicy(
    foreground: ReconnectBackoff(random: _Highest()),
    background: ReconnectBackoff(
      base: const Duration(seconds: 30),
      cap: const Duration(minutes: 5),
      random: _Highest(),
    ),
  );

  /// Runs [body] and checks that nothing is left behind.
  static Future<void> run(
    Future<void> Function(Rig rig) body, {
    FakeGateway? server,
    DevicePort? device,
    bool needsNetwork = true,
    bool isConnected = true,
  }) async {
    final time = FakeTime();
    final gateway = server ?? FakeGateway();
    await time.run(() async {
      final rig = Rig._(
        time,
        gateway,
        HermesConnection(
          dial: gateway.dial,
          identity: const HermesClientIdentity(version: '2.0.0'),
          device: device,
          needsNetwork: needsNetwork,
          clock: time.clock,
          reconnect: longestDelays(),
        ),
      );
      if (isConnected) {
        rig.connection.start();
        await time.settle();
        expect(rig.connection.state, isA<HermesConnected>());
      }
      await body(rig);
      await rig.connection.close();
      await time.settle();
      expect(time.pending, 0, reason: 'Timers left after close');
    });
    expect(gateway.violations, isEmpty);
  }

  Future<HermesSnapshot> open(String id) async {
    final snapshot = connection.openSession(id);
    await time.settle();
    return snapshot;
  }

  /// Breaks the connection and waits until it is back.
  Future<void> reconnect() async {
    await server.drop();
    await time.settle();
    await time.elapse(const Duration(seconds: 15));
    expect(connection.state, isA<HermesConnected>());
  }

  /// The story of a session: its numbers, and the names of local events.
  List<Object> story(String id) => [
    for (final frame in frames)
      if (frame.sessionId == id) frame.sequence ?? _nameOf(frame),
  ];

  static String _nameOf(HermesFrame frame) => switch (frame.event) {
    SessionSnapshotEvent(isContinuation: true) => 'continue',
    SessionSnapshotEvent(:final snapshot) =>
      'snapshot ${snapshot.messages.length}',
    SessionReplayGapEvent() => 'gap',
    SessionUnavailableEvent(:final reason) => 'unavailable $reason',
    _ => frame.type,
  };
}

/// Always draws the upper end.
final class _Highest implements Random {
  @override
  double nextDouble() => 1;

  @override
  bool nextBool() => true;

  @override
  int nextInt(int max) => max - 1;
}
