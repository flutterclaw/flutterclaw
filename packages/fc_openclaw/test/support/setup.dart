import 'dart:math';

import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'fake_gateway.dart';
import 'fake_time.dart';

final android = ClientIdentity.android(
  appVersion: '2.0.0',
  deviceName: 'Test Pixel',
  osVersion: '16',
);

/// A connection, its gateway and the time it lives in.
final class Bench {
  Bench._(this.gateway, this.time, this.secrets, this.identity);

  /// Fails the test at its end if a request did not fit the gateway's schemas.
  static Future<Bench> create() async {
    final time = FakeTime();
    final gateway = FakeGateway(time.clock);
    addTearDown(() => expect(gateway.schemaProblems, isEmpty));
    return Bench._(
      gateway,
      time,
      MemorySecretStore(),
      await DeviceIdentity.fromSeed(List.generate(32, (i) => i)),
    );
  }

  final FakeGateway gateway;
  final FakeTime time;
  final MemorySecretStore secrets;
  final DeviceIdentity identity;

  DeviceTokenStore get tokens => DeviceTokenStore(secrets);

  OpenClawConnection connection({
    ConnectProfile profile = const OperatorProfile(),
    GatewayCredential? credential = const SharedToken('shared'),
    List<String> addresses = const ['ws://127.0.0.1:18789'],
    Random? random,
    SecretStore? secrets,
  }) => OpenClawConnection(
    target: GatewayTarget(
      id: 'gw',
      addresses: addresses.map(GatewayAddress.parse),
    ),
    identity: identity,
    client: android,
    profile: profile,
    tokens: secrets == null ? tokens : DeviceTokenStore(secrets),
    credential: credential,
    connector: gateway.connect,
    clock: time.clock,
    timers: time.timer,
    random: random ?? const FixedRandom(1),
  );
}

/// Always the same share of the possible range; 1 makes every random delay its
/// ceiling.
final class FixedRandom implements Random {
  const FixedRandom(this.value);

  final double value;

  @override
  bool nextBool() => value >= 0.5;

  @override
  double nextDouble() => value;

  @override
  int nextInt(int max) => (value * (max - 1)).floor();
}
