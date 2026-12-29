import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';

const ModelRef _model = ModelRef('openai', 'gpt-6.2-sol');

Reply _lacks(String scopes, {int status = 401}) => Reply.json({
  'error': {
    'message':
        'You have insufficient permissions for this operation. Missing '
        'scopes: $scopes. Check that you have the correct role in your '
        "organization, and if you're using a restricted API key, that it has "
        'the necessary scopes.',
    'type': 'invalid_request_error',
    'param': null,
    'code': null,
  },
}, status: status);

final Reply _refused = Reply.json(const {
  'error': {
    'message': 'Incorrect API key provided.',
    'code': 'invalid_api_key',
  },
}, status: 401);

final Reply _chat = Reply.sse(chatAnswer('Hi'));
final Reply _responses = Reply.sse(sse(responsesEvents));

/// A key that may use what [allowed] says.
Reply Function(Seen) _allowing(
  Set<String> allowed, {
  String scope = 'api.responses.write',
  int status = 401,
}) => (request) {
  final call = request.uri.pathSegments.last;
  return !allowed.contains(call)
      ? _lacks(call == 'models' ? 'api.model.read' : scope, status: status)
      : switch (call) {
          'responses' => _responses,
          'models' => Reply.json(const {
            'data': [
              {'id': 'gpt-6.2-sol'},
            ],
          }),
          _ => _chat,
        };
};

void main() {
  late FakeServer server;
  setUp(() async => server = await FakeServer.start());
  tearDown(() => server.close());

  ProviderConfig openAi() =>
      providerAt(server.url, id: 'openai', wire: WireFormat.openAiResponses);

  Harness harness({List<Credential>? credentials}) {
    final harness = Harness(providers: [openAi()], credentials: credentials);
    addTearDown(harness.close);
    return harness;
  }

  List<String> asked() => [
    for (final request in server.seen) request.uri.pathSegments.last,
  ];

  group('a key without the Responses API', () {
    for (final (status, scopes) in [
      (401, 'api.responses.write'),
      (403, 'api.responses.read, api.responses.write'),
    ]) {
      test('answers over chat completions, $status', () async {
        server.fallback = _allowing(
          const {'completions'},
          scope: scopes,
          status: status,
        );
        final h = harness();
        final outcome = await h.run(ask(const [_model]));
        expect(outcome.errors, isEmpty);
        expect(outcome.text, 'Hi');
        expect(h.waits, isEmpty);
        expect(h.router.problemOf('openai'), isNull);
        expect(h.router.restsOf('openai'), isEmpty);

        // Only the first request of all pays for finding out.
        await h.run(ask(const [_model]));
        await h.run(ask(const [ModelRef('openai', 'another')]));
        expect(asked(), [
          'responses',
          'completions',
          'completions',
          'completions',
        ]);
      });
    }

    test('sends tools, pictures and thinking as that format wants', () async {
      server.fallback = _allowing(const {'completions'});
      final photo = MediaPart(
        mimeType: 'image/png',
        blob: blob('picture', 'PIXELS'),
      );
      final outcome = await harness().run(
        ask(
          const [_model],
          tools: const [readFile],
          effort: ReasoningEffort.high,
          maxOutputTokens: 100,
          messages: [
            LlmMessage(LlmRole.user, [const TextPart('Look'), photo]),
          ],
        ),
      );
      expect(outcome.errors, isEmpty);
      final body = server.seen.last.json;
      expect(body.containsKey('input'), isFalse);
      expect(body['reasoning_effort'], 'high');
      expect(body['max_completion_tokens'], 100);
      expect(body['tools'], [
        containsPair('function', containsPair('name', 'read_file')),
      ]);
      final parts =
          ((body['messages']! as List).last as JsonMap)['content']! as List;
      expect(parts.map((part) => (part as JsonMap)['type']), [
        'text',
        'image_url',
      ]);
    });

    test('goes on with what began over the Responses API', () async {
      server.fallback = _allowing(const {'responses'});
      final h = harness();
      final before = (await h.run(ask(const [_model]))).completed.message;
      expect(before.replay, isNotNull);
      final history = [
        LlmMessage.user('Hello'),
        before,
        LlmMessage(LlmRole.tool, [
          for (final part in before.parts)
            if (part is ToolCallPart)
              ToolResultPart(
                callId: part.id,
                toolName: part.name,
                parts: const [TextPart('found')],
              ),
        ]),
        LlmMessage.user('And now?'),
      ];

      server.fallback = _allowing(const {'completions'});
      final outcome = await h.run(ask(const [_model], messages: history));
      expect(outcome.text, 'Hi');
      final body = server.seen.last;
      expect(body.uri.path, endsWith('/chat/completions'));
      // The hidden state belongs to the other format, the words do not.
      expect(body.body, isNot(contains('encrypted')));
      expect(body.body, contains('found'));

      // Back again, as with another key.
      server.fallback = _allowing(const {'responses'});
      h.router.resetHealth('openai');
      final again = await h.run(
        ask(
          const [_model],
          messages: [
            ...history,
            outcome.completed.message,
            LlmMessage.user('Thanks'),
          ],
        ),
      );
      expect(again.errors, isEmpty);
      expect(asked().last, 'responses');
    });

    test('leaves the thinking out where chat completions want that', () async {
      server.replies.addAll([
        _lacks('api.responses.write'),
        Reply.json(const {
          'error': {
            'message':
                'Function tools with reasoning_effort are not supported for '
                'gpt-6.2-sol in /v1/chat/completions. Please use '
                '/v1/responses instead.',
            'type': 'invalid_request_error',
            'param': 'reasoning_effort',
            'code': null,
          },
        }, status: 400),
        _chat,
      ]);
      final outcome = await harness().run(
        ask(
          const [_model],
          tools: const [readFile],
          effort: ReasoningEffort.high,
        ),
      );
      expect(outcome.text, 'Hi');
      final body = server.seen.last.json;
      expect(body.containsKey('reasoning_effort'), isFalse);
      expect(body.containsKey('tools'), isTrue);
    });

    test('does not change the way of another key', () async {
      server.fallback = (request) => _allowing({
        'completions',
        if (request.headers['authorization'] == 'Bearer secret-of-b')
          'responses',
      })(request);
      Credential key(String id) =>
          keyFor(openAi(), id: id, secret: 'secret-of-$id');
      final h = harness(credentials: [key('a'), key('b')]);
      await h.run(ask(const [_model]));
      h.store.credentials.removeAt(0);
      await h.run(ask(const [_model]));
      expect(asked(), ['responses', 'completions', 'responses']);
    });
  });

  test('a wrong key is not tried in another way', () async {
    server.fallback = (_) => _refused;
    final h = harness();
    final outcome = await h.run(ask(const [_model]));
    expect(outcome.error.failure, LlmFailure.auth);
    expect(asked(), ['responses']);
  });

  test('a ChatGPT plan is not either, and has to sign in again', () async {
    server.fallback = _allowing(const {'completions'});
    final h = harness(
      credentials: [keyFor(openAi(), kind: CredentialKind.oauth)],
    );
    final outcome = await h.run(ask(const [_model]));
    expect(outcome.error.failure, LlmFailure.auth);
    expect(asked(), everyElement('responses'));
  });

  test('a key that may not ask models is called restricted, until it '
      'may', () async {
    server.fallback = _allowing(const {});
    final h = harness();
    server.replies.addAll([
      _lacks('api.responses.write'),
      _lacks('model.request'),
    ]);
    final outcome = await h.run(ask(const [_model]));
    expect(outcome.error.failure, LlmFailure.keyRestricted);
    expect(h.router.problemOf('openai')!.failure, LlmFailure.keyRestricted);

    server.fallback = _allowing(const {'responses', 'completions'});
    expect((await h.run(ask(const [_model]))).errors, isEmpty);
    expect(asked(), ['responses', 'completions', 'responses']);
    expect(h.router.problemOf('openai'), isNull);
  });

  group('a key that may not list the models', () {
    test('is accepted, and the known models are offered', () async {
      server.fallback = _allowing(const {'completions'});
      final h = harness();
      final key = await h.router.verify(openAi(), keyFor(openAi()));
      expect(key.secret, 'secret-key-for-tests-0001');
      await h.router.check(openAi());
      final models = await h.router.discoverModels(openAi());
      expect(models.map((model) => model.ref), contains(_model));
      expect(asked(), everyElement('models'));
    });

    test('is still refused when it is wrong', () async {
      server.fallback = (_) => _refused;
      await expectLater(
        harness().router.verify(openAi(), keyFor(openAi())),
        throwsA(
          isA<LlmException>().having((e) => e.failure, 'why', LlmFailure.auth),
        ),
      );
    });
  });

  test('a key that may not make pictures stays good for the rest', () async {
    server.fallback = (_) => _lacks('api.model.images.request');
    final h = harness();
    await expectLater(
      h.router.makeImages(
        ImageRequest(
          model: h.router.mediaModels('openai', MediaTask.makeImages).first.ref,
          prompt: 'A cat',
          cancel: CancelToken(),
        ),
      ),
      throwsA(
        isA<LlmException>().having(
          (error) => error.failure,
          'why',
          LlmFailure.keyRestricted,
        ),
      ),
    );
    expect(h.router.problemOf('openai'), isNull);
    expect(h.router.restsOf('openai'), isEmpty);
  });
}
