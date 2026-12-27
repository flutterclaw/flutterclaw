/// The failures of real servers, in the words the user sees.
library;

import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/api/fleet.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_client/src/finder/private_sockets.dart';
import 'package:fc_client/src/hermes/examine.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';
import 'package:fc_client/src/ports/managed_machine.dart';
import 'package:fc_hermes/fc_hermes.dart' show GatewayAddress;
import 'package:test/test.dart';

import '../finder/stand.dart';
import 'support/fake_ports.dart';
import 'support/rig.dart';

const _key = 'the-secret-key';

void main() {
  late Certificates certificates;

  setUpAll(() async {
    certificates = await Certificates.make();
    await certificates.makeExpired();
    certificates.trust();
  });
  tearDownAll(() => certificates.delete());

  HermesMachine machineAt(String address, {HttpClient Function()? client}) {
    final machine = HermesMachine.remote(
      MachineRecord(
        id: 'm1',
        kind: MachineKind.hermes,
        address: address,
        addedAt: DateTime.utc(2026),
      ),
      MachineContext(
        keys: FakeKeys(),
        memory: FakeMemory(),
        outbox: FakeOutbox(),
        deviceName: 'Test phone',
        appVersion: '2.0.0',
        isAndroid: true,
      ),
      httpClient: client,
    );
    addTearDown(machine.close);
    return machine;
  }

  Future<Trouble> failureAt(
    String address, {
    HttpClient Function()? client,
  }) async {
    final signIn = machineAt(
      address,
      client: client,
    ).signIn(SignInWay.key, key: _key);
    await until(() => signIn.state.value is! SignInConnecting);
    final state = signIn.state.value;
    expect(state, isA<SignInFailed>());
    final trouble = (state as SignInFailed).trouble;
    expect('$trouble ${trouble.suggestion}', isNot(contains(_key)));
    return trouble;
  }

  Future<int> freePort() async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    return port;
  }

  test('nothing listens', () async {
    final trouble = await failureAt('http://127.0.0.1:${await freePort()}');
    expect(trouble.kind, TroubleKind.refused);
  });

  test('a name that does not exist', () async {
    final trouble = await failureAt('http://nobody.invalid:9120');
    expect(trouble.kind, TroubleKind.unknownHost);
  });

  for (final name in ['stranger', 'expired']) {
    test('the certificate of a server: $name', () async {
      final stand = await Stand.open(hermes(), tls: certificates.server(name));
      final trouble = await failureAt('https://127.0.0.1:${stand.port}');

      expect(trouble.kind, TroubleKind.certificate);
      expect(stand.seen, isEmpty);
    });
  }

  test('a redirect gets no key and is not followed', () async {
    final thief = await Stand.open((request) => answer(request, 200, 'thanks'));
    final stand = await Stand.open(
      (request) => answer(
        request,
        302,
        '',
        headers: {
          'location': 'http://127.0.0.1:${thief.port}${request.uri.path}',
        },
      ),
    );
    final trouble = await failureAt('http://127.0.0.1:${stand.port}');

    expect(trouble.kind, TroubleKind.notAGateway);
    expect(thief.seen, isEmpty);
  });

  test('a server that is something else', () async {
    final stand = await Stand.open((request) => answer(request, 404, 'no'));
    final trouble = await failureAt('http://127.0.0.1:${stand.port}');
    expect(trouble.kind, TroubleKind.notAGateway);
  });

  for (final (status, kind) in [
    (429, TroubleKind.busy),
    (500, TroubleKind.notReady),
    (503, TroubleKind.notReady),
    (404, TroubleKind.machineTooOld),
    (401, TroubleKind.signInNeeded),
    (403, TroubleKind.signInNeeded),
  ]) {
    test('a socket that is refused with $status', () async {
      final stand = await Stand.open((request) {
        final isSocket = request.uri.path.endsWith('/api/ws');
        // Only an accepted key gets another answer than 401 to `me`.
        return isSocket || request.uri.path.endsWith('/me')
            ? answer(request, isSocket ? status : 401, <String, Object?>{})
            : hermes(requiresSignIn: false)(request);
      });
      final trouble = await failureAt('http://127.0.0.1:${stand.port}');
      expect(trouble.kind, kind);
    });
  }

  for (final (code, kind) in [
    (4401, TroubleKind.signInNeeded),
    (4403, TroubleKind.notAllowed),
  ]) {
    test('a socket that is closed with $code', () async {
      final stand = await Stand.open((request) async {
        if (!WebSocketTransformer.isUpgradeRequest(request)) {
          return hermes(requiresSignIn: false)(request);
        }
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.close(code);
      });
      final trouble = await failureAt('http://127.0.0.1:${stand.port}');
      expect(trouble.kind, kind);
    });
  }

  test('a name that leads to the internet gets nothing', () async {
    final stand = await Stand.open(hermes());
    final url = Uri.parse('http://localhost:${stand.port}');
    final trouble = await failureAt(
      '$url',
      client: () => clientFor(url, isPrivate: (_) => false),
    );

    expect(trouble.kind, TroubleKind.notEncrypted);
    expect(stand.seen, isEmpty);
  });

  group('looking at the address', () {
    Future<Trouble> check(int port, {List<int> ports = const []}) async {
      try {
        await checkAddress(
          GatewayAddress.parse('http://127.0.0.1:$port'),
          userAgent: 'test',
          ports: ports,
        );
      } on Trouble catch (trouble) {
        return trouble;
      }
      fail('It is in order');
    }

    test('names the other port only if Hermes answers there', () async {
      final right = await Stand.open(hermes());
      final wrong = await Stand.open(openClaw);
      final port = await freePort();

      final found = await check(port, ports: [wrong.port, right.port]);
      expect(found.kind, TroubleKind.wrongPort);
      expect(found.suggestion, 'http://127.0.0.1:${right.port}');

      final nothing = await check(port, ports: [wrong.port, port]);
      expect(nothing.kind, TroubleKind.refused);
      expect(nothing.suggestion, isNull);
    });

    test('and the certificate', () async {
      for (final (name, kind) in [
        ('expired', TroubleKind.certificate),
        ('stranger', TroubleKind.certificate),
        ('trusted', null),
      ]) {
        final stand = await Stand.open(
          hermes(),
          tls: certificates.server(name),
        );
        final address = GatewayAddress.parse('https://127.0.0.1:${stand.port}');
        TroubleKind? said;
        try {
          await checkEncryption(address);
        } on Trouble catch (trouble) {
          said = trouble.kind;
        }
        expect(said, kind, reason: name);
      }
    });
  });
}
