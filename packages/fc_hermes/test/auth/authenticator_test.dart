import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

final class _Server implements HermesTransport {
  final List<HttpCall> calls = [];
  Future<HttpReply> Function(HttpCall call) answer = (_) async =>
      HttpReply.json({'ok': true});

  @override
  Future<HttpReply> send(HttpCall call, {Duration? timeout}) {
    calls.add(call);
    return answer(call);
  }

  @override
  Future<HttpReply> open(
    HttpCall call, {
    UploadBody? upload,
    CancelToken? cancel,
  }) => send(call);

  @override
  void close() {}
}

final class _BrokenStore implements CredentialStore {
  _BrokenStore(this.first);

  final HermesCredentials first;

  @override
  Future<HermesCredentials?> read() async => first;

  @override
  Future<void> write(HermesCredentials? credentials) async =>
      throw Exception('The keychain is locked');
}

/// Reads and writes like a keychain: with a delay and in copies.
final class _SlowStore implements CredentialStore {
  _SlowStore(HermesCredentials? credentials) : _json = credentials?.toJson();

  JsonMap? _json;
  Completer<void>? readGate;
  Completer<void>? writeGate;

  HermesCredentials? get stored => switch (_json) {
    null => null,
    final json => HermesCredentials.fromJson(json),
  };

  @override
  Future<HermesCredentials?> read() async {
    final found = stored;
    await readGate?.future;
    return found;
  }

  @override
  Future<void> write(HermesCredentials? credentials) async {
    final gate = writeGate;
    // Only the first write is slow.
    writeGate = null;
    await gate?.future;
    _json = credentials?.toJson();
  }
}

void main() {
  final clock = ManualClock();

  SignInCredentials signIn(int n, {Duration left = const Duration(hours: 1)}) =>
      SignInCredentials(
        accessToken: 'access-$n',
        refreshToken: 'refresh-$n',
        expiresAt: clock.now().add(left),
        provider: 'basic',
        userId: 'u',
        loginId: 'login',
      );

  HttpReply tokens(int n) => HttpReply.json({
    'access_token': 'access-$n',
    'refresh_token': 'refresh-$n',
    'expires_at':
        clock.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
        1000,
  });

  late _Server server;
  late MemoryCredentialStore store;
  late HermesAuthenticator authenticator;

  void start(HermesCredentials? credentials) {
    server = _Server();
    store = MemoryCredentialStore(credentials);
    authenticator = HermesAuthenticator(
      transport: server,
      store: store,
      clock: clock,
    );
  }

  String accessOf(HermesCredentials credentials) =>
      (credentials as SignInCredentials).accessToken;

  test('fresh credentials need no request', () async {
    start(signIn(1));
    expect(accessOf(await authenticator.valid()), 'access-1');
    expect(server.calls, isEmpty);
  });

  test('all callers share one renewal, and it is stored first', () async {
    start(signIn(1, left: const Duration(seconds: 30)));
    final gate = Completer<HttpReply>();
    server.answer = (_) => gate.future;
    final callers = [for (var i = 0; i < 5; i++) authenticator.valid()];
    await pumpEventQueue();
    expect(server.calls, hasLength(1));
    expect(
      tryDecodeJsonObject(String.fromCharCodes(server.calls.single.body)),
      {'refresh_token': 'refresh-1', 'provider': 'basic'},
    );
    gate.complete(tokens(2));
    for (final credentials in await Future.wait(callers)) {
      expect(accessOf(credentials), 'access-2');
    }
    final stored = store.credentials! as SignInCredentials;
    expect(stored.refreshToken, 'refresh-2');
    expect(stored.provider, 'basic');
    expect(stored.loginId, 'login');
  });

  test('a late refusal of an old token does not renew again', () async {
    start(signIn(2));
    expect(accessOf(await authenticator.renew(signIn(1))), 'access-2');
    expect(server.calls, isEmpty);
  });

  test('a wrong clock does not cost a renewal for each request', () async {
    start(signIn(1, left: const Duration(days: -1)));
    server.answer = (_) async => HttpReply.json({
      'access_token': 'access-2',
      'refresh_token': 'refresh-2',
      'expires_at':
          clock
              .now()
              .subtract(const Duration(hours: 5))
              .millisecondsSinceEpoch ~/
          1000,
    });
    expect(accessOf(await authenticator.valid()), 'access-2');
    expect(accessOf(await authenticator.valid()), 'access-2');
    expect(server.calls, hasLength(1));
  });

  test('a refused renewal ends the sign-in', () async {
    start(signIn(1, left: Duration.zero));
    server.answer = (_) async => HttpReply.json({}, status: 401);
    final changes = <bool>[];
    authenticator.signedInChanges.listen(changes.add);
    await expectLater(
      authenticator.valid(),
      throwsA(
        isA<HermesFailure>().having(
          (f) => f.kind,
          'kind',
          HermesFailureKind.signInNeeded,
        ),
      ),
    );
    await pumpEventQueue();
    expect(store.credentials, isNull);
    expect(changes, [false]);
  });

  test('a busy server does not cost the sign-in', () async {
    start(signIn(1, left: const Duration(seconds: 30)));
    server.answer = (_) async => HttpReply.json({}, status: 503);
    expect(accessOf(await authenticator.valid()), 'access-1');
    start(signIn(1, left: -const Duration(seconds: 1)));
    server.answer = (_) async => HttpReply.json({}, status: 503);
    await expectLater(
      authenticator.valid(),
      throwsA(
        isA<HermesFailure>().having(
          (f) => f.kind,
          'kind',
          HermesFailureKind.serverBusy,
        ),
      ),
    );
    expect(store.credentials, isNotNull);
  });

  test('signing out during a renewal stays signed out', () async {
    start(signIn(1, left: Duration.zero));
    final gate = Completer<HttpReply>();
    server.answer = (call) => call.path.endsWith('refresh')
        ? gate.future
        : Future.value(HttpReply.json({}));
    final renewal = expectLater(
      authenticator.valid(),
      throwsA(isA<HermesFailure>()),
    );
    await pumpEventQueue();
    await authenticator.signOut();
    gate.complete(tokens(2));
    await renewal;
    expect(store.credentials, isNull);
    expect(await authenticator.credentials, isNull);
  });

  group('with a slow keychain', () {
    late _SlowStore slow;

    void startSlow(HermesCredentials? credentials) {
      server = _Server();
      slow = _SlowStore(credentials);
      authenticator = HermesAuthenticator(
        transport: server,
        store: slow,
        clock: clock,
      );
    }

    test('callers that come first together share one renewal', () async {
      startSlow(signIn(1, left: Duration.zero));
      server.answer = (_) async => tokens(2);
      final callers = [for (var i = 0; i < 4; i++) authenticator.valid()];
      for (final credentials in await Future.wait(callers)) {
        expect(accessOf(credentials), 'access-2');
      }
      expect(server.calls, hasLength(1));
      expect(accessOf(slow.stored!), 'access-2');
    });

    test('a sign-in is not replaced by what is read late', () async {
      startSlow(signIn(1));
      slow.readGate = Completer();
      final early = authenticator.credentials;
      await authenticator.accept(signIn(2));
      slow.readGate!.complete();
      expect(accessOf((await early)!), 'access-2');
      expect(accessOf(await authenticator.valid()), 'access-2');
    });

    test('a sign-out wins over a renewal that is being stored', () async {
      startSlow(signIn(1, left: Duration.zero));
      server.answer = (_) async => tokens(2);
      final gate = slow.writeGate = Completer();
      final renewal = authenticator.valid();
      await pumpEventQueue();
      final signedOut = authenticator.signOut();
      await pumpEventQueue();
      gate.complete();
      await renewal;
      await signedOut;
      expect(slow.stored, isNull);
      expect(await authenticator.credentials, isNull);
    });
  });

  test('a new sign-in during a renewal is used', () async {
    start(signIn(1, left: Duration.zero));
    final gate = Completer<HttpReply>();
    server.answer = (_) => gate.future;
    final waiting = authenticator.valid();
    await pumpEventQueue();
    await authenticator.accept(signIn(5));
    gate.complete(tokens(2));
    expect(accessOf(await waiting), 'access-5');
    expect(accessOf(store.credentials!), 'access-5');
  });

  test('only Hermes can end a sign-in', () async {
    for (final reply in [
      HttpReply.json({'detail': 'Invalid Host header'}, status: 400),
      HttpReply.text('<html>', status: 401, contentType: 'text/html'),
      HttpReply.json({'detail': 'Too many requests'}, status: 429),
      HttpReply.text('', status: 520),
    ]) {
      start(signIn(1, left: Duration.zero));
      server.answer = (_) async => reply;
      await expectLater(
        authenticator.valid(),
        throwsA(
          isA<HermesFailure>().having(
            (f) => f.kind,
            'kind',
            isNot(HermesFailureKind.signInNeeded),
          ),
        ),
      );
      expect(store.credentials, isNotNull, reason: '${reply.status}');
    }
  });

  test('signing out works without the server', () async {
    start(signIn(1));
    server.answer = (_) =>
        throw const HermesFailure(HermesFailureKind.unreachable);
    await authenticator.signOut();
    expect(store.credentials, isNull);
  });

  test('a renewal that cannot be stored is used all the same', () async {
    server = _Server()..answer = (_) async => tokens(2);
    final broken = HermesAuthenticator(
      transport: server,
      store: _BrokenStore(signIn(1, left: Duration.zero)),
      clock: clock,
    );
    expect(accessOf(await broken.valid()), 'access-2');
    expect(accessOf(await broken.valid()), 'access-2');
    expect(server.calls, hasLength(1));
  });

  test('credentials survive storage and hide in texts', () {
    final credentials = signIn(1);
    final copy =
        HermesCredentials.fromJson(credentials.toJson())! as SignInCredentials;
    expect(copy.toJson(), credentials.toJson());
    expect('$credentials', isNot(contains('access-1')));
    expect('${const AccessKeyCredentials('k3y')}', isNot(contains('k3y')));
    expect(HermesCredentials.fromJson(const {'kind': 'sign_in'}), isNull);
  });

  group('signed requests', () {
    test('are repeated once with new credentials', () async {
      start(signIn(1));
      server.answer = (call) async => switch (call.headers['authorization']) {
        null => tokens(2),
        'Bearer access-2' => HttpReply.json({'n': 2}),
        _ => HttpReply.json({}, status: 401),
      };
      final transport = AuthenticatedTransport(server, authenticator);
      final reply = await transport.send(HttpCall('GET', '/x'));
      expect(reply.jsonObject, {'n': 2});
      expect(server.calls, hasLength(3));
    });

    test('with an upload are not repeated', () async {
      start(signIn(1));
      server.answer = (_) async => HttpReply.json({}, status: 401);
      final transport = AuthenticatedTransport(server, authenticator);
      await expectLater(
        transport.open(
          HttpCall('POST', '/x'),
          upload: const UploadBody(
            stream: Stream.empty(),
            length: 0,
            contentType: 'x',
          ),
        ),
        throwsA(isA<HermesFailure>()),
      );
      expect(server.calls.where((call) => call.path == '/x'), hasLength(1));
    });

    test('with an upload work the next time', () async {
      start(signIn(1));
      server.answer = (call) async => switch (call.path) {
        '/auth/native/refresh' => tokens(2),
        _ when call.headers['authorization'] == 'Bearer access-2' =>
          HttpReply.json({'ok': true}),
        _ => HttpReply.json({}, status: 401),
      };
      final transport = AuthenticatedTransport(server, authenticator);
      Future<HttpReply> upload() => transport.open(
        HttpCall('POST', '/x'),
        upload: const UploadBody(
          stream: Stream.empty(),
          length: 0,
          contentType: 'x',
        ),
      );
      await expectLater(
        upload(),
        throwsA(
          isA<HermesFailure>().having((f) => f.isTransient, 'again', isTrue),
        ),
      );
      expect((await upload()).isOk, isTrue);
    });

    test('carry an access key in the header Hermes expects', () async {
      start(const AccessKeyCredentials('key'));
      await AuthenticatedTransport(
        server,
        authenticator,
      ).send(HttpCall('GET', '/x'));
      expect(server.calls.single.headers['x-hermes-session-token'], 'key');
      expect(server.calls.single.headers, isNot(contains('authorization')));
    });
  });
}
