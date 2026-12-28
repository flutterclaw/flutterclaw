import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_hermes/src/http/websocket_upgrade.dart';
import 'package:test/test.dart';

import '../support/fake_site.dart';
import '../support/fake_time.dart';

const _short = Duration(milliseconds: 40);

Matcher _fails(HermesFailureKind kind) =>
    throwsA(isA<HermesFailure>().having((f) => f.kind, 'kind', kind));

/// Hands out connections only when told to, like a network with a long way.
final class _SlowClient implements HttpClient {
  final HttpClient _inner = HttpClient();
  final Completer<void> gate = Completer();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    await gate.future;
    return _inner.openUrl(method, url);
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  late FakeSite site;
  setUp(() async => site = await FakeSite.start());
  tearDown(() => site.close());

  // Only for what never happens is the time short: this machine may be busy.
  IoRequester requester({
    HttpClient? client,
    int maxBodyBytes = 1000,
    Duration timeout = const Duration(seconds: 30),
  }) {
    final requester = IoRequester(
      site.address,
      userAgent: 'Test/1',
      client: client,
      timeout: timeout,
      maxBodyBytes: maxBodyBytes,
    );
    addTearDown(requester.close);
    return requester;
  }

  group('a request given up before its connection opened is never sent', () {
    test('after a timeout', () async {
      final client = _SlowClient();
      await expectLater(
        requester(
          client: client,
          timeout: _short,
        ).send(HttpCall('POST', '/api/x')),
        _fails(HermesFailureKind.unreachable),
      );
      client.gate.complete();
      await Future<void>.delayed(_short);
      expect(site.seen, isEmpty);
    });

    test('after a cancellation, which is noticed at once', () async {
      final client = _SlowClient();
      final token = CancelToken();
      final reply = requester(client: client)
          .open(HttpCall('POST', '/api/x'), cancel: token);
      token.cancel();
      await expectLater(reply, throwsA(isA<CancelledException>()));
      client.gate.complete();
      await Future<void>.delayed(_short);
      expect(site.seen, isEmpty);
    });

    test('and neither is a socket', () async {
      final client = _SlowClient();
      await expectLater(
        upgradeToWebSocket(client, site.address.socket(), timeout: _short),
        _fails(HermesFailureKind.unreachable),
      );
      client.gate.complete();
      await Future<void>.delayed(_short);
      expect(site.seen, isEmpty);
    });
  });

  test('after the close a request fails as any other', () async {
    final client = requester()..close();
    await expectLater(
      client.send(HttpCall('GET', '/')),
      _fails(HermesFailureKind.connectionLost),
    );
    await expectLater(
      client.open(HttpCall('GET', '/')),
      _fails(HermesFailureKind.connectionLost),
    );
  });

  test('a download that stands still ends', () async {
    final gate = Completer<void>();
    site.routes['GET /api/x'] = (request, _) async {
      request.response
        ..bufferOutput = false
        ..add([1, 2, 3]);
      await request.response.flush();
      await gate.future;
      await request.response.close();
    };
    final reply = await requester().open(HttpCall('GET', '/api/x'));
    final time = FakeTime();
    late Future<void> ended;
    await time.run(() async {
      ended = expectLater(
        reply.stream!.drain<void>(),
        _fails(HermesFailureKind.unreachable),
      );
      await time.elapse(const Duration(seconds: 30));
      // Each part that has arrived starts the wait again.
      await time.elapse(const Duration(seconds: 30));
    });
    await ended;
    expect(time.pending, 0);
    gate.complete();
  });

  test('an answer without end is not collected', () async {
    site.routes['GET /api/x'] = (request, _) async {
      request.response.add(List.filled(2000, 65));
      await request.response.close();
    };
    await expectLater(
      requester().send(HttpCall('GET', '/api/x')),
      _fails(HermesFailureKind.protocolError),
    );
  });

  test('credentials do not follow a redirect', () async {
    final other = await FakeSite.start();
    addTearDown(other.close);
    site.routes['GET /api/x'] = (request, _) =>
        request.response.redirect(other.base.resolve('/api/x'));
    final reply = await requester().send(
      HttpCall('GET', '/api/x', headers: {'authorization': 'Bearer t'}),
    );
    expect(reply.status, 302);
    expect(other.seen, isEmpty);
  });
}
