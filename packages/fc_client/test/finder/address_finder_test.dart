import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/finder/address_finder.dart';
import 'package:fc_client/src/finder/network_area.dart';
import 'package:fc_client/src/finder/probe.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import '../support/api.dart';
import 'stand.dart';

const _key = 'secret-key-of-this-test';

void main() {
  late Certificates certificates;

  setUpAll(() async {
    certificates = await Certificates.make();
    certificates.trust();
  });
  tearDownAll(() => certificates.delete());

  AddressFinder finder({
    List<int> knownPorts = const [],
    bool Function(InternetAddress) isPrivate = isPrivateAddress,
    Set<int> ownPorts = const {},
    Duration limit = const Duration(seconds: 5),
    Duration patience = const Duration(seconds: 5),
  }) => AddressFinder(
    userAgent: 'FlutterClaw/test',
    knownPorts: knownPorts,
    isPrivate: isPrivate,
    ownPorts: () => ownPorts,
    connectLimit: limit,
    answerLimit: limit,
    patience: patience,
  );

  /// A port where nobody listens.
  Future<int> freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  Future<Trouble> troubleOf(Future<Object?> action) async {
    try {
      final found = await action;
      fail('Found $found');
    } on Trouble catch (trouble) {
      expect('$trouble ${trouble.suggestion}', isNot(contains(_key)));
      return trouble;
    }
  }

  group('this phone', () {
    test('is recognized by the port of its own gateways', () async {
      for (final server in [hermes(), openClaw]) {
        final stand = await Stand.open(server);
        final trouble = await troubleOf(
          finder(ownPorts: {stand.port}).identify('localhost:${stand.port}'),
        );
        expect(trouble.kind, TroubleKind.thisPhone);
      }
    });

    test('is recognized by its address in the network', () {
      expect(
        AddressFinder.isAmong('192.168.1.7', [InternetAddress('192.168.1.7')]),
        completion(isTrue),
      );
      expect(
        AddressFinder.isAmong('192.168.1.8', [InternetAddress('192.168.1.7')]),
        completion(isFalse),
      );
      expect(
        AddressFinder.isAmong('fe80::1%25wlan0', [InternetAddress('fe80::1')]),
        completion(isTrue),
      );
    });

    test('is not what else answers on this device', () async {
      // Such as this app on another phone, through a port that is passed on.
      final stand = await Stand.open(hermes());
      final found = await finder(ownPorts: {stand.port + 1})
          .identify('127.0.0.1:${stand.port}');
      expect(found.kind, MachineKind.hermes);
    });
  });

  group('Hermes', () {
    test('wants a browser or a key', () async {
      final stand = await Stand.open(hermes());
      final found = await finder().identify('127.0.0.1:${stand.port}');
      expect(found.kind, MachineKind.hermes);
      expect(found.address, 'http://127.0.0.1:${stand.port}');
      expect(found.name, '127.0.0.1');
      expect(found.version, '0.9.1');
      expect(found.ways, [SignInWay.browser, SignInWay.key]);
      expect(found.secret, isNull);
      expect(found.isEncrypted, isFalse);
    });

    test('without a sign-in of its own wants its access key', () async {
      for (final (requiresSignIn, hasBrowser) in [
        (false, true),
        (true, false),
      ]) {
        final stand = await Stand.open(
          hermes(requiresSignIn: requiresSignIn, hasBrowserSignIn: hasBrowser),
        );
        final found = await finder().identify('localhost:${stand.port}');
        expect(found.ways, [SignInWay.key]);
      }
    });

    test('the key of a link is kept, and sent to nobody', () async {
      final stand = await Stand.open(hermes());
      final found = await finder().identify(
        'ws://127.0.0.1:${stand.port}/api/ws?token=$_key',
      );
      expect(found.secret, _key);
      expect(found.ways, [SignInWay.key, SignInWay.browser]);
      expect(found.address, 'http://127.0.0.1:${stand.port}');
      expect('$found', isNot(contains(_key)));
      expect(stand.seen, isNotEmpty);
      for (final seen in stand.seen) {
        expect(seen.all, isNot(contains(_key)));
        expect(seen.method, 'GET');
      }
    });

    test('below a path, and at the root when the path was of a page', () async {
      final below = await Stand.open(hermes(path: '/hermes'));
      final root = await Stand.open(hermes());
      expect(
        (await finder().identify('http://127.0.0.1:${below.port}/hermes/'))
            .address,
        'http://127.0.0.1:${below.port}/hermes',
      );
      expect(
        (await finder().identify('http://127.0.0.1:${root.port}/chat/1'))
            .address,
        'http://127.0.0.1:${root.port}',
      );
    });

    test('is found at a known port, encrypted if possible', () async {
      final plain = await Stand.open(hermes());
      final encrypted = await Stand.open(
        hermes(),
        tls: certificates.server('trusted'),
      );
      final found = await finder(
        knownPorts: [await freePort(), encrypted.port, plain.port],
      ).identify('localhost');
      expect(found.address, 'https://localhost:${encrypted.port}');
      expect(found.isEncrypted, isTrue);
    });

    test(
      'encryption is used although the address was written without',
      () async {
        final stand = await Stand.open(
          hermes(),
          tls: certificates.server('trusted'),
        );
        final found = await finder().identify('http://localhost:${stand.port}');
        expect(found.address, 'https://localhost:${stand.port}');
      },
    );

    test('a better address that is silent is not waited for', () async {
      final silent = await Stand.open((_) => Completer<void>().future);
      final stand = await Stand.open(hermes());
      final found = await finder(
        knownPorts: [silent.port, stand.port],
        patience: Duration.zero,
      ).identify('localhost');
      expect(found.address, 'http://localhost:${stand.port}');
    });
  });

  group('OpenClaw', () {
    test('is recognized by its greeting', () async {
      final stand = await Stand.open(openClaw);
      final found = await finder().identify(
        'http://127.0.0.1:${stand.port}/#token=$_key',
      );
      expect(found.kind, MachineKind.openClaw);
      expect(found.address, 'ws://127.0.0.1:${stand.port}');
      expect(found.ways, [SignInWay.key, SignInWay.approval]);
      expect(found.secret, _key);
      for (final seen in stand.seen) {
        expect(seen.all, isNot(contains(_key)));
      }
    });

    test('that takes no sockets is not ready', () async {
      final stand = await Stand.open(
        (request) => request.uri.path == '/health'
            ? answer(request, 200, {'ok': true, 'status': 'live'})
            : answer(request, 503, 'starting'),
      );
      final trouble = await troubleOf(
        finder().identify('127.0.0.1:${stand.port}'),
      );
      expect(trouble.kind, TroubleKind.notReady);
    });

    test('a setup code leads to the first address that works', () async {
      final stand = await Stand.open(openClaw);
      final code = SetupCode(
        addresses: [
          GatewayAddress.parse('ws://127.0.0.1:${await freePort()}'),
          GatewayAddress.parse('ws://127.0.0.1:${stand.port}'),
        ],
        bootstrapToken: _key,
      ).encode();
      final found = await finder().identify('oc-pair://$code');
      expect(found.address, 'ws://127.0.0.1:${stand.port}');
      expect(found.ways, [SignInWay.setupCode]);
      expect(found.secret, code);
      for (final seen in stand.seen) {
        expect(seen.all, isNot(contains(code)));
        expect(seen.all, isNot(contains(_key)));
      }
    });

    test('a setup code can name a certificate of its own', () async {
      final stand = await Stand.open(
        openClaw,
        tls: certificates.server('stranger'),
      );
      String code(String fingerprint) => SetupCode(
        addresses: [GatewayAddress.parse('wss://127.0.0.1:${stand.port}')],
        bootstrapToken: _key,
        tlsFingerprint: fingerprint,
      ).encode();
      final found = await finder().identify(
        code(await certificates.fingerprintOf('stranger')),
      );
      expect(found.address, 'wss://127.0.0.1:${stand.port}');
      expect(found.isEncrypted, isTrue);
      final trouble = await troubleOf(finder().identify(code('ab' * 32)));
      expect(trouble.kind, TroubleKind.certificate);
    });
  });

  group('what is wrong', () {
    test('nobody listens', () async {
      final trouble = await troubleOf(
        finder().identify('127.0.0.1:${await freePort()}'),
      );
      expect(trouble.kind, TroubleKind.refused);
    });

    test('what cannot be tried here', () {
      SocketException system(int code, {String? address}) => SocketException(
        'Connection failed',
        osError: OSError('said', code),
        address: address == null ? null : InternetAddress(address),
      );
      for (final (error, kind) in <(Exception, TroubleKind)>[
        (
          const SocketException(
            "Failed host lookup: 'studio'",
            osError: OSError('nodename nor servname provided', 8),
          ),
          TroubleKind.unknownHost,
        ),
        (system(61), TroubleKind.refused),
        (system(51), TroubleKind.offline),
        (system(101), TroubleKind.offline),
        (system(101, address: '2001:db8::1'), TroubleKind.unreachable),
        (system(113), TroubleKind.unreachable),
        (system(65), TroubleKind.unreachable),
        (
          const SocketException('HTTP connection timed out after 0:00:05'),
          TroubleKind.unreachable,
        ),
        (
          const HandshakeException('Connection terminated during handshake'),
          TroubleKind.notAGateway,
        ),
      ]) {
        expect(Probe.failureOf(error).trouble.kind, kind, reason: '$error');
      }
    });

    test('the phone is offline, but reaches itself', () async {
      final stand = await Stand.open(hermes());
      final trouble = await troubleOf(
        finder().identify('192.168.1.5:9120', isOnline: false),
      );
      expect(trouble.kind, TroubleKind.offline);
      final found = await finder().identify(
        'localhost:${stand.port}',
        isOnline: false,
      );
      expect(found.kind, MachineKind.hermes);
    });

    test('no answer', () async {
      final stand = await Stand.open((_) => Completer<void>().future);
      final trouble = await troubleOf(
        finder(limit: const Duration(milliseconds: 50))
            .identify('http://127.0.0.1:${stand.port}'),
      );
      expect(trouble.kind, TroubleKind.timeout);
    });

    test('an answer without an end', () async {
      final stand = await Stand.open((request) async {
        final drip = Timer.periodic(
          const Duration(milliseconds: 5),
          (_) => request.response.write('{'),
        );
        addTearDown(drip.cancel);
        request.response.bufferOutput = false;
        await request.response.done.catchError((Object _) => null);
        drip.cancel();
      });
      final trouble = await troubleOf(
        finder(limit: const Duration(milliseconds: 50))
            .identify('http://127.0.0.1:${stand.port}'),
      );
      expect(trouble.kind, TroubleKind.timeout);
    });

    test('an answer that is far too long', () async {
      final stand = await Stand.open(
        (request) => answer(request, 200, 'x' * 5000000),
      );
      final trouble = await troubleOf(
        finder().identify('127.0.0.1:${stand.port}'),
      );
      expect(trouble.kind, TroubleKind.notAGateway);
    });

    test('something that speaks another language', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((socket) {
        socket
          ..write('SSH-2.0-OpenSSH_9.9\r\n')
          ..listen((_) {}, onError: (Object _) {})
          ..close().ignore();
      });
      addTearDown(server.close);
      final trouble = await troubleOf(
        finder().identify('127.0.0.1:${server.port}'),
      );
      expect(trouble.kind, TroubleKind.notAGateway);
    });

    for (final (status, kind) in [
      (200, TroubleKind.notAGateway),
      (302, TroubleKind.notAGateway),
      (401, TroubleKind.notAllowed),
      (403, TroubleKind.notAllowed),
      (404, TroubleKind.notAGateway),
      (429, TroubleKind.busy),
      (502, TroubleKind.notReady),
      (503, TroubleKind.notReady),
    ]) {
      test('something else says $status', () async {
        final stand = await Stand.open(
          (request) => answer(request, status, '<html>Welcome</html>'),
        );
        final trouble = await troubleOf(
          finder().identify('127.0.0.1:${stand.port}'),
        );
        expect(trouble.kind, kind);
        expect(trouble.suggestion, isNull);
      });
    }

    test('lies about being a gateway', () async {
      for (final body in <Object>[
        {'version': '1.0'},
        {'version': 1, 'auth_required': true},
        {'version': '1.0', 'auth_required': 'yes'},
        [1, 2],
        '{"version":',
        '[' * 100000,
      ]) {
        final stand = await Stand.open((request) => answer(request, 200, body));
        final trouble = await troubleOf(
          finder().identify('127.0.0.1:${stand.port}'),
        );
        expect(trouble.kind, TroubleKind.notAGateway);
      }
    });

    test('a socket that says something else, or nothing', () async {
      for (final message in ['hello', '{"event":"connect.challenged"}', null]) {
        final stand = await Stand.open((request) async {
          if (!WebSocketTransformer.isUpgradeRequest(request)) {
            return answer(request, 404, '');
          }
          final socket = await WebSocketTransformer.upgrade(request);
          if (message != null) socket.add(message);
          await socket.close();
        });
        final trouble = await troubleOf(
          finder().identify('127.0.0.1:${stand.port}'),
        );
        expect(trouble.kind, TroubleKind.notAGateway);
      }
    });

    test('the server does not know itself by this name', () async {
      final stand = await Stand.open(
        (request) => answer(request, 400, {'detail': 'Invalid Host header'}),
      );
      final trouble = await troubleOf(
        finder().identify('127.0.0.1:${stand.port}'),
      );
      expect(trouble.kind, TroubleKind.notAllowed);
    });

    test('a redirect is not followed', () async {
      final other = await Stand.open(hermes());
      final target = 'http://127.0.0.1:${other.port}';
      final moved = await Stand.open(
        (request) => answer(
          request,
          307,
          '',
          headers: {'location': '$target${request.uri}'},
        ),
      );
      final trouble = await troubleOf(
        finder().identify('http://127.0.0.1:${moved.port}/#token=$_key'),
      );
      expect(trouble.kind, TroubleKind.notAGateway);
      expect(trouble.suggestion, target);
      expect(other.seen, isEmpty);
    });

    test('the API server of Hermes, with the right port if known', () async {
      final api = await Stand.open(hermesApi);
      final alone = await troubleOf(finder().identify('127.0.0.1:${api.port}'));
      expect(alone.kind, TroubleKind.wrongPort);
      expect(alone.suggestion, 'http://127.0.0.1:9120');
      final stand = await Stand.open(hermes());
      final both = await troubleOf(
        finder(knownPorts: [api.port, stand.port])
            .identify('127.0.0.1:${api.port}'),
      );
      expect(both.kind, TroubleKind.wrongPort);
      expect(both.suggestion, 'http://127.0.0.1:${stand.port}');
    });

    test('the machine is at another port', () async {
      final stand = await Stand.open(openClaw);
      final trouble = await troubleOf(
        finder(knownPorts: [stand.port])
            .identify('127.0.0.1:${await freePort()}'),
      );
      expect(trouble.kind, TroubleKind.wrongPort);
      expect(trouble.suggestion, 'ws://127.0.0.1:${stand.port}');
    });

    test('encryption was asked for, and is never left out silently', () async {
      final stand = await Stand.open(hermes());
      final trouble = await troubleOf(
        finder().identify('https://127.0.0.1:${stand.port}'),
      );
      expect(trouble.kind, TroubleKind.notEncrypted);
      expect(trouble.suggestion, 'http://127.0.0.1:${stand.port}');
    });

    test('a certificate that nobody has signed, or that has ended', () async {
      await certificates.makeExpired();
      for (final (name, said) in [
        ('stranger', 'self signed certificate'),
        ('expired', 'certificate has expired'),
      ]) {
        final stand = await Stand.open(
          hermes(),
          tls: certificates.server(name),
        );
        for (final scheme in ['https://', '']) {
          final trouble = await troubleOf(
            finder().identify('${scheme}127.0.0.1:${stand.port}'),
          );
          expect(trouble.kind, TroubleKind.certificate);
          expect(trouble.detail!.replaceAll('-', ' '), contains(said));
        }
      }
    });

    test('no encryption on the way through the internet', () async {
      for (final handler in [hermes(), openClaw]) {
        final stand = await Stand.open(handler);
        final trouble = await troubleOf(
          finder(isPrivate: (_) => false)
              .identify('http://127.0.0.1:${stand.port}/#token=$_key'),
        );
        expect(trouble.kind, TroubleKind.notEncrypted);
        expect(trouble.suggestion, isNull);
      }
    });
  });

  test('knows which addresses nobody else can listen to', () {
    bool isPrivate(String text) => isPrivateAddress(InternetAddress(text));
    for (final address in [
      ...['127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.1'],
      ...['192.168.0.9', '169.254.1.1', '100.64.0.1', '100.127.255.254'],
      ...['::1', 'fe80::1', 'fd7a:115c:a1e0::1', '::ffff:192.168.0.9'],
    ]) {
      expect(isPrivate(address), isTrue, reason: address);
    }
    for (final address in [
      ...['8.8.8.8', '172.15.0.1', '172.32.0.1', '192.169.0.1', '100.63.0.1'],
      ...['100.128.0.1', '11.0.0.1', '0.0.0.0', '2001:db8::1', '::'],
      ...['::ffff:8.8.8.8', 'fec0::1'],
    ]) {
      expect(isPrivate(address), isFalse, reason: address);
    }
  });

  test('no key reaches the log', () async {
    final lines = <String>[];
    Logger.root.level = Level.ALL;
    final subscription = Logger.root.onRecord.listen(
      (record) => lines.add('${record.message} ${record.error}'),
    );
    addTearDown(subscription.cancel);
    await troubleOf(
      finder().identify('http://127.0.0.1:${await freePort()}/#token=$_key'),
    );
    expect(lines, isNotEmpty);
    expect(lines.join(), isNot(contains(_key)));
  });
}
