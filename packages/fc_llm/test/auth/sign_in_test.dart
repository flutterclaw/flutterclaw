import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';
import '../support/rerouting_client.dart';
import '../support/rsa.dart';

/// Opens [uri] the way a browser does, and returns the status.
Future<int> visit(Uri uri) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(uri)).close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}

Matcher failsWith(LlmFailure failure) =>
    throwsA(isA<LlmException>().having((e) => e.failure, 'failure', failure));

String accessToken(String name, {String client = 'oaiapp_abc'}) =>
    testSigner.sign({'client_id': client, 'name': name});

void main() {
  late FakeServer auth;
  late Directory directory;

  setUp(() async {
    auth = await FakeServer.start();
    directory = Directory.systemTemp.createTempSync('fc_llm_');
  });
  tearDown(() async {
    await auth.close();
    directory.deleteSync(recursive: true);
  });

  Harness harness(
    ProviderConfig provider, {
    List<Credential> has = const [],
    http.Client? client,
  }) {
    final harness = Harness(
      client: client,
      providers: [provider],
      credentials: [...has],
      authOrigin: auth.origin,
      cacheDirectory: directory.path,
    );
    addTearDown(harness.close);
    return harness;
  }

  group('OpenCode', () {
    final provider = providerAt(
      Uri.parse('https://opencode.ai/inference/go/openai/v1'),
      id: 'opencode-go',
    );
    Reply asked() => Reply.json(const {
      'device_code': 'dc1',
      'user_code': 'ABCD-EFGH',
      'verification_uri_complete': '/console/device?user_code=ABCD-EFGH',
      'interval': 0,
    });
    Reply token(String access) => Reply.json({
      'access_token': access,
      'refresh_token': 'r-$access',
      'expires_in': 3600,
      'org_id': 'org1',
    });
    Reply said(String error) => Reply.json({'error': error}, status: 400);

    test('shows a code and asks until the user approved', () async {
      auth.replies.addAll([
        asked(),
        said('authorization_pending'),
        token('a1'),
      ]);
      final h = harness(provider);
      final signIn = await h.router.startSignIn(provider);
      expect(signIn.userCode, 'ABCD-EFGH');
      expect(
        '${signIn.url}',
        '${auth.origin}/console/device?user_code=ABCD-EFGH',
      );

      final credential = await h.router.finishSignIn(signIn.id);
      expect(credential.secret, 'a1');
      expect(credential.refreshToken, 'r-a1');
      expect(credential.kind, CredentialKind.oauth);
      expect(credential.host, 'opencode.ai');
      expect(auth.seen.last.json['device_code'], 'dc1');
    });

    test('goes on asking when the service has a bad moment', () async {
      auth.replies.addAll([
        asked(),
        Reply.json(const {}, status: 503),
        token('a1'),
      ]);
      final h = harness(provider);
      final signIn = await h.router.startSignIn(provider);
      expect((await h.router.finishSignIn(signIn.id)).secret, 'a1');
    });

    test('says that the user declined', () async {
      auth.replies.addAll([asked(), said('access_denied')]);
      final h = harness(provider);
      final signIn = await h.router.startSignIn(provider);
      await expectLater(
        h.router.finishSignIn(signIn.id),
        failsWith(LlmFailure.cancelled),
      );
    });
  });

  group('OpenRouter', () {
    final provider = providerAt(
      Uri.parse('https://openrouter.ai/api/v1'),
      id: 'openrouter',
    );

    test('trades the code for a key, with proof', () async {
      auth.replies.add(Reply.json(const {'key': 'sk-or-new'}));
      final h = harness(provider);
      final signIn = await h.router.startSignIn(provider);
      expect(signIn.url.path, '/auth');
      expect(signIn.expiresAt, h.clock.now().add(const Duration(minutes: 10)));
      final query = signIn.url.queryParameters;
      final callback = Uri.parse(query['callback_url']!);
      expect(callback.host, 'localhost');

      final finished = h.router.finishSignIn(signIn.id);
      final here = callback.replace(host: '127.0.0.1');
      expect(await visit(here.replace(path: '/openrouter/guess')), 404);
      expect(await visit(here.replace(queryParameters: {'code': 'c1'})), 200);

      final credential = await finished;
      expect(credential.secret, 'sk-or-new');
      expect(credential.host, 'openrouter.ai');
      expect(credential.kind, CredentialKind.apiKey);
      final exchange = auth.seen.single;
      expect(exchange.uri.path, '/api/v1/auth/keys');
      expect(exchange.json['code'], 'c1');
      final verifier = exchange.json['code_verifier']! as String;
      expect(
        query['code_challenge'],
        base64UrlNoPad(sha256.convert(ascii.encode(verifier)).bytes),
      );
      // Storing it is the caller's decision.
      expect(h.store.saved, isEmpty);
      // The listener is gone.
      await expectLater(visit(here), throwsA(isA<IOException>()));
    });

    test('a pasted address works as well', () async {
      auth.replies.add(Reply.json(const {'key': 'sk-or-new'}));
      final h = harness(provider);
      final signIn = await h.router.startSignIn(provider);
      final credential = await h.router.finishSignIn(
        signIn.id,
        redirect: Uri.parse(signIn.url.queryParameters['callback_url']!)
            .replace(queryParameters: {'code': 'c1'}),
      );
      expect(credential.secret, 'sk-or-new');
      await expectLater(
        h.router.finishSignIn(signIn.id),
        failsWith(LlmFailure.cancelled),
      );
    });

    test('a pasted address of another sign-in is refused', () async {
      final h = harness(provider);
      final signIn = await h.router.startSignIn(provider);
      await expectLater(
        h.router.finishSignIn(
          signIn.id,
          redirect: Uri.parse('http://localhost:1/openrouter/other?code=c1'),
        ),
        failsWith(LlmFailure.auth),
      );
      expect(auth.seen, isEmpty);
    });

    test('a pasted address ends the wait for the browser', () async {
      auth.replies.add(Reply.json(const {'key': 'sk-or-new'}));
      final h = harness(provider);
      final signIn = await h.router.startSignIn(provider);
      final waiting = h.router.finishSignIn(signIn.id);
      final callback = Uri.parse(signIn.url.queryParameters['callback_url']!);
      for (final wrong in [
        callback, // Before the user agreed.
        callback.replace(path: '/', queryParameters: {'code': 'c1'}),
        signIn.url,
      ]) {
        await expectLater(
          h.router.finishSignIn(signIn.id, redirect: wrong),
          failsWith(LlmFailure.auth),
        );
      }
      final pasted = await h.router.finishSignIn(
        signIn.id,
        redirect: callback.replace(queryParameters: {'code': 'c1'}),
      );
      expect(pasted.secret, 'sk-or-new');
      expect((await waiting).id, pasted.id);
      // The code works once.
      expect(auth.seen, hasLength(1));
    });

    test('can be cancelled', () async {
      final h = harness(provider);
      final signIn = await h.router.startSignIn(provider);
      final finished = expectLater(
        h.router.finishSignIn(signIn.id),
        failsWith(LlmFailure.cancelled),
      );
      h.router.cancelSignIn(signIn.id);
      await finished;
      expect(auth.seen, isEmpty);
    });
  });

  test('no account is opened for a provider moved to another host', () async {
    for (final id in ['openrouter', 'openai', 'chatgpt']) {
      final provider = providerAt(Uri.parse('https://proxy.test/v1'), id: id);
      await expectLater(
        harness(provider).router.startSignIn(provider),
        failsWith(LlmFailure.notConfigured),
      );
    }
  });

  test('Claude and others without a login for apps say so', () async {
    for (final id in ['anthropic', 'nous', 'gemini']) {
      final info = knownProviderInfos.firstWhere((info) => info.id == id);
      final provider = providerAt(info.baseUrl, id: id, wire: info.wire);
      await expectLater(
        harness(provider).router.startSignIn(provider),
        failsWith(LlmFailure.notConfigured),
      );
    }
  });

  group('ChatGPT plan', () {
    late ProviderConfig provider;
    late String nonce;
    late JsonMap Function(JsonMap claims) edit;
    late String scope;

    setUp(() {
      edit = (claims) => claims;
      scope = 'openid chatgpt.tokens.use.direct';
      provider = providerAt(
        Uri.parse('https://api.openai.com/v1'),
        id: 'chatgpt',
        wire: WireFormat.openAiResponses,
      );
      auth.fallback = (request) {
        if (request.uri.path == '/.well-known/jwks.json') {
          return Reply.json({
            'keys': [
              {'kty': 'EC', 'kid': 'other'},
              testSigner.jwk,
            ],
          });
        }
        return Reply.json({
          'access_token': accessToken('first'),
          'refresh_token': 'refresh-1',
          'expires_in': '3600',
          'scope': scope,
          'id_token': testSigner.sign(
            edit({
              'iss': auth.origin,
              'aud': 'oaiapp_abc',
              'sub': 'user-1',
              'email': 'someone@example.com',
              'nonce': nonce,
              'exp': DateTime.utc(2027, 1, 4, 10).epochSeconds,
            }),
          ),
        });
      };
    });

    Future<Credential> signIn(
      Harness h, {
      Map<String, String> answer = const {
        'code': 'c1',
        'client_id': 'oaiapp_abc',
      },
    }) async {
      final started = await h.router.startSignIn(provider);
      final query = started.url.queryParameters;
      nonce = query['nonce']!;
      final callback = Uri.parse(query['redirect_uri']!);
      expect(callback.host, '127.0.0.1');
      final finished = h.router.finishSignIn(started.id);
      finished.ignore();
      await visit(
        callback.replace(
          queryParameters: {'state': query['state']!, ...answer},
        ),
      );
      return finished;
    }

    test('registers this device and returns a credential', () async {
      final h = harness(provider);
      final started = await h.router.startSignIn(provider);
      final query = started.url.queryParameters;
      expect(query['client_id'], 'dynamic_agent_client');
      expect(query['agent_name_hint'], 'FlutterClaw');
      expect(query['resource'], 'https://api.openai.com/v1');
      expect(query['code_challenge_method'], 'S256');
      h.router.cancelSignIn(started.id);

      final credential = await signIn(h);
      expect(credential.kind, CredentialKind.oauth);
      expect(credential.host, 'api.openai.com');
      expect(credential.label, 'someone@example.com');
      expect(credential.refreshToken, 'refresh-1');
      expect(credential.expiresAt, DateTime.utc(2027, 1, 4, 10));
      final exchange = auth.seen.first;
      expect(exchange.uri.path, '/api/accounts/oauth/token');
      expect(exchange.form['client_id'], 'oaiapp_abc');
      expect(exchange.form['grant_type'], 'authorization_code');
    });

    test('is the same device every time', () async {
      final h = harness(provider);
      final ids = <String?>{};
      for (var i = 0; i < 2; i++) {
        final started = await h.router.startSignIn(provider);
        ids.add(started.url.queryParameters['ext_agent_host_id']);
        h.router.cancelSignIn(started.id);
      }
      expect(ids.single, startsWith('urn:uuid:'));
    });

    test('an answer to another request does not disturb it', () async {
      final h = harness(provider);
      final started = await h.router.startSignIn(provider);
      final query = started.url.queryParameters;
      nonce = query['nonce']!;
      final callback = Uri.parse(query['redirect_uri']!);
      final finished = h.router.finishSignIn(started.id);
      Uri answer(String state) => callback.replace(
        queryParameters: {
          'state': state,
          'code': 'c1',
          'client_id': 'oaiapp_abc',
        },
      );
      expect(await visit(answer('forged')), 404);
      expect(auth.seen, isEmpty);
      expect(await visit(answer(query['state']!)), 200);
      expect((await finished).refreshToken, 'refresh-1');
    });

    test('a damaged address breaks nothing', () async {
      final h = harness(provider);
      final started = await h.router.startSignIn(provider);
      final callback = Uri.parse(started.url.queryParameters['redirect_uri']!);
      final damaged = Uri.parse('$callback?code=c1&state=%FF');
      expect(await visit(damaged), 404);
      await expectLater(
        h.router.finishSignIn(started.id, redirect: damaged),
        failsWith(LlmFailure.auth),
      );
    });

    test('refuses a pasted answer to another request', () async {
      final h = harness(provider);
      final started = await h.router.startSignIn(provider);
      await expectLater(
        h.router.finishSignIn(
          started.id,
          redirect: Uri.parse(
            'http://127.0.0.1:1/auth/callback?code=c1&state=forged',
          ),
        ),
        failsWith(LlmFailure.auth),
      );
      expect(auth.seen, isEmpty);
    });

    test('refuses an answer without a registration', () async {
      await expectLater(
        signIn(harness(provider), answer: const {'code': 'c1'}),
        failsWith(LlmFailure.auth),
      );
    });

    test('accepts a no', () async {
      await expectLater(
        signIn(harness(provider), answer: const {'error': 'access_denied'}),
        failsWith(LlmFailure.cancelled),
      );
    });

    test('explains a missing permission', () async {
      scope = 'openid';
      await expectLater(
        signIn(harness(provider)),
        failsWith(LlmFailure.authPermanent),
      );
    });

    final forgeries = <String, JsonMap Function(JsonMap)>{
      'audience': (c) => {...c, 'aud': 'someone-else'},
      'issuer': (c) => {...c, 'iss': 'https://evil.test'},
      'nonce': (c) => {...c, 'nonce': 'old'},
      'expiry': (c) => {...c, 'exp': 1000},
      'subject': (c) => {...c, 'sub': null},
      'party': (c) => {...c, 'azp': 'someone-else'},
    };
    for (final MapEntry(key: name, value: forge) in forgeries.entries) {
      test('refuses an identity with a wrong $name', () async {
        edit = forge;
        await expectLater(
          signIn(harness(provider)),
          failsWith(LlmFailure.auth),
        );
      });
    }

    test('refuses an identity that OpenAI did not sign', () async {
      final genuine = auth.fallback;
      auth.fallback = (request) async {
        if (request.uri.path != '/.well-known/jwks.json') {
          return genuine(request);
        }
        final jwk = testSigner.jwk;
        final n = jwk['n']! as String;
        return Reply.json({
          'keys': [
            {...jwk, 'n': 'x${n.substring(1)}'},
          ],
        });
      };
      await expectLater(signIn(harness(provider)), failsWith(LlmFailure.auth));
    });
  });

  group('renewing', () {
    late FakeServer api;
    late ProviderConfig provider;
    const ref = ModelRef('openai', 'gpt-6.2-sol');

    setUp(() async {
      api = await FakeServer.start();
      addTearDown(api.close);
      api.fallback = (_) => Reply.sse(sse(responsesEvents));
      provider = providerAt(
        Uri.parse('https://api.openai.com/v1'),
        id: 'openai',
        wire: WireFormat.openAiResponses,
      );
    });

    Harness connected(List<Credential> has) => harness(
      provider,
      has: has,
      client: ReroutingClient('api.openai.com', api.url),
    );

    Credential token(
      String name, {
      DateTime? expiresAt,
      String client = 'oaiapp_abc',
    }) => Credential(
      id: 'plan',
      providerId: 'openai',
      host: provider.host,
      kind: CredentialKind.oauth,
      secret: accessToken(name, client: client),
      refreshToken: 'refresh-1',
      expiresAt: expiresAt ?? DateTime.utc(2027, 1, 4, 10),
    );

    Reply renewed(String name) => Reply.json({
      'access_token': accessToken(name),
      'refresh_token': 'refresh-2',
      'expires_in': 3600,
    });

    test('of OpenCode goes to OpenCode, with a key per conversation', () async {
      final go = providerAt(
        Uri.parse('https://opencode.ai/inference/go/openai/v1'),
        id: 'opencode-go',
      );
      api.fallback = (_) => Reply.sse(sse(chatEvents, done: true));
      auth.fallback = (_) => Reply.json(const {
        'access_token': 'new',
        'refresh_token': 'refresh-2',
        'expires_in': 3600,
      });
      final h = harness(
        go,
        has: [
          Credential(
            id: 'opencode-1',
            providerId: 'opencode-go',
            host: go.host,
            kind: CredentialKind.oauth,
            secret: 'old',
            refreshToken: 'refresh-1',
            expiresAt: DateTime.utc(2027, 1, 4, 9, 1),
            accountId: 'org1',
          ),
        ],
        client: ReroutingClient('opencode.ai', api.url),
      );
      final outcome = await h.run(
        ask(const [ModelRef('opencode-go', 'glm-5.3')]),
      );
      expect(outcome.errors, isEmpty);
      expect(auth.seen.single.json['refresh_token'], 'refresh-1');
      expect(api.seen.single.headers['authorization'], 'Bearer new');
      expect(api.seen.single.headers['x-opencode-session'], isNotEmpty);
      expect(api.seen.single.headers['x-org-id'], 'org1');
      expect(h.store.saved.single.refreshToken, 'refresh-2');
    });

    test('happens once for many requests, before they are sent', () async {
      auth.fallback = (_) => renewed('second');
      final h = connected([
        token('first', expiresAt: DateTime.utc(2027, 1, 4, 9, 1)),
      ]);
      final outcomes = await Future.wait([
        for (var i = 0; i < 5; i++) h.run(ask(const [ref])),
      ]);
      expect(outcomes.expand((o) => o.errors), isEmpty);
      expect(auth.seen, hasLength(1));
      expect(auth.seen.single.form, {
        'grant_type': 'refresh_token',
        'client_id': 'oaiapp_abc',
        'refresh_token': 'refresh-1',
        'resource': 'https://api.openai.com/v1',
      });
      expect(api.seen.map((r) => r.headers['authorization']).toSet(), {
        'Bearer ${accessToken('second')}',
      });
      expect(h.store.saved.single.refreshToken, 'refresh-2');
    });

    test('follows a refused token, once', () async {
      auth.fallback = (_) => renewed('second');
      api.fallback = (_) => Reply.json(const {
        'error': {'message': 'expired', 'code': 'invalid_api_key'},
      }, status: 401);
      final h = connected([token('first')]);
      final outcome = await h.run(ask(const [ref]));
      expect(outcome.error.failure, LlmFailure.auth);
      expect(auth.seen, hasLength(1));
      expect(api.seen, hasLength(2));
    });

    test('is left to OpenAI: tokens of others are not sent there', () async {
      final h = connected([
        token(
          'first',
          client: 'another-service',
          expiresAt: DateTime.utc(2027, 1, 4, 8),
        ),
      ]);
      api.fallback = (_) => Reply.json(const <String, Object?>{}, status: 401);
      final outcome = await h.run(ask(const [ref]));
      expect(outcome.error.failure, LlmFailure.auth);
      expect(auth.seen, isEmpty);
    });

    test('uses a token that somebody else renewed', () async {
      final h = connected([token('first')]);
      api.fallback = (request) {
        if (request.headers['authorization'] !=
            'Bearer ${accessToken('first')}') {
          return Reply.sse(sse(responsesEvents));
        }
        h.store.credentials[0] = token('elsewhere');
        return Reply.json(const <String, Object?>{}, status: 401);
      };
      expect((await h.run(ask(const [ref]))).errors, isEmpty);
      expect(auth.seen, isEmpty);
    });

    test('survives a store that cannot save', () async {
      auth.replies.add(renewed('second'));
      final h = connected([
        token('first', expiresAt: DateTime.utc(2027, 1, 4, 8)),
      ]);
      h.store.saveError = const FileSystemException('disk full');
      expect((await h.run(ask(const [ref]))).errors, isEmpty);
      // The used refresh token does not come back from the store.
      expect((await h.run(ask(const [ref]))).errors, isEmpty);
      expect(auth.seen, hasLength(1));
    });

    test('that is refused asks for a new sign-in, which reconnects', () async {
      auth.replies.add(
        Reply.json(const {'error': 'invalid_grant'}, status: 400),
      );
      final h = connected([
        token('first', expiresAt: DateTime.utc(2027, 1, 4, 8)),
      ]);
      final outcome = await h.run(ask(const [ref]));
      expect(outcome.error.failure, LlmFailure.authPermanent);
      expect(api.seen, isEmpty);
      expect(h.router.problemOf('openai')!.needsSignIn, isTrue);

      final again = await h.router.startSignIn(provider);
      expect(again.url.queryParameters['client_id'], 'oaiapp_abc');
      expect(again.url.queryParameters.containsKey('agent_name_hint'), isFalse);
    });
  });
}
