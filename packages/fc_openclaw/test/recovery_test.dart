import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

import 'support/fake_gateway.dart';
import 'support/fake_time.dart';
import 'support/setup.dart';

/// What the connection does by itself after something went wrong, and what it
/// leaves to a person.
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

  Never refuse(String code, {int? retryAfterMs}) => throw Refusal(
    'INVALID_REQUEST',
    'refused',
    details: {'code': code},
    retryAfterMs: retryAfterMs,
  );

  Future<DeviceToken?> stored() => bench.tokens.read(
    gatewayId: 'gw',
    deviceId: bench.identity.deviceId,
    role: 'operator',
  );

  Future<void> store(DeviceToken token) => bench.tokens.write(
    token,
    gatewayId: 'gw',
    deviceId: bench.identity.deviceId,
    role: 'operator',
  );

  ConnectProblem problemOf(OpenClawConnection connection) =>
      (connection.status as ConnectionBlocked).problem;

  group('device tokens', () {
    test('keep their grant when a connection asks for less', () async {
      const grant = [OperatorScope.admin, ...OperatorScope.chat];
      await store(const DeviceToken('t', scopes: grant));
      // The welcome names the scopes of this connection, not of the token.
      gateway.onConnect = (params) => {
        'role': 'operator',
        'scopes': params['scopes'],
        'deviceToken': 't',
      };
      final connection = await start(bench.connection(credential: null));
      expect((await stored())!.scopes, grant);

      connection.useProfile(
        const OperatorProfile(scopes: [OperatorScope.admin]),
      );
      await settle();
      expect(gateway.peer.connectParams!['scopes'], [OperatorScope.admin]);
    });

    test('are only kept for roles this app has', () async {
      gateway.onConnect = (params) => {
        'role': 'operator',
        'deviceToken': 't',
        'deviceTokens': [
          {'deviceToken': 'x', 'role': 'other/role'},
        ],
      };
      final secrets = _Secrets();
      await start(bench.connection(secrets: secrets));
      expect(secrets.values.keys.single, endsWith('.operator'));
    });

    test('that are refused but cannot be deleted are not used again', () async {
      final secrets = _Secrets(canDelete: false);
      final connection = bench.connection(secrets: secrets);
      await DeviceTokenStore(secrets).write(
        const DeviceToken('old'),
        gatewayId: 'gw',
        deviceId: bench.identity.deviceId,
        role: 'operator',
      );
      gateway.onConnect = (params) =>
          params.object('auth')!.containsKey('deviceToken')
          ? refuse('AUTH_DEVICE_TOKEN_MISMATCH')
          : {'role': 'operator', 'scopes': params['scopes']};
      await start(connection);
      expect(gateway.peers, hasLength(2));
      expect(connection.status, isA<ConnectionReady>());
    });

    test('do not cost a new credential while they are being saved', () async {
      final secrets = _Secrets()..gate = Completer();
      gateway.onConnect = (params) => {
        'role': 'operator',
        'scopes': params['scopes'],
        'deviceToken': 't',
      };
      final connection = await start(
        bench.connection(
          credential: const BootstrapToken('once'),
          secrets: secrets,
        ),
      );
      connection.useCredential(const SharedToken('new'));
      gateway.onConnect = (params) =>
          params.object('auth')!.containsKey('deviceToken')
          ? refuse('AUTH_DEVICE_TOKEN_MISMATCH')
          : {'role': 'operator'};
      secrets.gate!.complete();
      secrets.gate = null;
      await settle();
      expect(connection.status, isA<ConnectionReady>());
      expect(gateway.peer.connectParams!['auth'], {'token': 'new'});
    });
  });

  group('a problem that needs a person', () {
    test('outlasts a visit to the background', () async {
      final connection = await start(bench.connection());
      await gateway.peer.close(4001, 'device removed');
      await settle();
      connection
        ..suspend()
        ..resume()
        ..networkChanged(online: false)
        ..networkChanged(online: true);
      await settle();
      // Connecting again would ask the owner to pair the phone they removed.
      expect(gateway.peers, hasLength(1));
      expect(problemOf(connection), isA<DeviceRemoved>());
      connection.retryNow();
      await settle();
      expect(gateway.peers, hasLength(2));
    });

    test('is looked at again when the user returns, if somebody else may '
        'have solved it', () async {
      gateway.onConnect = (_) => refuse('PAIRING_REQUIRED');
      final connection = await start(bench.connection());
      await time.advance(const Duration(minutes: 11));
      expect((connection.status as ConnectionBlocked).nextCheckAt, isNull);
      gateway.onConnect = (params) => {'role': 'operator'};
      connection
        ..suspend()
        ..resume();
      await settle();
      expect(connection.status, isA<ConnectionReady>());
    });

    test('stays known while nothing is tried', () async {
      gateway.onConnect = (_) => refuse('PAIRING_REQUIRED');
      final connection = await start(
        bench.connection(addresses: const ['wss://gw.example']),
      );
      connection.suspend();
      await settle();
      final paused = connection.status as ConnectionPaused;
      expect(paused.reason, PauseReason.suspended);
      expect(paused.problem, isA<PairingRequired>());
      connection
        ..networkChanged(online: false)
        ..resume();
      await settle();
      final offline = connection.status as ConnectionPaused;
      expect(offline.reason, PauseReason.offline);
      expect(offline.problem, isA<PairingRequired>());
      gateway.onConnect = (params) => {'role': 'operator'};
      connection.networkChanged(online: true);
      await settle();
      expect(connection.status, isA<ConnectionReady>());
      connection.suspend();
      await settle();
      expect((connection.status as ConnectionPaused).problem, isNull);
    });

    test('takes a changed profile as a reason to try again', () async {
      gateway.onConnect = (_) => refuse('AUTH_SCOPE_MISMATCH');
      final connection = await start(bench.connection());
      gateway.onConnect = (params) => {'role': 'operator'};
      connection.useProfile(
        const OperatorProfile(scopes: [OperatorScope.read]),
      );
      await settle();
      expect(connection.status, isA<ConnectionReady>());
    });
  });

  test(
    'a retry while connected does not hide how the connection ends',
    () async {
      final connection = await start(bench.connection());
      connection.retryNow();
      await gateway.peer.close(4001, 'device removed');
      await settle();
      expect(gateway.peers, hasLength(1));
      expect(problemOf(connection), isA<DeviceRemoved>());
    },
  );

  test('a locked keychain is read again when the user returns', () async {
    final secrets = _Secrets()..isLocked = true;
    final connection = await start(bench.connection(secrets: secrets));
    expect(problemOf(connection), isA<SecretsUnavailable>());
    secrets.isLocked = false;
    connection.resume();
    await settle();
    expect(connection.status, isA<ConnectionReady>());
  });

  test('an attempt ended before it began opens no socket', () async {
    final secrets = _Secrets()..gate = Completer();
    final connection = await start(bench.connection(secrets: secrets));
    connection.suspend();
    secrets.gate!.complete();
    await settle();
    expect(gateway.dialed, isEmpty);
    expect(connection.status, isA<ConnectionPaused>());
  });

  test('too many attempts end by themselves', () async {
    gateway.onConnect = (_) => refuse('AUTH_RATE_LIMITED', retryAfterMs: 60000);
    final connection = await start(bench.connection());
    final blocked = connection.status as ConnectionBlocked;
    expect(blocked.problem, isA<TooManyAttempts>());
    expect(
      blocked.nextCheckAt!.difference(time.clock.now()),
      const Duration(minutes: 1),
    );
    gateway.onConnect = (params) => {'role': 'operator'};
    await time.advance(const Duration(seconds: 59));
    expect(gateway.peers, hasLength(1));
    await time.advance(const Duration(seconds: 1));
    expect(connection.status, isA<ConnectionReady>());
  });

  test('changed capabilities are not taken for a restart', () async {
    final connection = await start(bench.connection());
    await gateway.peer.close(1012, 'node capabilities changed');
    await settle();
    expect(
      (connection.status as ConnectionWaiting).cause,
      DisconnectCause.accessChanged,
    );
  });

  test(
    'a request made while the connection falls waits for the next',
    () async {
      final secrets = _Secrets();
      final connection = await start(bench.connection(secrets: secrets));
      secrets.gate = Completer();
      await gateway.peer.close(4001, 'device removed');
      await settle();
      // The token is still being deleted.
      var isReady = false;
      Future<void> wait() async {
        await connection.whenReady();
        isReady = true;
      }

      unawaited(
        expectLater(wait(), throwsA(isA<ConnectionBlockedException>())),
      );
      await settle();
      expect(isReady, isFalse);
      secrets.gate!.complete();
      await settle();
    },
  );

  group('addresses', () {
    const addresses = ['wss://lan.example', 'wss://gw.example'];

    test('that accept but do not answer are left for the next', () async {
      gateway.silentHosts.add('lan.example');
      final connection = await start(bench.connection(addresses: addresses));
      await time.advance(const Duration(seconds: 7));
      expect(gateway.dialed.map((u) => u.host), ['lan.example', 'gw.example']);
      expect(connection.status, isA<ConnectionReady>());
    });

    test('with a foreign certificate are left for the next', () async {
      gateway.failures['lan.example'] = _untrusted;
      final connection = await start(bench.connection(addresses: addresses));
      expect(connection.status, isA<ConnectionReady>());
    });

    test('that are not safe are left out', () async {
      final connection = await start(
        bench.connection(addresses: ['ws://gw.example', 'wss://gw.example']),
      );
      expect(gateway.dialed.single.scheme, 'wss');
      expect(connection.status, isA<ConnectionReady>());
    });

    test('without a trusted certificate ask a person, until the network '
        'changes', () async {
      for (final host in ['lan.example', 'gw.example']) {
        gateway.failures[host] = _untrusted;
      }
      final connection = await start(bench.connection(addresses: addresses));
      expect(problemOf(connection), isA<UntrustedCertificate>());
      expect(gateway.dialed, hasLength(2));
      // A hotel's sign-in page looks like this too.
      gateway.failures.clear();
      connection.networkChanged(online: true);
      await settle();
      expect(connection.status, isA<ConnectionReady>());
    });
  });

  test(
    'a handshake that breaks off is no verdict on the certificate',
    () async {
      gateway.failures['127.0.0.1'] = const HandshakeException(
        'Connection terminated during handshake',
      );
      final connection = await start(bench.connection());
      expect(
        (connection.status as ConnectionWaiting).cause,
        DisconnectCause.unreachable,
      );
    },
  );
}

const _untrusted = HandshakeException(
  'Handshake error in client',
  OSError('CERTIFICATE_VERIFY_FAILED: self signed certificate'),
);

/// A keychain that can be slow, locked or stubborn.
final class _Secrets implements SecretStore {
  _Secrets({this.canDelete = true});

  final bool canDelete;
  final Map<String, String> values = {};
  bool isLocked = false;

  /// While set, everything waits for it.
  Completer<void>? gate;

  @override
  Future<String?> read(String key) async {
    await gate?.future;
    return isLocked ? throw Exception('locked') : values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    await gate?.future;
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    await gate?.future;
    if (!canDelete) throw Exception('refused');
    values.remove(key);
  }
}
