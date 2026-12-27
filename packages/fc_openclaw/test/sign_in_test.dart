import 'dart:async';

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

  Future<OpenClawConnection> start(OpenClawConnection connection) async {
    addTearDown(connection.close);
    connection.start();
    await settle();
    return connection;
  }

  Object? authOf(FakePeer peer) => peer.connectParams?['auth'];

  Future<DeviceToken?> stored(String role) => bench.tokens.read(
    gatewayId: 'gw',
    deviceId: bench.identity.deviceId,
    role: role,
  );

  Future<void> store(String role, DeviceToken token) => bench.tokens.write(
    token,
    gatewayId: 'gw',
    deviceId: bench.identity.deviceId,
    role: role,
  );

  ConnectProblem problemOf(OpenClawConnection connection) =>
      (connection.status as ConnectionBlocked).problem;

  Never refuse(String code, {JsonMap details = const {}, int? retryAfterMs}) =>
      throw Refusal(
        'INVALID_REQUEST',
        'refused',
        details: {'code': code, ...details},
        retryAfterMs: retryAfterMs,
      );

  test('a setup code yields the tokens of both roles', () async {
    gateway.onConnect = (params) => {
      'role': 'node',
      'scopes': <String>[],
      'method': 'bootstrap-token',
      'deviceToken': 'node-token',
      'issuedAtMs': 5,
      'deviceTokens': [
        {
          'deviceToken': 'op-token',
          'role': 'operator',
          'scopes': ['operator.read', 'operator.write'],
          'issuedAtMs': 5,
        },
      ],
    };
    final node = await start(
      bench.connection(
        profile: const NodeProfile(caps: ['device'], commands: ['device.info']),
        credential: const BootstrapToken('once'),
      ),
    );
    expect(node.status, isA<ConnectionReady>());
    expect(authOf(gateway.peer), {'bootstrapToken': 'once'});
    expect((await stored('node'))!.value, 'node-token');

    gateway.onConnect = (params) => {'role': params['role']};
    await gateway.peer.close(1006);
    await time.advance(const Duration(seconds: 1));
    expect(authOf(gateway.peer), {'deviceToken': 'node-token'});

    // The token does not cover approvals, so the request leaves them out
    // instead of failing.
    await start(bench.connection(credential: null));
    expect(authOf(gateway.peer), {'deviceToken': 'op-token'});
    expect(gateway.peer.connectParams!['scopes'], [
      'operator.read',
      'operator.write',
    ]);
  });

  group('a setup code is not wasted, as it works only once,', () {
    late OpenClawConnection connection;

    Future<void> pairDuring(void Function() disturbance) async {
      var wasUsed = false;
      gateway.onConnect = (params) {
        if (params.object('auth')?.text('bootstrapToken') == null) {
          return {'role': 'operator'};
        }
        if (wasUsed) refuse('AUTH_BOOTSTRAP_TOKEN_INVALID');
        wasUsed = true;
        // Now the code is spent, and the token is on its way.
        disturbance();
        return {'role': 'operator', 'deviceToken': 'tok'};
      };
      connection = bench.connection(credential: const BootstrapToken('once'));
      await start(connection);
    }

    test('when the network changes', () async {
      await pairDuring(() => connection.networkChanged(online: true));
      expect(connection.status, isA<ConnectionReady>());
      expect((await stored('operator'))!.value, 'tok');
      // How this connection ends still counts.
      await gateway.peer.close(4001, 'device removed');
      await settle();
      expect(problemOf(connection), isA<DeviceRemoved>());
    });

    test('when a permission changes', () async {
      await pairDuring(
        () => connection.useProfile(
          const OperatorProfile(scopes: [OperatorScope.read]),
        ),
      );
      expect(connection.status, isA<ConnectionReady>());
      expect(authOf(gateway.peer), {'deviceToken': 'tok'});
      expect(gateway.peer.connectParams!['scopes'], [OperatorScope.read]);
    });

    test('when the gateway takes its time', () async {
      final delay = Completer<void>();
      gateway.welcomeAfter = delay.future;
      await pairDuring(() {});
      await time.advance(const Duration(seconds: 28));
      delay.complete();
      await settle();
      expect(gateway.peers, hasLength(1));
      expect(connection.status, isA<ConnectionReady>());
      expect((await stored('operator'))!.value, 'tok');
    });

    test('when the app goes to the background', () async {
      await pairDuring(() => connection.suspend());
      expect(connection.status, isA<ConnectionPaused>());
      expect(gateway.peer.isOpen, isFalse);
      connection.resume();
      await settle();
      expect(connection.status, isA<ConnectionReady>());
      expect(authOf(gateway.peer), {'deviceToken': 'tok'});
    });
  });

  test('stores a token that the gateway rotated', () async {
    var issued = 'first';
    gateway.onConnect = (params) => {
      'role': 'operator',
      'scopes': params['scopes'],
      'deviceToken': issued,
    };
    final connection = await start(bench.connection());
    expect((await stored('operator'))!.value, 'first');
    issued = 'second';
    connection.retryNow();
    await gateway.peer.close(4001, 'gateway auth changed');
    await time.advance(const Duration(seconds: 1));
    expect(authOf(gateway.peers[1]), {'deviceToken': 'first'});
    expect((await stored('operator'))!.value, 'second');
  });

  test('sends one credential only, and signs what it sends', () async {
    await start(bench.connection(credential: const SharedPassword('pw')));
    expect(authOf(gateway.peer), {'password': 'pw'});
    final device = gateway.peer.connectParams!.object('device')!;
    expect(device['nonce'], 'nonce-0');
    // The gateway's clock counts, not the phone's.
    expect(device['signedAt'], gateway.nowMs);
    expect(
      device['signature'],
      await bench.identity.sign(
        SignedConnect(
          deviceId: bench.identity.deviceId,
          clientId: 'openclaw-android',
          clientMode: 'ui',
          role: 'operator',
          scopes: OperatorScope.chat,
          signedAtMs: gateway.nowMs,
          token: '',
          nonce: 'nonce-0',
          platform: 'android',
          deviceFamily: 'Android',
        ).v3,
      ),
    );
  });

  group('pairing', () {
    test('shows the request and connects once it is approved', () async {
      var approved = false;
      gateway.onConnect = (params) {
        if (approved) return {'role': 'operator', 'scopes': params['scopes']};
        throw const Refusal(
          'NOT_PAIRED',
          'pairing required: device is not approved yet',
          details: {
            'code': 'PAIRING_REQUIRED',
            'reason': 'not-paired',
            'requestId': 'req-1',
            'requestedScopes': ['operator.read'],
            'remediationHint': 'Approve this device.',
          },
        );
      };
      final connection = bench.connection();
      final statuses = <Type>[];
      connection.statusChanges.listen((s) => statuses.add(s.runtimeType));
      await start(connection);
      final problem = problemOf(connection) as PairingRequired;
      expect(problem.requestId, 'req-1');
      expect(problem.kind, PairingKind.newDevice);
      expect(problem.requestedScopes, ['operator.read']);

      await time.advance(const Duration(seconds: 20));
      expect(gateway.peers.length, inInclusiveRange(3, 5));
      approved = true;
      await time.advance(const Duration(seconds: 8));
      expect(connection.status, isA<ConnectionReady>());
      expect(statuses.first, ConnectionOpening);
      expect(statuses.skip(1).toSet(), {ConnectionBlocked, ConnectionReady});
    });

    test('stops asking after a while, until the user returns', () async {
      gateway.onConnect = (_) => refuse('PAIRING_REQUIRED');
      final connection = await start(bench.connection());
      await time.advance(const Duration(minutes: 11));
      expect((connection.status as ConnectionBlocked).nextCheckAt, isNull);
      expect(time.armed, 0);
      final asked = gateway.peers.length;
      await time.advance(const Duration(hours: 1));
      expect(gateway.peers, hasLength(asked));
      connection.retryNow();
      await settle();
      expect((connection.status as ConnectionBlocked).nextCheckAt, isNotNull);
    });

    for (final (reason, kind) in [
      ('role-upgrade', PairingKind.roleUpgrade),
      ('scope-upgrade', PairingKind.scopeUpgrade),
      ('metadata-upgrade', PairingKind.metadataChanged),
    ]) {
      test('distinguishes a $reason', () async {
        gateway.onConnect = (_) =>
            refuse('PAIRING_REQUIRED', details: {'reason': reason});
        final connection = await start(bench.connection());
        expect((problemOf(connection) as PairingRequired).kind, kind);
      });
    }

    test('an upgrade goes through the shared token', () async {
      await store(
        'operator',
        const DeviceToken('old', scopes: ['operator.read']),
      );
      await start(bench.connection());
      expect(authOf(gateway.peer), {'token': 'shared'});
    });
  });

  group('refused credentials', () {
    test('a wrong token is tried once more with the device token', () async {
      await store(
        'operator',
        const DeviceToken('old', scopes: ['operator.read']),
      );
      gateway.onConnect = (params) =>
          params.object('auth')!.containsKey('token')
          ? refuse('AUTH_TOKEN_MISMATCH')
          : {'role': 'operator', 'scopes': params['scopes']};
      final connection = await start(bench.connection());
      expect(gateway.peers, hasLength(2));
      expect(connection.status, isA<ConnectionReady>());
      expect(gateway.peer.connectParams!['scopes'], ['operator.read']);
    });

    test('a wrong token without another one asks the user', () async {
      gateway.onConnect = (_) => refuse('AUTH_TOKEN_MISMATCH');
      final connection = await start(bench.connection());
      expect(gateway.peers, hasLength(1));
      expect(
        (problemOf(connection) as CredentialRejected).kind,
        CredentialProblem.wrongToken,
      );
      expect(time.armed, 0);
      gateway.onConnect = (params) => {'role': 'operator'};
      connection.useCredential(const SharedToken('right'));
      await settle();
      expect(connection.status, isA<ConnectionReady>());
      expect(authOf(gateway.peer), {'token': 'right'});
    });

    test('a revoked device token is deleted', () async {
      await store('operator', const DeviceToken('old'));
      gateway.onConnect = (_) => refuse('AUTH_DEVICE_TOKEN_MISMATCH');
      final connection = await start(bench.connection(credential: null));
      expect(
        (problemOf(connection) as CredentialRejected).kind,
        CredentialProblem.deviceTokenRevoked,
      );
      expect(await stored('operator'), isNull);
    });

    test('two refused tokens do not chase each other', () async {
      await store(
        'operator',
        const DeviceToken('old', scopes: ['operator.read']),
      );
      gateway.onConnect = (params) =>
          params.object('auth')!.containsKey('token')
          ? refuse('AUTH_TOKEN_MISMATCH')
          : refuse('AUTH_DEVICE_TOKEN_MISMATCH');
      final connection = await start(bench.connection());
      await time.advance(const Duration(minutes: 5));
      expect(gateway.peers, hasLength(3));
      expect(
        (problemOf(connection) as CredentialRejected).kind,
        CredentialProblem.wrongToken,
      );
    });

    test('a used setup code falls back to the token it had brought', () async {
      await store('node', const DeviceToken('kept'));
      gateway.onConnect = (params) =>
          params.object('auth')!.containsKey('bootstrapToken')
          ? refuse('AUTH_BOOTSTRAP_TOKEN_INVALID')
          : {'role': 'node'};
      final node = await start(
        bench.connection(
          profile: const NodeProfile(caps: [], commands: []),
          credential: const BootstrapToken('used'),
        ),
      );
      expect(node.status, isA<ConnectionReady>());

      final operator = await start(
        bench.connection(credential: const BootstrapToken('used')),
      );
      expect(
        (problemOf(operator) as CredentialRejected).kind,
        CredentialProblem.setupCodeUsed,
      );
    });
  });

  test('a removed device forgets its token and stays away', () async {
    await store('operator', const DeviceToken('old'));
    final connection = await start(bench.connection());
    await gateway.peer.close(4001, 'device removed');
    await time.advance(const Duration(minutes: 5));
    expect(problemOf(connection), isA<DeviceRemoved>());
    expect(await stored('operator'), isNull);
    expect(gateway.peers, hasLength(1));
  });

  test('names other refusals precisely', () async {
    Future<ConnectProblem> after(
      String code, {
      JsonMap details = const {},
      int? retryAfterMs,
    }) async {
      gateway.onConnect = (_) =>
          refuse(code, details: details, retryAfterMs: retryAfterMs);
      return problemOf(await start(bench.connection()));
    }

    final protocol = await after(
      'PROTOCOL_MISMATCH',
      details: {'minProtocol': 2, 'maxProtocol': 3},
    );
    expect((protocol as ProtocolMismatch).gatewayIsOlder, isTrue);
    final limited = await after('AUTH_RATE_LIMITED', retryAfterMs: 60000);
    expect((limited as TooManyAttempts).retryAfter, const Duration(minutes: 1));
    expect(
      (await after('AUTH_PASSWORD_MISMATCH') as CredentialRejected).kind,
      CredentialProblem.wrongPassword,
    );
    expect(await after('PAIRING_REJECTED'), isA<PairingRefused>());
    expect(
      (await after('SOMETHING_NEW') as GatewayRefused).code,
      'SOMETHING_NEW',
    );
  });

  test(
    'an unreadable keychain is reported, not taken for a new phone',
    () async {
      final connection = OpenClawConnection(
        target: GatewayTarget(
          addresses: [GatewayAddress.parse('ws://127.0.0.1:1')],
        ),
        identity: bench.identity,
        client: android,
        profile: const OperatorProfile(),
        tokens: DeviceTokenStore(_LockedStore()),
        connector: gateway.connect,
        clock: time.clock,
        timers: time.timer,
      );
      await start(connection);
      expect(problemOf(connection), isA<SecretsUnavailable>());
      expect(gateway.dialed, isEmpty);
    },
  );

  test('whenReady waits, and tells when waiting is pointless', () async {
    final connection = bench.connection();
    final ready = connection.whenReady();
    await start(connection);
    expect((await ready).server.version, '2026.12.21');
    gateway.onConnect = (_) => refuse('AUTH_TOKEN_MISMATCH');
    connection.useCredential(const SharedToken('wrong'));
    await settle();
    await expectLater(
      connection.whenReady(),
      throwsA(isA<ConnectionBlockedException>()),
    );
  });
}

final class _LockedStore implements SecretStore {
  @override
  Future<String?> read(String key) async => throw Exception('locked');

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> delete(String key) async {}
}
