import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/fake_runtime.dart';
import 'support/raw_http.dart';

final class _Network implements NetworkView {
  List<LocalAddress> now = const [];

  @override
  Future<List<LocalAddress>> addresses() async => now;
}

/// The address of this machine on its network, if it has one.
Future<InternetAddress?> _otherAddress() async => [
  for (final interface in await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  ))
    for (final address in interface.addresses)
      if (!address.isLoopback) address,
].firstOrNull;

void main() {
  late FakeRuntime runtime;
  late ClientStore clients;
  late _Network network;
  late ClawGateway gateway;

  Future<void> start([JsonMap settings = const {}]) async {
    runtime = FakeRuntime(
      gateway: {'port': 0, 'openclaw_port': 0, ...settings},
    );
    clients = ClientStore(GatewayDb.memory());
    network = _Network();
    gateway = ClawGateway(runtime: runtime, clients: clients, network: network);
    await gateway.start();
  }

  tearDown(() => gateway.close());

  PortStatus port(GatewayPort use) =>
      gateway.status.ports.firstWhere((p) => p.use == use);

  int hermes() => port(GatewayPort.hermes).port;

  group('ports', () {
    test('serve this phone only, unless the owner wants more', () async {
      await start();
      expect(gateway.status.reach, GatewayReach.loopback);
      expect(gateway.status.ports.map((p) => p.use), [
        GatewayPort.hermes,
        GatewayPort.openClaw,
      ]);
      expect(port(GatewayPort.hermes).addresses, contains('127.0.0.1'));
      expect(port(GatewayPort.hermes).problem, isNull);
      final other = await _otherAddress();
      if (other != null) {
        await expectLater(
          Socket.connect(other, hermes()),
          throwsA(isA<SocketException>()),
        );
      }
    });

    test('follow the settings while running', () async {
      await start({'enabled': false});
      expect(gateway.status.ports, isEmpty);
      runtime.config.set('enabled', true);
      await gateway.changes.first;
      expect((await rawHttp(hermes(), path: '/')).status, 200);
      final before = hermes();

      final other = await _otherAddress();
      if (other != null) {
        network.now = [LocalAddress(address: other, interface: 'wlan0')];
        runtime.config.set('lan', true);
        final status = await gateway.changes.first;
        expect(status.reach, GatewayReach.network);
        expect(status.networks.single.address, other);
        expect(hermes(), before);
        (await Socket.connect(other, hermes())).destroy();

        network.now = const [];
        await gateway.networkChanged();
        expect(gateway.status.networks, isEmpty);
        await expectLater(
          Socket.connect(other, hermes()),
          throwsA(isA<SocketException>()),
        );
      }

      runtime.config.set('enabled', false);
      await gateway.changes.first;
      await expectLater(
        Socket.connect('127.0.0.1', before),
        throwsA(isA<SocketException>()),
      );
    });

    test('new names are accepted without a restart', () async {
      await start();
      Future<int> asName() async => (await rawHttp(
        hermes(),
        headers: {'Host': 'claw.example.com'},
      )).status;
      expect(await asName(), 400);
      runtime.config.set('allowed_hosts', ['claw.example.com']);
      await gateway.changes.first;
      expect(await asName(), 200);
    });

    test('the API server is a port of its own, off by default', () async {
      await start();
      runtime.config
        ..set('peer_api_port', 0)
        ..set('peer_api', true);
      await gateway.changes.firstWhere((s) => s.ports.length == 3);
      final reply = await rawHttp(port(GatewayPort.apiServer).port);
      expect(reply.status, 404);
    });

    test('a port that is taken is explained', () async {
      final taken = await ServerSocket.bind('127.0.0.1', 0);
      await start({'port': taken.port});
      expect(port(GatewayPort.hermes).isListening, isFalse);
      expect(
        port(GatewayPort.hermes).problem,
        'Another app already uses this port',
      );
      expect(port(GatewayPort.openClaw).isListening, isTrue);
      await taken.close();
      await gateway.resumed();
      expect(port(GatewayPort.hermes).problem, isNull);
      expect(port(GatewayPort.hermes).isListening, isTrue);
    });

    test('a port that is taken is not used by halves', () async {
      final taken = await ServerSocket.bind('127.0.0.1', 0);
      await start({'port': taken.port});
      network.now = [
        LocalAddress(address: InternetAddress('127.0.0.2'), interface: 'wlan0'),
      ];
      runtime.config.set('lan', true);
      await gateway.changes.first;
      expect(gateway.status.reach, GatewayReach.network);
      expect(port(GatewayPort.hermes).addresses, isEmpty);
      expect(
        port(GatewayPort.hermes).problem,
        'Another app already uses this port',
      );
      expect(port(GatewayPort.openClaw).addresses, contains('127.0.0.2'));
      await taken.close();
    });
  });

  group('signing in', () {
    Future<RawReply> post(String path, JsonMap body, {String? token}) =>
        rawHttp(
          hermes(),
          method: 'POST',
          path: path,
          headers: {
            'Content-Type': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
          body: jsonEncode(body),
        );

    const verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
    const authorize =
        '/auth/native/authorize?code_challenge_method=S256'
        '&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM'
        '&redirect_uri=http%3A%2F%2F127.0.0.1%3A5000%2Fcb&state=s1';

    /// Goes through the browser part and returns the address of its page.
    Future<String> openPage() async {
      final reply = await rawHttp(hermes(), path: authorize);
      expect(reply.status, 302);
      return reply.headers['location']!;
    }

    test('from the browser to the tokens, and out again', () async {
      await start();
      final providers = await rawHttp(hermes(), path: '/api/auth/providers');
      expect((providers.json! as Map)['providers'], [
        {
          'name': 'flutterclaw',
          'display_name': 'FlutterClaw (approve on the phone)',
          'supports_password': false,
        },
      ]);

      final page = await openPage();
      final html = await rawHttp(hermes(), path: page);
      expect(html.status, 200);
      final number = RegExp(r'class="code"[^>]*>(\d\d)<')
          .firstMatch(html.body)!
          .group(1)!;
      final request = gateway.context.signIns.waiting.single;
      expect(request.choices, contains(number));

      final handle = Uri.parse(page).queryParameters['page']!;
      final waiting = rawHttp(hermes(), path: '/auth/native/wait?page=$handle');
      gateway.context.signIns.approve(request.id, choice: number);
      final step = (await waiting).json! as Map;
      expect(step['status'], 'approved');
      final code = Uri.parse(step['location'] as String)
          .queryParameters['code'];

      final tokens = await post('/auth/native/token', {
        'code': code,
        'code_verifier': verifier,
      });
      expect(tokens.status, 200);
      final body = tokens.json! as Map;
      expect(body.keys.toSet(), {
        'access_token',
        'refresh_token',
        'token_type',
        'expires_at',
        'provider',
        'user_id',
      });
      expect(body['token_type'], 'Bearer');
      expect(body['expires_at'], isA<int>());
      expect(tokens.headers['x-hermes-login-id'], startsWith('native:'));
      final access = body['access_token'] as String;

      final me = await rawHttp(
        hermes(),
        path: '/api/auth/me',
        headers: {'Authorization': 'Bearer $access'},
      );
      expect(me.status, 200);
      expect((me.json! as Map)['provider'], 'flutterclaw');

      final ticket = await post('/api/auth/ws-ticket', const {}, token: access);
      expect((ticket.json! as Map)['ttl_seconds'], 30);

      final renewed = await post('/auth/native/refresh', {
        'refresh_token': body['refresh_token'],
        'provider': 'flutterclaw',
      });
      final fresh = (renewed.json! as Map)['access_token'] as String;
      expect(fresh, isNot(access));

      final out = await post('/auth/native/logout', {'access_token': fresh});
      expect(out.json, {'revoked': true});
      final after = await rawHttp(
        hermes(),
        path: '/api/auth/me',
        headers: {'Authorization': 'Bearer $fresh'},
      );
      expect(after.status, 401);
      expect((after.json! as Map)['error'], 'session_expired');
      expect(clients.clients, isEmpty);
    });

    test('a refusal on the phone reaches the program', () async {
      await start();
      final page = await openPage();
      gateway.context.signIns.deny(gateway.context.signIns.waiting.single.id);
      final reply = await rawHttp(hermes(), path: page);
      expect(reply.status, 302);
      expect(
        reply.headers['location'],
        'http://127.0.0.1:5000/cb?error=access_denied&state=s1',
      );
    });

    test('the errors are those of Hermes', () async {
      await start();
      Future<(int, Object?)> get(String path) async {
        final reply = await rawHttp(hermes(), path: path);
        return (reply.status, (reply.json! as Map)['detail']);
      }

      const base = '/auth/native/authorize';
      expect(await get(base), (400, 'code_challenge_method must be S256'));
      expect(await get('$base?code_challenge_method=S256'), (
        400,
        'code_challenge required',
      ));
      expect(
        await get(
          '$base?code_challenge_method=S256&code_challenge=x'
          '&redirect_uri=http%3A%2F%2Flocalhost%3A1%2F',
        ),
        (
          400,
          'native redirect_uri host must be a loopback IP literal '
              '(127.0.0.1 / ::1)',
        ),
      );
      expect(await get('$authorize&provider=other'), (
        404,
        "Unknown provider: 'other'",
      ));
      expect(await get('/api/nothing'), (401, 'Unauthorized'));
      final bad = await post('/auth/native/token', {
        'code': 'x',
        'code_verifier': 'y',
      });
      expect(bad.status, 400);
      expect(bad.json, {'detail': 'Invalid or expired authorization code.'});
      final old = await post('/auth/native/refresh', {'refresh_token': 'x'});
      expect(old.status, 401);
      expect((old.json! as Map)['error'], 'session_expired');
      expect((await post('/auth/native/refresh', const {})).status, 400);
      expect(gateway.context.signIns.waiting, isEmpty);
    });

    test('a page loaded in advance does not ring the phone', () async {
      await start();
      final reply = await rawHttp(
        hermes(),
        path: authorize,
        headers: {'Sec-Purpose': 'prefetch;prerender'},
      );
      expect(reply.status, 503);
      expect(gateway.context.signIns.waiting, isEmpty);
    });

    test('a page of a stranger does not ring the phone', () async {
      await start();
      for (final headers in [
        {'Sec-Fetch-Dest': 'image'},
        {'Sec-Fetch-Dest': 'iframe'},
        {'Sec-Fetch-Dest': 'empty'},
        // What browsers send to an address of the network has no such header.
        {'Accept': 'image/avif,image/webp,*/*;q=0.8'},
      ]) {
        final reply = await rawHttp(
          hermes(),
          path: authorize,
          headers: headers,
        );
        expect(reply.status, 403, reason: '$headers');
      }
      expect(gateway.context.signIns.waiting, isEmpty);
      final page = await rawHttp(
        hermes(),
        path: authorize,
        headers: {
          'Sec-Fetch-Dest': 'document',
          'Accept': 'text/html,application/xhtml+xml,image/avif,*/*;q=0.8',
        },
      );
      expect(page.status, 302);
    });

    test('the page trusts nothing it shows', () async {
      await start();
      runtime.host.status = const DeviceStatus(
        deviceName: '<script>alert(1)</script>',
        model: 'Test',
        platform: 'linux',
        osVersion: '1',
        appVersion: '2.0.0',
        timeZone: 'UTC',
        locale: 'en',
        batteryPercent: 80,
        isCharging: false,
      );
      final html = await rawHttp(hermes(), path: await openPage());
      expect(html.body, isNot(contains('<script>alert')));
      expect(html.body, contains('&lt;script&gt;alert'));
      final policy = html.headers['content-security-policy']!;
      final nonce = RegExp("script-src 'nonce-([^']+)'").firstMatch(policy)![1];
      expect(html.body, contains('<script nonce="$nonce">'));
      expect(policy, contains("default-src 'none'"));
      expect(html.headers['referrer-policy'], 'no-referrer');
    });

    test('speaks the language of the phone', () async {
      await start();
      Future<String> page() async => (await rawHttp(
        hermes(),
        path: '/',
        headers: {'Accept-Language': 'es-AR,es;q=0.9,en;q=0.8'},
      )).body;
      final english = await page();
      expect(english, contains('<html lang="en">'));
      expect(english, contains('Test phone'));

      runtime.host.phrases = const Phrases(
        language: 'ar',
        translations: {'This is {device}': '<b> {device}'},
      );
      final arabic = await page();
      expect(arabic, contains('<html lang="ar" dir="rtl">'));
      expect(arabic, contains('&lt;b&gt; \u2068Test phone\u2069'));
    });
  });

  group('the Hermes surface', () {
    test('tells what is missing, and what was wrong', () async {
      await start();
      final key = clients.createKey(label: 'x');
      Future<RawReply> get(String path, [String? token]) => rawHttp(
        hermes(),
        path: path,
        headers: {if (token != null) 'Authorization': 'Bearer $token'},
      );
      expect((await get('/api/auth/me')).json, {
        'error': 'unauthenticated',
        'detail': 'Unauthorized',
        'reason': 'no_cookie',
        'login_url': '/login',
      });
      expect((await get('/api/auth/me', 'wrong')).json, {
        'error': 'session_expired',
        'detail': 'Unauthorized',
        'reason': 'invalid_or_expired_session',
        'login_url': '/login',
      });
      expect((await get('/api/auth/me', key.token)).status, 200);
      final missing = await get('/api/something/new', key.token);
      expect(missing.status, 404);
      expect(missing.json, {
        'detail': 'No such API endpoint: /api/something/new',
      });
      final method = await rawHttp(
        hermes(),
        method: 'DELETE',
        path: '/api/auth/providers',
        headers: {'Authorization': 'Bearer ${key.token}'},
      );
      expect(method.status, 405);
      expect(method.headers['allow'], 'GET');
    });

    test('a socket needs a credential, and gets a bare refusal', () async {
      await start();
      final reply = await rawHttp(
        hermes(),
        path: '/api/ws?token=wrong',
        headers: {
          'Connection': 'Upgrade',
          'Upgrade': 'websocket',
          'Sec-WebSocket-Version': '13',
          'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==',
        },
      );
      expect(reply.status, 403);
      expect(reply.body, isEmpty);
    });
  });

  test('the app needs neither a network nor a credential', () async {
    await start({'enabled': false});
    final me = await gateway.callFromApp(HttpCall('GET', '/api/auth/me'));
    expect(me.status, 200);
    expect((await gateway.callFromApp(HttpCall('GET', '/x'))).status, 404);
  });

  test('closing is final and can be repeated', () async {
    await start();
    final at = hermes();
    await gateway.close();
    await gateway.close();
    await expectLater(
      Socket.connect('127.0.0.1', at),
      throwsA(isA<SocketException>()),
    );
  });
}
