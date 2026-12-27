import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_phone/src/tools/web/web_addresses.dart';
import 'package:fc_phone/src/tools/web/web_gate.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late WebGate gate;
  final seen = <String>[];
  var allowed = <String>{};

  setUp(() async {
    seen.clear();
    allowed = {'site.test'};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = await utf8.decodeStream(request);
      seen.add(
        '${request.method} ${request.uri} ${request.headers.host} '
        '${request.headers.value('proxy-connection')} $body',
      );
      request.response.write('hello');
      await request.response.close();
    });
    gate = await WebGate.open(
      WebAddresses(
        allowedHosts: () => allowed,
        // This machine plays the server, so only allowed hosts reach it.
        lookup: (_) async => [InternetAddress.loopbackIPv4],
      ),
    );
  });
  tearDown(() async {
    await gate.close();
    await server.close(force: true);
  });

  HttpClient client() {
    final client = HttpClient()
      ..findProxy = (_) => 'PROXY ${gate.address.authority}';
    addTearDown(() => client.close(force: true));
    return client;
  }

  Future<(int, String)> get(HttpClient client, String url) async {
    final response = await (await client.getUrl(Uri.parse(url))).close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  /// Sends [text] as it is and returns everything that comes back.
  Future<String> raw(String text, {String? after}) async {
    final socket = await Socket.connect(gate.address.host, gate.address.port);
    final got = StringBuffer();
    final done = Completer<void>();
    var isSent = false;
    socket.listen(
      (bytes) {
        got.write(latin1.decode(bytes));
        if (after != null && !isSent) {
          isSent = true;
          socket.write(after);
        }
      },
      onDone: done.complete,
      onError: (Object _) {
        if (!done.isCompleted) done.complete();
      },
    );
    socket.write(text);
    await done.future.timeout(const Duration(seconds: 10));
    socket.destroy();
    return '$got';
  }

  test('passes requests on without what is only for the proxy', () async {
    final http = client();
    expect(await get(http, 'http://site.test:${server.port}/a?b=1'), (
      200,
      'hello',
    ));
    final post = await http.postUrl(
      Uri.parse('http://site.test:${server.port}/p'),
    );
    post.write('x' * 100000);
    expect((await post.close()).statusCode, 200);
    expect(seen.first, startsWith('GET /a?b=1 site.test null'));
    expect(seen.last, hasLength(greaterThan(100000)));
  });

  /// A server that says [answer] to whatever it hears.
  Future<(int port, StringBuffer heard)> says(String answer) async {
    final heard = StringBuffer();
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) {
      socket.listen((bytes) {
        heard.write(latin1.decode(bytes));
        socket.write(answer);
      }, onError: (Object _) {});
    });
    return (server.port, heard);
  }

  test('a server does not get the next request, for another site', () async {
    allowed = {'evil.test', 'site.test'};
    final (port, heard) = await says(
      'HTTP/1.1 200 OK\r\nConnection: keep-alive\r\nKeep-Alive: timeout=99\r\n'
      'Content-Length: 2\r\n\r\nok',
    );
    // This client uses the connection to a proxy for all sites.
    final http = client();
    expect(await get(http, 'http://evil.test:$port/'), (200, 'ok'));
    final next = await http.getUrl(
      Uri.parse('http://site.test:${server.port}/'),
    );
    next.headers.set('cookie', 'session=secret');
    final answer = await (await next.close()).transform(utf8.decoder).join();
    expect('$heard', isNot(contains('secret')));
    expect(answer, 'hello');
  });

  test('passes on answers that are not quite in order', () async {
    final (port, _) = await says(
      'HTTP/1.1 103 Early Hints\r\nLink: x\r\n\r\n'
      'HTTP/1.1 407 Who are you\nProxy-Authenticate: Basic\nX-A: 1\n\nok',
    );
    final socket = await Socket.connect(gate.address.host, gate.address.port);
    socket.write('GET http://site.test:$port/ HTTP/1.1\r\n\r\n');
    final got = StringBuffer();
    await for (final bytes in socket.timeout(const Duration(seconds: 10))) {
      got.write(latin1.decode(bytes));
      if ('$got'.endsWith('ok')) break;
    }
    socket.destroy();
    expect(
      '$got',
      'HTTP/1.1 103 Early Hints\r\nLink: x\r\nConnection: close\r\n\r\n'
          'HTTP/1.1 407 Who are you\r\nX-A: 1\r\nConnection: close\r\n\r\nok',
    );
  });

  test('makes a tunnel to a host that is allowed', () async {
    final answer = await raw(
      'CONNECT site.test:${server.port} HTTP/1.1\r\n\r\n',
      after: 'GET /t HTTP/1.1\r\nHost: site.test\r\nConnection: close\r\n\r\n',
    );
    expect(answer, startsWith('HTTP/1.1 200 Connection established\r\n\r\n'));
    expect(answer, contains('hello'));
    expect(seen.single, startsWith('GET /t'));
  });

  test('refuses names that stand for this phone', () async {
    final (status, body) = await get(
      client(),
      'http://evil.test:${server.port}/',
    );
    expect(status, 403);
    expect(body, contains('local network'));
    for (final target in [
      'evil.test:${server.port}',
      '127.0.0.1:${server.port}',
      'localhost:${server.port}',
      '[::1]:${server.port}',
      '169.254.169.254:80',
    ]) {
      expect(
        await raw('CONNECT $target HTTP/1.1\r\n\r\n'),
        startsWith('HTTP/1.1 403'),
        reason: target,
      );
    }
    expect(seen, isEmpty);
  });

  test('refuses public addresses of this phone and its neighbors', () async {
    final sly = await WebGate.open(
      WebAddresses(lookup: (_) async => [InternetAddress('93.184.216.34')]),
      // A public address that turns out to be ours.
      connector: (_, port) =>
          Socket.connect(InternetAddress.loopbackIPv4, server.port),
    );
    addTearDown(sly.close);
    final http = HttpClient()
      ..findProxy = (_) => 'PROXY ${sly.address.authority}';
    addTearDown(() => http.close(force: true));
    final (status, body) = await get(http, 'http://evil.test/');
    expect(status, 403);
    expect(body, contains('local network'));
    expect(seen, isEmpty);

    bool same(String a, String b) =>
        isSameNetwork(InternetAddress(a), InternetAddress(b));
    expect(same('2001:db8:1:2::5', '2001:db8:1:2:aaaa::1'), isTrue);
    expect(same('2001:db8:1:2::5', '2001:db8:1:3::5'), isFalse);
    expect(same('93.184.216.34', '93.184.216.34'), isTrue);
    expect(same('10.0.0.2', '93.184.216.34'), isFalse);
    expect(same('::ffff:a00:2', '93.184.216.34'), isFalse);
  });

  test('stops allowing a host when the user takes it back', () async {
    final http = client();
    final url = 'http://site.test:${server.port}/';
    expect((await get(http, url)).$1, 200);
    allowed = {};
    expect((await get(http, url)).$1, 403);
  });

  test('answers nonsense and a dead server', () async {
    expect(await raw('hello\r\n\r\n'), startsWith('HTTP/1.1 400'));
    expect(await raw('GET / HTTP/1.1\r\n\r\n'), startsWith('HTTP/1.1 400'));
    expect(
      await raw('CONNECT a@site.test:1 HTTP/1.1\r\n\r\n'),
      startsWith('HTTP/1.1 400'),
    );
    expect(await raw('GET ${'x' * 100000}'), isEmpty);
    final port = server.port;
    await server.close(force: true);
    expect(
      await raw('CONNECT site.test:$port HTTP/1.1\r\n\r\n'),
      startsWith('HTTP/1.1 502'),
    );
  });

  test('ends open tunnels when it closes', () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    silent.listen((socket) => socket.listen((_) {}));
    final socket = await Socket.connect(gate.address.host, gate.address.port);
    final ended = Completer<void>();
    final opened = Completer<void>();
    socket
      ..listen(
        (_) => opened.complete(),
        onDone: ended.complete,
        onError: (Object _) => ended.complete(),
      )
      ..write('CONNECT site.test:${silent.port} HTTP/1.1\r\n\r\n');
    await opened.future;
    await gate.close();
    await ended.future.timeout(const Duration(seconds: 5));
    socket.destroy();
    await expectLater(
      Socket.connect(gate.address.host, gate.address.port),
      throwsA(isA<SocketException>()),
    );
  });
}
