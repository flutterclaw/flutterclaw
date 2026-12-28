import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/fake_site.dart';

void main() {
  late FakeSite site;
  late MemoryCredentialStore store;
  late HermesRemote remote;

  setUp(() async {
    site = await FakeSite.start();
    store = MemoryCredentialStore();
    remote = HermesRemote(
      address: site.address,
      credentials: store,
      identity: const HermesClientIdentity(version: '2.0.0'),
    );
  });
  tearDown(() async {
    await remote.close();
    await site.close();
  });

  Future<HermesFailureKind> dialFailure() async {
    remote.connection.start();
    final state = await remote.connection.states.firstWhere(
      (state) => state is HermesBlocked || state is HermesRetrying,
    );
    return switch (state) {
      HermesBlocked(:final failure) => failure.kind,
      HermesRetrying(:final failure) => failure.kind,
      _ => throw StateError('$state'),
    };
  }

  test('signs in through the browser and connects with a ticket', () async {
    late Uri page;
    await remote.signIn(
      provider: 'basic',
      openBrowser: (uri) async {
        page = uri;
        await site.browse(uri);
      },
    );
    expect(page.path, '/auth/native/authorize');
    expect(page.queryParameters['code_challenge_method'], 'S256');
    expect(
      page.queryParameters['redirect_uri'],
      startsWith('http://127.0.0.1:'),
    );
    expect((store.credentials! as SignInCredentials).loginId, 'login-1');
    remote.connection.start();
    while (site.sockets.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final upgrade = site.seen.last;
    expect(upgrade.uri.query, isEmpty);
    expect(
      upgrade.headers['sec-websocket-protocol'],
      'hermes-gateway-v1, hermes-gateway-ticket.ticket-1',
    );
    await remote.signOut();
    expect(store.credentials, isNull);
    expect(site.paths.last, 'POST /auth/native/logout');
  });

  test('closing gives up a connection that is still being opened', () async {
    // It never answers: whoever comes after the first two waits for ever.
    final server = await RawServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      backlog: 1,
    );
    addTearDown(server.close);
    final full = [
      for (var i = 0; i < 4; i++)
        await RawSocket.startConnect(server.address, server.port),
    ];
    addTearDown(() {
      for (final task in full) {
        task.socket.ignore();
        task.cancel();
      }
    });
    for (final hasKey in [false, true]) {
      final silent = HermesRemote(
        address: GatewayAddress.parse('http://127.0.0.1:${server.port}'),
        credentials: MemoryCredentialStore()
          ..credentials = hasKey
              ? const AccessKeyCredentials('key')
              : SignInCredentials.fromAnswer(site.issueTokens()),
        identity: const HermesClientIdentity(version: '2.0.0'),
      );
      final escaped = <Object>[];
      runZonedGuarded(
        silent.connection.start,
        (error, _) => escaped.add(error),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(silent.connection.state, isA<HermesConnecting>());
      await silent.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(escaped, isEmpty, reason: hasKey ? 'the socket' : 'the ticket');
    }
  });

  test('a refusal and a wrong code change nothing', () async {
    await expectLater(
      remote.signIn(
        openBrowser: (uri) async {
          await site.browse(
            uri,
            answer: {
              'error': 'access_denied',
              'state': uri.queryParameters['state']!,
            },
          );
        },
      ),
      throwsA(
        isA<SignInRefused>().having((e) => e.error, 'error', 'access_denied'),
      ),
    );
    await expectLater(
      remote.signIn(
        openBrowser: (uri) async {
          await site.browse(
            uri,
            answer: {'code': 'stolen', 'state': uri.queryParameters['state']!},
          );
        },
      ),
      throwsA(isA<SignInRefused>()),
    );
    expect(store.credentials, isNull);
  });

  test('an answer from another provider is refused', () async {
    await expectLater(
      remote.signIn(provider: 'github', openBrowser: site.browse),
      throwsA(isA<SignInRefused>()),
    );
    expect(store.credentials, isNull);
  });

  test('only the first answer with the right state counts', () async {
    final loopback = await LoopbackSignIn.start();
    final code = loopback.code();
    final page = Uri(
      scheme: 'http',
      host: 'h',
      queryParameters: {
        'redirect_uri': '${loopback.redirectUri}',
        'state': loopback.state,
      },
    );
    Future<int> answer(String code, String state) async => (await site.browse(
      page,
      answer: {'code': code, 'state': state},
    )).statusCode;
    expect(await answer('evil', 'guess'), 400);
    expect(await answer('good', loopback.state), 200);
    expect(await answer('late', loopback.state), 410);
    expect(await code, 'good');
    await loopback.close();
    await expectLater(site.browse(page), throwsA(isA<SocketException>()));
  });

  test('an unreadable answer is refused and does not end the wait', () async {
    final loopback = await LoopbackSignIn.start();
    final code = loopback.code();
    final client = HttpClient();
    for (final query in ['state=%FF', 'state=%zz', 'code=%C3%28']) {
      final request = await client.openUrl('GET', loopback.redirectUri);
      // Uri would repair the escapes.
      await request.close().then((response) => response.drain<void>());
      final socket = await Socket.connect(
        '127.0.0.1',
        loopback.redirectUri.port,
      );
      socket.write('GET /callback?$query HTTP/1.1\r\nHost: x\r\n\r\n');
      final answer = await socket.first;
      expect(String.fromCharCodes(answer), startsWith('HTTP/1.1 400'));
      socket.destroy();
    }
    client.close();
    final answered = await HttpClient().getUrl(
      loopback.redirectUri.replace(
        queryParameters: {'code': 'good', 'state': loopback.state},
      ),
    );
    await (await answered.close()).drain<void>();
    expect(await code, 'good');
    await loopback.close();
  });

  test('giving up while the browser opens is noticed', () async {
    final token = CancelToken();
    final opening = Completer<void>();
    final signIn = expectLater(
      remote.signIn(cancel: token, openBrowser: (_) => opening.future),
      throwsA(isA<CancelledException>()),
    );
    await pumpEventQueue();
    token.cancel();
    await signIn;
    opening.complete();
  });

  test('giving up frees the port at once', () async {
    final token = CancelToken();
    late Uri redirect;
    await expectLater(
      remote.signIn(
        cancel: token,
        openBrowser: (uri) async {
          redirect = Uri.parse(uri.queryParameters['redirect_uri']!);
          token.cancel();
        },
      ),
      throwsA(isA<CancelledException>()),
    );
    await expectLater(
      Socket.connect('127.0.0.1', redirect.port),
      throwsA(isA<SocketException>()),
    );
  });

  test('nothing keeps waiting after giving up', () async {
    final timers = <Timer>[];
    await runZoned(
      () async {
        final token = CancelToken();
        await expectLater(
          remote.signIn(
            cancel: token,
            openBrowser: (_) async => token.cancel(),
          ),
          throwsA(isA<CancelledException>()),
        );
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          if (duration >= const Duration(minutes: 1)) timers.add(timer);
          return timer;
        },
      ),
    );
    await pumpEventQueue();
    expect(timers, isNotEmpty);
    expect(timers.where((timer) => timer.isActive), isEmpty);
  });

  test('a page that answers for the server is not a busy server', () async {
    site.routes['POST /auth/native/token'] = (request, _) async {
      request.response
        ..statusCode = 403
        ..headers.contentType = ContentType.html
        ..write('<html>Blocked</html>');
      await request.response.close();
    };
    await expectLater(
      remote.signIn(
        openBrowser: (uri) async {
          await site.browse(uri);
        },
      ),
      throwsA(
        isA<HermesFailure>().having(
          (f) => f.kind,
          'kind',
          HermesFailureKind.wrongAddress,
        ),
      ),
    );
  });

  test('a browser that cannot be opened is not a hanging sign-in', () async {
    await expectLater(
      remote.signIn(openBrowser: (_) => throw const FormatException('none')),
      throwsFormatException,
    );
  });

  group('a socket that is refused', () {
    void useSignIn() =>
        store.credentials = SignInCredentials.fromAnswer(site.issueTokens());

    test('by origin says so', () async {
      useSignIn();
      site.socketStatus = 403;
      expect(await dialFailure(), HermesFailureKind.refused);
    });

    test('once gets another ticket', () async {
      useSignIn();
      site.socketRefusals = 1;
      remote.connection.start();
      while (site.sockets.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(
        site.paths.where((path) => path == 'POST /api/auth/ws-ticket'),
        hasLength(2),
      );
    });

    test('by a server that is starting is tried again', () async {
      useSignIn();
      site
        ..socketStatus = 403
        ..gatewayState = 'starting';
      expect(await dialFailure(), HermesFailureKind.serverBusy);
    });

    test('for lack of a sign-in asks for one', () async {
      expect(await dialFailure(), HermesFailureKind.signInNeeded);
      expect(site.seen, isEmpty);
    });

    test('for a key where people sign in asks for a sign-in', () async {
      store.credentials = const AccessKeyCredentials('key');
      expect(await dialFailure(), HermesFailureKind.signInNeeded);
    });

    test('for a wrong key asks for another', () async {
      site.requiresSignIn = false;
      store.credentials = const AccessKeyCredentials('wrong');
      expect(await dialFailure(), HermesFailureKind.signInNeeded);
    });

    test('by a server without sockets names its age', () async {
      useSignIn();
      site.socketStatus = 404;
      expect(await dialFailure(), HermesFailureKind.serverTooOld);
    });

    test('by a server without the ticket protocol as well', () async {
      useSignIn();
      site.confirmsProtocol = false;
      expect(await dialFailure(), HermesFailureKind.serverTooOld);
    });
  });
}
