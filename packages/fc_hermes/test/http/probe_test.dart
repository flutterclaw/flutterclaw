import 'dart:io';

import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

import '../support/fake_site.dart';

Matcher _failure(HermesFailureKind kind) =>
    throwsA(isA<HermesFailure>().having((f) => f.kind, 'kind', kind));

void main() {
  late FakeSite site;
  final probe = HermesServerProbe(
    (address) => IoRequester(address, userAgent: 'Test/1'),
  );

  setUp(() async => site = await FakeSite.start());
  tearDown(() => site.close());

  Future<void> answerWith(
    int status,
    String body, {
    Map<String, String> headers = const {},
  }) async {
    site.routes['GET /api/status'] = (request, _) async {
      final response = request.response..statusCode = status;
      headers.forEach(response.headers.set);
      response.write(body);
      await response.close();
    };
  }

  test('finds out how to get in', () async {
    final status = await probe.ask(site.address);
    expect(status.version, '1.0.6');
    expect(status.requiresSignIn, isTrue);
    expect(status.supportsBrowserSignIn, isTrue);
    expect(status.providers.single.label, 'Password');
    expect(site.seen.first.headers['user-agent'], 'Test/1');
  });

  test('says what is wrong with an address', () async {
    for (final (status, body, headers, kind) in [
      (
        200,
        '<html>Router</html>',
        {'content-type': 'text/html'},
        HermesFailureKind.wrongAddress,
      ),
      (200, '{"ok":true}', <String, String>{}, HermesFailureKind.wrongAddress),
      (404, '', <String, String>{}, HermesFailureKind.wrongAddress),
      (
        400,
        '{"detail":"Invalid Host header"}',
        <String, String>{},
        HermesFailureKind.wrongAddress,
      ),
      (502, '', <String, String>{}, HermesFailureKind.serverBusy),
    ]) {
      await answerWith(status, body, headers: headers);
      await expectLater(
        probe.ask(site.address),
        _failure(kind),
        reason: '$status $body',
      );
    }
  });

  test('a redirect is reported and not followed', () async {
    await answerWith(302, '', headers: {'location': 'https://login.example/x'});
    await expectLater(
      probe.ask(site.address),
      throwsA(
        isA<HermesFailure>()
            .having((f) => f.kind, 'kind', HermesFailureKind.redirected)
            .having(
              (f) => '${f.redirectedTo}',
              'to',
              'https://login.example/x',
            ),
      ),
    );
    expect(site.seen, hasLength(1));
  });

  test('a closed port is unreachable', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    await expectLater(
      probe.ask(GatewayAddress.parse('http://127.0.0.1:$port')),
      _failure(HermesFailureKind.unreachable),
    );
  });

  test('a broken handshake is only final if it can never succeed', () async {
    for (final (answer, kind) in [
      ('HTTP/1.1 400 Bad Request\r\n\r\n', HermesFailureKind.tls),
      // The network, or a proxy that is starting.
      ('', HermesFailureKind.unreachable),
    ]) {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((socket) {
        socket.done.ignore();
        socket.listen((_) async {
          socket.write(answer);
          await socket.flush();
          socket.destroy();
        }, onError: (_) {});
      });
      final address = GatewayAddress.parse('https://127.0.0.1:${server.port}');
      await expectLater(probe.ask(address), _failure(kind));
      await server.close();
    }
  });

  test('servers in trouble are worth another try', () async {
    for (final status in [408, 429, 500, 503, 520, 530]) {
      await answerWith(
        status,
        '<html>Oops</html>',
        headers: {'content-type': 'text/html'},
      );
      await expectLater(
        probe.ask(site.address),
        throwsA(
          isA<HermesFailure>().having((f) => f.isTransient, 'transient', true),
        ),
        reason: '$status',
      );
    }
  });

  test('a redirect never shows what the server was sent', () async {
    for (final (location, shown) in [
      ('https://u:p@login.example:8443/x?token=secret#y', 'login.example:8443'),
      ('/login?next=/api/ws%3Ftoken%3Dsecret', 'null'),
    ]) {
      await answerWith(302, '', headers: {'location': location});
      final failure = await probe
          .ask(site.address)
          .then<HermesFailure?>(
            (_) => null,
            onError: (Object error) => error as HermesFailure,
          );
      expect('${failure!.redirectedTo}', contains(shown));
      expect('${failure.redirectedTo}', isNot(contains('secret')));
      expect('${failure.redirectedTo}', isNot(contains('u:p')));
    }
  });

  test('a guessed scheme is corrected', () async {
    // The guess for a local address is http, which this server speaks.
    final typed = GatewayAddress.parse(site.base.authority);
    expect((await probe.find(typed)).address, site.address);
  });
}
