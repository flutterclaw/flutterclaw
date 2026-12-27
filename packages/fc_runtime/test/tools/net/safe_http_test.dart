import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_runtime/src/tools/net/safe_http.dart';

import '../support/tool_fixture.dart';
import '../support/web_server.dart';

Matcher failsWith(String text, {bool? wasSent}) => throwsA(
  isA<SafeHttpException>()
      .having((error) => error.message, 'message', contains(text))
      .having((error) => error.wasSent, 'wasSent', wasSent ?? anything),
);

void main() {
  late TestServer server;
  late SafeHttp http;

  setUp(() async {
    server = await TestServer.start();
    http = testHttp();
    addTearDown(http.close);
  });

  Future<String> get(
    Uri url, {
    Map<String, String> credentials = const {},
  }) async {
    final response = await http.send(
      'GET',
      url,
      cancel: CancelToken.never,
      credentials: credentials,
    );
    final body = await response.read(maxBytes: 100000);
    return utf8.decode(body.bytes);
  }

  test('reaches a public server under its own name', () async {
    server.text('/', 'hello');
    expect(await get(server.url('/')), 'hello');
    expect(server.requests.single.headers['host'], 'site.test:${server.port}');
  });

  group('refuses', () {
    const local = 'local network cannot be requested';

    test('a name that resolves to a private address', () async {
      await expectLater(
        get(server.url('/', host: 'inside.example')),
        failsWith(local, wasSent: false),
      );
      expect(server.requests, isEmpty);
    });

    test('a name with one private address among public ones', () async {
      await expectLater(
        get(server.url('/', host: 'rebind.example')),
        failsWith(local, wasSent: false),
      );
      expect(server.requests, isEmpty);
    });

    test('an address of this phone', () async {
      await expectLater(
        get(Uri.parse('http://127.0.0.2:${server.port}/')),
        failsWith(local),
      );
      await expectLater(
        get(Uri.parse('http://[::ffff:127.0.0.2]:${server.port}/')),
        failsWith(local),
      );
    });

    test('a redirect to a private address', () async {
      final inside = await TestServer.start(address: '127.0.0.2');
      inside.text('/secret', 'the secret');
      server
        ..redirect('/a', 'http://127.0.0.2:${inside.port}/secret')
        ..redirect('/b', '${inside.url('/secret', host: 'inside.example')}')
        ..redirect('/c', 'http://localhost:${inside.port}/secret');
      for (final path in ['/a', '/b', '/c']) {
        await expectLater(get(server.url(path)), failsWith(local));
      }
      expect(inside.requests, isEmpty);
    });

    test('a redirect to another scheme', () async {
      server.redirect('/', 'file:///etc/passwd');
      await expectLater(get(server.url('/')), failsWith('Only http and https'));
    });

    test('endless redirects', () async {
      server.redirect('/', '/');
      await expectLater(get(server.url('/')), failsWith('too often'));
      expect(server.requests, hasLength(6));
    });

    test('a metadata server, even a configured one', () async {
      final url = Uri.parse('http://169.254.169.254/latest');
      await expectLater(
        http.send(
          'GET',
          url,
          cancel: CancelToken.never,
          reach: ConfiguredReach(url),
        ),
        failsWith(local, wasSent: false),
      );
    });

    test('headers that change the request itself', () async {
      for (final headers in [
        {'Host': 'other.test'},
        {'Transfer-Encoding': 'chunked'},
      ]) {
        await expectLater(
          http.send(
            'GET',
            server.url('/'),
            cancel: CancelToken.never,
            headers: headers,
          ),
          failsWith('cannot be set', wasSent: false),
        );
      }
    });

    test('headers with characters that end or break them', () async {
      for (final value in ['b\r\nInjected: yes', 'a\u0000', 'año', '€']) {
        await expectLater(
          http.send(
            'GET',
            server.url('/'),
            cancel: CancelToken.never,
            headers: {'X-A': value},
          ),
          failsWith('"x-a" has characters', wasSent: false),
        );
      }
      expect(server.requests, isEmpty);
    });
  });

  test('a configured server may be private, but its redirects may not leave '
      'it', () async {
    final inside = await TestServer.start(address: '127.0.0.2');
    final other = await TestServer.start(address: '127.0.0.2');
    inside
      ..text('/ok', 'fine')
      ..redirect('/same', '/ok')
      ..redirect('/other', 'http://127.0.0.2:${other.port}/');
    final base = Uri.parse('http://127.0.0.2:${inside.port}');
    Future<SafeHttpResponse> send(String path) => http.send(
      'GET',
      base.resolve(path),
      cancel: CancelToken.never,
      reach: ConfiguredReach(base),
    );
    expect((await send('/same')).status, 200);
    await expectLater(send('/other'), failsWith('local network'));
    expect(other.requests, isEmpty);
    // The open connection to the private server is of no use to a request
    // that may only reach public ones.
    await expectLater(get(base.resolve('/ok')), failsWith('local network'));
  });

  group('credentials', () {
    test('stay with their server when it redirects elsewhere', () async {
      final other = await TestServer.start();
      other.text('/', 'other');
      server
        ..redirect('/away', '${other.url('/')}')
        ..redirect('/home', '/there')
        ..text('/there', 'home');
      const token = {'Authorization': 'Bearer secret', 'X-Api-Key': 'k'};
      await get(server.url('/away'), credentials: token);
      expect(
        other.requests.single.headers.keys,
        isNot(contains('authorization')),
      );
      expect(other.requests.single.headers.keys, isNot(contains('x-api-key')));
      await get(server.url('/home'), credentials: token);
      expect(server.requests.last.headers['authorization'], 'Bearer secret');
    });

    test('a body is not handed on to another server', () async {
      final other = await TestServer.start();
      server.redirect('/', '${other.url('/')}', status: 307);
      await expectLater(
        http.send(
          'POST',
          server.url('/'),
          cancel: CancelToken.never,
          body: utf8.encode('private'),
        ),
        failsWith('wants the data to be sent to'),
      );
      expect(other.requests, isEmpty);
    });

    test('a 303 turns a POST into a GET without a body', () async {
      server
        ..redirect('/', '/done', status: 303)
        ..text('/done', 'ok');
      await http.send(
        'POST',
        server.url('/'),
        cancel: CancelToken.never,
        body: utf8.encode('x'),
        headers: {'Content-Type': 'text/plain'},
      );
      final last = server.requests.last;
      expect(last.method, 'GET');
      expect(last.body, '');
      expect(last.headers.keys, isNot(contains('content-type')));
    });
  });

  test('a body is cut at the limit', () async {
    server.text('/', 'x' * 5000);
    final response = await http.send(
      'GET',
      server.url('/'),
      cancel: CancelToken.never,
    );
    final (:bytes, :wasCut) = await response.read(maxBytes: 1000);
    expect(bytes, hasLength(1000));
    expect(wasCut, isTrue);
  });

  test('a compressed body is limited by its real size', () async {
    server.routes['/'] = (request, _) {
      request.response.headers
        ..set('content-type', 'text/plain')
        ..set('content-encoding', 'gzip');
      request.response.add(gzip.encode(List.filled(5000000, 65)));
    };
    final response = await http.send(
      'GET',
      server.url('/'),
      cancel: CancelToken.never,
    );
    final (:bytes, :wasCut) = await response.read(maxBytes: 10000);
    expect(bytes, hasLength(10000));
    expect(wasCut, isTrue);
  });

  test('gives up when the server does not answer in time', () async {
    final hang = Completer<void>();
    addTearDown(hang.complete);
    server.routes['/'] = (_, _) => hang.future;
    await expectLater(
      http.send(
        'GET',
        server.url('/'),
        cancel: CancelToken.never,
        timeout: const Duration(milliseconds: 30),
      ),
      failsWith('did not answer within', wasSent: true),
    );
  });

  test('cancelling ends a request and a body that is being read', () async {
    final hang = Completer<void>();
    addTearDown(hang.complete);
    final arrived = Completer<void>();
    server
      ..routes['/hang'] = (_, _) {
        arrived.complete();
        return hang.future;
      }
      ..routes['/slow'] = (request, _) async {
        request.response.bufferOutput = false;
        request.response.write('start');
        await request.response.flush();
        await hang.future;
      };
    final first = CancelToken();
    final request = http.send('GET', server.url('/hang'), cancel: first);
    unawaited(arrived.future.then((_) => first.cancel('stop')));
    await expectLater(request, throwsA(isA<CancelledException>()));

    final second = CancelToken();
    final response = await http.send(
      'GET',
      server.url('/slow'),
      cancel: second,
    );
    final body = response.read(maxBytes: 1000);
    second.cancel('stop');
    await expectLater(body, throwsA(isA<CancelledException>()));
  });

  test('refuses a certificate it cannot check', () async {
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(_certificate))
      ..usePrivateKeyBytes(utf8.encode(_key));
    final secure = await HttpServer.bindSecure('127.0.0.1', 0, context);
    addTearDown(() => secure.close(force: true));
    secure.listen((request) {
      request.response.write('secure');
      unawaited(request.response.close());
    }, onError: (Object _) {});
    final url = Uri.parse('https://site.test:${secure.port}/');
    await expectLater(get(url), failsWith('certificate', wasSent: false));

    // The same certificate is fine once its issuer is known, which shows that
    // the name is checked although the connection goes to an address.
    final trusting = SafeHttp(
      resolve: resolveTestHost,
      isPublic: (_) => true,
      securityContext: SecurityContext()
        ..setTrustedCertificatesBytes(utf8.encode(_certificate)),
    );
    addTearDown(trusting.close);
    final ok = await trusting.send('GET', url, cancel: CancelToken.never);
    expect(ok.status, 200);
    await expectLater(
      trusting.send(
        'GET',
        Uri.parse('https://wrong.test:${secure.port}/'),
        cancel: CancelToken.never,
      ),
      failsWith('certificate'),
    );
  });

  test('nothing is sent after closing', () async {
    http.close();
    await expectLater(get(server.url('/')), failsWith('', wasSent: false));
  });
}

/// A certificate made for this test only, valid for `site.test`.
const String _certificate = '''
-----BEGIN CERTIFICATE-----
MIIBlTCCATugAwIBAgIUV/XighSjvtCTtCw17WCGi6/hyFIwCgYIKoZIzj0EAwIw
FDESMBAGA1UEAwwJc2l0ZS50ZXN0MCAXDTI2MTIyNzAwNDQzMVoYDzIxMjYxMjAz
MDA0NDMxWjAUMRIwEAYDVQQDDAlzaXRlLnRlc3QwWTATBgcqhkjOPQIBBggqhkjO
PQMBBwNCAATFKCjjDXfgtJTRACcyBzoqwrpSQTpyYrInGQR3JMLZGNSO+oumteRe
aDi5D/941b9Q/hpaoR+tFfzE/Jjy+5jzo2kwZzAdBgNVHQ4EFgQUSF2cmJIsbV33
O/Ych8Y0cgKqqCowHwYDVR0jBBgwFoAUSF2cmJIsbV33O/Ych8Y0cgKqqCowDwYD
VR0TAQH/BAUwAwEB/zAUBgNVHREEDTALgglzaXRlLnRlc3QwCgYIKoZIzj0EAwID
SAAwRQIgQd2/3kLtGIrbmKycQkEzukSGoFJaecp60JmI4ujLx4sCIQD2ewjsWp7W
6JdE1RN5taWexAwpjzaSE28UC+mB/KAD1w==
-----END CERTIFICATE-----
''';

const String _key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg8vWjgqVRFQobKxPb
cUOhHTm4+GyFBl1qBCCheXIhnC6hRANCAATFKCjjDXfgtJTRACcyBzoqwrpSQTpy
YrInGQR3JMLZGNSO+oumteReaDi5D/941b9Q/hpaoR+tFfzE/Jjy+5jz
-----END PRIVATE KEY-----
''';
