import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/auth/authorize.dart';
import 'package:fc_llm/src/http/llm_http.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';
import '../support/playback.dart';
import '../support/rerouting_client.dart';

const String _secret = 'plain-secret-without-a-shape';

void main() {
  late FakeServer mine;
  late FakeServer other;

  setUp(() async {
    mine = await FakeServer.start();
    other = await FakeServer.start();
    other.fallback = (_) => Reply.sse(chatAnswer('Hi'));
  });
  tearDown(() async {
    await mine.close();
    await other.close();
  });

  Harness harness(ProviderConfig provider, List<Credential> credentials) {
    final harness = Harness(providers: [provider], credentials: credentials);
    addTearDown(harness.close);
    return harness;
  }

  /// No request to [server] carried the secret in any place.
  void expectClean(FakeServer server) {
    for (final request in server.seen) {
      expect(
        '${request.uri} ${request.headers} ${request.body}',
        isNot(contains(_secret)),
      );
    }
  }

  for (final status in [301, 302, 303, 307, 308]) {
    test('a $status redirect does not take the key along', () async {
      final provider = providerAt(mine.url);
      mine.fallback = (_) => Reply.redirect(
        other.url.resolve('/v1/chat/completions'),
        status: status,
      );
      final h = harness(provider, [keyFor(provider, secret: _secret)]);
      final outcome = await h.run(ask(const [ModelRef('custom', 'm')]));
      expect(outcome.error.failure, LlmFailure.formatError);
      expect(mine.seen.single.headers['authorization'], contains(_secret));
      expect(other.seen, isEmpty);
    });
  }

  test('a key saved for one host is not sent to another', () async {
    // The user changed the base URL; the store still has the old key.
    final before = providerAt(mine.url);
    final after = providerAt(other.url);
    final h = harness(after, [keyFor(before, secret: _secret)]);
    final outcome = await h.run(ask(const [ModelRef('custom', 'm')]));
    expect(outcome.error.failure, LlmFailure.notConfigured);
    expect(other.seen, isEmpty);
  });

  test('a custom server without a key gets none of the others', () async {
    final openAi = providerAt(mine.url, id: 'openai');
    final custom = providerAt(other.url, isCustom: true);
    final h = harness(custom, [keyFor(openAi, secret: _secret)]);
    expect((await h.run(ask(const [ModelRef('custom', 'm')]))).text, 'Hi');
    expectClean(other);
    expect(other.seen.single.headers.containsKey('authorization'), isFalse);
  });

  test('a server of the user can be without encryption', () async {
    const host = 'llm.example.com';
    final provider = providerAt(Uri.http(host, '/v1'), isCustom: true);
    mine.fallback = (_) => Reply.sse(chatAnswer('Hi'));
    final h = Harness(
      providers: [provider],
      credentials: [keyFor(provider, secret: _secret)],
      client: ReroutingClient(host, mine.url),
    );
    addTearDown(h.close);
    expect((await h.run(ask(const [ModelRef('custom', 'm')]))).text, 'Hi');
    expect(mine.seen.single.headers['authorization'], contains(_secret));
  });

  test('a key keeps the encryption that its provider has', () async {
    final info = knownProviderInfos.firstWhere((info) => info.id == 'openai');
    final call = callTo(
      'openai',
      'm',
      ask(const [ModelRef('openai', 'm')]),
      credential: Credential(
        id: 'main',
        providerId: 'openai',
        host: info.baseUrl.host,
        kind: CredentialKind.apiKey,
        secret: _secret,
      ),
    );
    final now = DateTime.utc(2026);
    final encrypted = WireRequest('GET', info.baseUrl);
    expect('${authorize(encrypted, call, now).headers}', contains(_secret));
    expect(
      () => authorize(
        WireRequest('GET', info.baseUrl.replace(scheme: 'http')),
        call,
        now,
      ),
      throwsA(
        isA<LlmException>()
            .having((it) => it.failure, 'failure', LlmFailure.notConfigured)
            .having((it) => it.message, 'message', contains('HTTPS')),
      ),
    );
  });

  test('the key of every provider is recognized in a text', () {
    for (final hint in {for (final info in knownProviderInfos) ?info.keyHint}) {
      final key = hint.replaceFirst('…', 'A1b2C3d4' * 5);
      expect(redactSecrets(key), '[redacted]', reason: hint);
    }
  });

  test('verifying checks the host as well', () async {
    final provider = providerAt(other.url);
    final foreign = keyFor(providerAt(mine.url), secret: _secret);
    final h = harness(provider, const []);
    await expectLater(
      h.router.verify(provider, foreign),
      throwsA(isA<LlmException>()),
    );
    expect(other.seen, isEmpty);
  });

  for (final wire in [WireFormat.gemini, WireFormat.anthropicMessages]) {
    test('${wire.name}: the key is in a header, never in the URL', () async {
      final provider = providerAt(mine.url, wire: wire);
      mine.fallback = (_) => Reply.json(const {'models': <Object>[]});
      final h = harness(provider, [keyFor(provider, secret: _secret)]);
      await h.run(ask(const [ModelRef('custom', 'm')]));
      await h.router.verify(provider, keyFor(provider, secret: _secret));
      expect(mine.seen, isNotEmpty);
      for (final request in mine.seen) {
        expect('${request.uri}', isNot(contains(_secret)));
        expect('${request.headers}', contains(_secret));
      }
    });
  }

  test('a provider that quotes the key does not get it shown', () async {
    final provider = providerAt(mine.url);
    mine.fallback = (_) => Reply.json({
      'error': {
        'message': 'Incorrect API key provided: $_secret',
        'code': 'bad_$_secret',
      },
    }, status: 401);
    final h = harness(provider, [keyFor(provider, secret: _secret)]);
    final outcome = await h.run(ask(const [ModelRef('custom', 'm')]));
    final error = outcome.error;
    expect('$error ${error.code}', isNot(contains(_secret)));
    expect(h.router.problemOf('custom')!.message, isNot(contains(_secret)));
  });

  test('AWS keys are hidden in an error inside the stream', () async {
    const parts = ['AKIDEXAMPLE', 'the-secret-access-key', 'the-session-token'];
    final provider = providerAt(
      Uri.parse('https://bedrock-runtime.us-east-1.amazonaws.com'),
      id: 'bedrock',
      wire: WireFormat.bedrock,
    );
    final h = Harness(
      providers: [provider],
      credentials: [
        keyFor(provider, secret: parts.join(':'), kind: CredentialKind.awsKeys),
      ],
      client: playing(
        () => [
          awsFrames([
            (
              'validationException',
              {'message': 'Bad key ${parts[1]} with ${parts[2]}'},
            ),
          ], exception: 'validationException'),
        ],
        WireFormat.bedrock,
      ),
    );
    addTearDown(h.close);
    final outcome = await h.run(ask(const [ModelRef('bedrock', 'nova')]));
    expect(outcome.error.message, contains('Bad key'));
    expect(outcome.error.message, isNot(contains(parts[1])));
    expect(outcome.error.message, isNot(contains(parts[2])));
  });

  test('an HTML error page is not shown as markup', () async {
    final provider = providerAt(mine.url);
    mine.fallback = (_) => Reply.redirect(mine.url, status: 200);
    mine.replies.add(
      const Reply(
        status: 403,
        headers: {'content-type': 'text/html'},
        chunks: [
          [60, 104, 116, 109, 108, 62, 60, 98, 62, 78, 111, 60, 47, 98, 62],
        ],
      ),
    );
    final h = harness(provider, [keyFor(provider)]);
    final outcome = await h.run(ask(const [ModelRef('custom', 'm')]));
    expect(outcome.error.message, 'No');
  });
}
