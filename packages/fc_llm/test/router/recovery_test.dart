import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/router/route_memory.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';

const ModelRef _first = ModelRef('one', 'model-a');
const ModelRef _second = ModelRef('two', 'model-b');

Reply _error(
  int status,
  String message, {
  Map<String, String> headers = const {},
  String? code,
}) => Reply.json(
  {
    'error': {'message': message, 'code': ?code},
  },
  status: status,
  headers: headers,
);

final Reply _ok = Reply.sse(chatAnswer('Hi'));
final Reply _noSuchModel = _error(
  404,
  'The model `model-a` does not exist or you do not have access to it.',
  code: 'model_not_found',
);

void main() {
  late FakeServer one;
  late FakeServer two;

  setUp(() async {
    one = await FakeServer.start();
    two = await FakeServer.start();
    one.fallback = (_) => _ok;
    two.fallback = (_) => _ok;
  });
  tearDown(() async {
    await one.close();
    await two.close();
  });

  Harness harness({
    List<Credential>? credentials,
    TestEnvironment? environment,
    DateTime? now,
    bool realWaits = false,
    bool isLocal = false,
  }) {
    final harness = Harness(
      providers: [
        providerAt(one.url, id: 'one', isLocal: isLocal),
        providerAt(two.url, id: 'two'),
      ],
      credentials: credentials,
      environment: environment,
      now: now,
      realWaits: realWaits,
    );
    addTearDown(harness.close);
    return harness;
  }

  group('credentials', () {
    Credential key(String id) => keyFor(
      providerAt(one.url, id: 'one'),
      id: id,
      secret: 'secret-of-$id',
    );
    List<String?> sentKeys() => [
      for (final request in one.seen) request.headers['authorization'],
    ];

    group('with credit for a shorter answer', () {
      Reply afford(int tokens) => _error(
        402,
        'You requested up to 65536 tokens, but can only afford $tokens.',
      );
      // Key a can pay for [left] tokens, and key b answers with [other].
      Future<List<String>> threeTexts(int left, Reply other) async {
        one.fallback = (request) {
          if (request.headers['authorization'] != 'Bearer secret-of-a') {
            return other;
          }
          final asked = request.json['max_tokens'] as int?;
          return asked == null || asked > left ? afford(left) : _ok;
        };
        final h = harness(credentials: [key('a'), key('b')]);
        final texts = <String>[];
        for (var i = 0; i < 3; i++) {
          texts.add((await h.run(ask(const [_first]))).text);
          h.clock.advance(const Duration(minutes: 1));
        }
        return texts;
      }

      test('answer, whatever the next one is like', () async {
        for (final other in [
          _error(402, 'Insufficient credits'),
          _error(401, 'Invalid key'),
          afford(600),
        ]) {
          one.seen.clear();
          expect(await threeTexts(40000, other), ['Hi', 'Hi', 'Hi']);
          expect(sentKeys(), everyElement('Bearer secret-of-a'));
        }
      });

      test('are tried again soon, when the next one is refused', () async {
        final texts = await threeTexts(2000, _error(401, 'Invalid key'));
        expect(texts.skip(1), ['Hi', 'Hi']);
      });
    });

    test('rotate when one is refused, and the bad one rests', () async {
      one.fallback = (request) =>
          request.headers['authorization'] == 'Bearer secret-of-a'
          ? _error(401, 'Invalid key')
          : _ok;
      final h = harness(credentials: [key('a'), key('b')]);
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect(sentKeys(), [
        'Bearer secret-of-a',
        'Bearer secret-of-b',
        'Bearer secret-of-b',
      ]);
      final problem = h.router.problemOf('one')!;
      expect(problem.credentialId, 'a');
      expect(problem.needsSignIn, isTrue);
      expect(h.router.restsOf('one'), {
        'a': (
          until: h.clock.now().add(const Duration(minutes: 5)),
          failure: LlmFailure.auth,
        ),
      });

      h.clock.advance(const Duration(minutes: 6));
      await h.run(ask(const [_first]));
      expect(sentKeys()[3], 'Bearer secret-of-a');
      h.clock.advance(const Duration(minutes: 6));
      expect(h.router.restsOf('one'), isEmpty);
    });

    test('a limited one gets a second chance before the next', () async {
      one.fallback = (request) =>
          request.headers['authorization'] == 'Bearer secret-of-a'
          ? _error(429, 'Rate limit exceeded')
          : _ok;
      final h = harness(credentials: [key('a'), key('b')]);
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect(sentKeys(), [
        'Bearer secret-of-a',
        'Bearer secret-of-a',
        'Bearer secret-of-b',
      ]);
    });

    test('the next is asked for a model that the first does not see', () async {
      // Each can belong to another organization, with models of its own.
      one.fallback = (request) =>
          request.headers['authorization'] == 'Bearer secret-of-a'
          ? _noSuchModel
          : _ok;
      final h = harness(credentials: [key('a'), key('b')]);
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.text, 'Hi');
      expect(outcome.completed.model, _first);
      expect(sentKeys(), ['Bearer secret-of-a', 'Bearer secret-of-b']);
      // It is still good for everything else.
      expect(h.router.restsOf('one'), isEmpty);
    });

    test('a model that is missing is said to be, whatever the next one '
        'meets', () async {
      one.fallback = (request) =>
          request.headers['authorization'] == 'Bearer secret-of-a'
          ? _noSuchModel
          : _error(401, 'Invalid key');
      final h = harness(credentials: [key('a'), key('b')]);
      final failed = await h.run(ask(const [_first]));
      expect(failed.error.failure, LlmFailure.modelNotFound);
      expect(sentKeys(), ['Bearer secret-of-a', 'Bearer secret-of-b']);
      expect(h.router.problemOf('one')!.credentialId, 'b');
    });

    test('a new secret starts with a clean record', () async {
      one.replies.add(_error(401, 'Invalid key'));
      final h = harness(credentials: [key('a')]);
      final failed = await h.run(ask(const [_first, _second]));
      expect(failed.error.failure, LlmFailure.auth);
      h.store.credentials[0] = keyFor(
        providerAt(one.url, id: 'one'),
        id: 'a',
        secret: 'fresh-secret',
      );
      expect((await h.run(ask(const [_first, _second]))).text, 'Hi');
      expect(sentKeys().last, 'Bearer fresh-secret');
      expect(h.router.problemOf('one'), isNull);
    });

    test('a resting account is skipped while there is a fallback', () async {
      one.replies.add(_error(402, 'Insufficient credits'));
      final h = harness();
      await h.run(ask(const [_first, _second]));
      await h.run(ask(const [_first, _second]));
      expect(one.seen, hasLength(1));
      h.router.resetHealth('one');
      await h.run(ask(const [_first, _second]));
      expect(one.seen, hasLength(2));
    });

    test('a lone account is asked again at once', () async {
      one.replies.add(_error(402, 'Insufficient credits'));
      final h = harness();
      await h.run(ask(const [_first]));
      expect(h.router.problemOf('one')!.needsSignIn, isFalse);
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect(h.router.problemOf('one'), isNull);
    });

    test('none at all is explained', () async {
      final h = harness(credentials: []);
      final outcome = await h.run(ask(const [_first]));
      expect(outcome.error.failure, LlmFailure.notConfigured);
      expect(one.seen, isEmpty);
    });

    test('a local server needs none', () async {
      final h = harness(credentials: [], isLocal: true);
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect(one.seen.single.headers.containsKey('authorization'), isFalse);
    });
  });

  group('repairs', () {
    test('refused provider state is dropped, for good', () async {
      final history = [
        LlmMessage.user('a'),
        LlmMessage(
          LlmRole.assistant,
          const [TextPart('b')],
          replay: ReplayState(
            format: 'openai_chat',
            host: one.host,
            model: 'z',
            items: const [
              {
                'state': {'reasoning': 'secret-thought'},
              },
              {'part': 0},
            ],
          ),
        ),
        LlmMessage.user('c'),
      ];
      final h = Harness(providers: [providerAt(one.url, id: 'openrouter')]);
      addTearDown(h.close);
      one.replies.add(_error(400, 'bad', code: 'invalid_encrypted_content'));
      const ref = ModelRef('openrouter', 'z');
      final request = ask(const [ref], messages: history, sessionId: 's');
      final outcome = await h.run(request);
      expect(outcome.text, 'Hi');
      await h.run(request);
      expect(one.seen.map((s) => s.body.contains('secret-thought')), [
        true,
        false,
        false,
      ]);
    });

    test('what came after a summary is not taken for refused state', () {
      final memory = RouteMemory()..dropReplay('host', 'z', 's', 40);
      expect(memory.replayFrom('host', 'z', 's', 42), 40);
      expect(memory.replayFrom('host', 'z', 's', 6), 0);
      expect(memory.replayFrom('host', 'z', 's', 50), 0);
    });

    test('a model that must think is left alone, for good', () async {
      final h = Harness(providers: [providerAt(one.url, id: 'openrouter')]);
      addTearDown(h.close);
      one.replies.add(_error(400, 'Reasoning is mandatory for this endpoint'));
      final request = ask(const [
        ModelRef('openrouter', 'z-ai/glm-5.3'),
      ], effort: ReasoningEffort.low);
      expect((await h.run(request)).text, 'Hi');
      await h.run(request);
      expect(one.seen.map((s) => s.json.containsKey('reasoning')), [
        true,
        false,
        false,
      ]);
    });

    test('a server that refuses a level answers without it', () async {
      final h = Harness(
        providers: [providerAt(one.url, id: 'den', isCustom: true)],
      );
      addTearDown(h.close);
      one.replies.add(
        _error(422, 'Extra inputs are not permitted: body.reasoning_effort'),
      );
      final request = ask(const [
        ModelRef('den', 'moonshot/kimi-k3'),
      ], effort: ReasoningEffort.low);
      expect((await h.run(request)).text, 'Hi');
      expect((await h.run(request)).text, 'Hi');
      expect(one.seen.map((s) => s.json['reasoning_effort']), [
        'low',
        null,
        null,
      ]);
    });

    test('a level of ours never ends a chat', () async {
      final h = Harness(
        providers: [providerAt(one.url, id: 'den', isCustom: true)],
      );
      addTearDown(h.close);
      one.replies.add(_error(400, 'Bad request'));
      final request = ask(const [ModelRef('den', 'moonshot/kimi-k3')]);
      expect((await h.run(request)).text, 'Hi');
      expect((await h.run(request)).text, 'Hi');
      expect(one.seen.map((s) => s.json['reasoning_effort']), [
        'high',
        null,
        null,
      ]);
    });

    group('a model that takes no tools', () {
      final refusal = _error(400, 'gemma3:12b does not support tools');
      List<bool> offered() => [
        for (final request in one.seen) request.json.containsKey('tools'),
      ];

      test('is asked without them, and knows that it cannot act', () async {
        one.replies.add(refusal);
        final h = harness();
        final request = ask(const [_first, _second], tools: const [readFile]);
        expect((await h.run(request)).text, 'Hi');
        expect((await h.run(request)).text, 'Hi');
        expect(offered(), [true, false, false]);
        expect(two.seen, isEmpty);
        expect(one.seen.first.body, isNot(contains('You cannot use tools')));
        expect(one.seen.last.body, contains('Be kind.'));
        expect(one.seen.last.body, contains('You cannot use tools'));
      });

      test('is offered them again after an hour', () async {
        one.replies.add(refusal);
        final h = harness();
        final request = ask(const [_first], tools: const [readFile]);
        await h.run(request);
        h.clock.advance(const Duration(minutes: 59));
        await h.run(request);
        h.clock.advance(const Duration(minutes: 2));
        await h.run(request);
        expect(offered(), [true, false, false, true]);
      });

      test('reads in words what another model did with tools', () async {
        one.replies.add(refusal);
        final outcome = await harness().run(
          ask(
            const [_first],
            tools: const [readFile],
            messages: [
              LlmMessage.user('Read it'),
              const LlmMessage(LlmRole.assistant, [
                ToolCallPart(
                  id: 'call-1',
                  name: 'read_file',
                  argumentsJson: '{"path":"a"}',
                ),
              ]),
              const LlmMessage(LlmRole.tool, [
                ToolResultPart(
                  callId: 'call-1',
                  toolName: 'read_file',
                  parts: [TextPart('Buy milk')],
                ),
              ]),
              LlmMessage.assistant('You need milk.'),
              LlmMessage.user('And now?'),
            ],
          ),
        );
        expect(outcome.text, 'Hi');
        final sent = one.seen.last.json.objects('messages').toList();
        expect(sent.map((message) => message['role']), [
          'system',
          'user',
          'assistant',
          'user',
          'assistant',
          'user',
        ]);
        expect(sent[2]['content'], 'I used read_file.');
        expect(sent[3]['content'], contains('The tool read_file returned'));
        expect(sent[3]['content'], endsWith('Buy milk'));
        expect(one.seen.last.body, isNot(contains('tool_call')));
      });

      test('that refuses even then is an error', () async {
        one.fallback = (_) => refusal;
        final outcome = await harness().run(
          ask(const [_first], tools: const [readFile]),
        );
        expect(outcome.error.failure, LlmFailure.toolsUnsupported);
        expect(offered(), [true, false]);
      });
    });
  });

  group('without a connection', () {
    test('it waits and spends no attempt', () async {
      final environment = TestEnvironment(isOnline: false);
      final h = harness(environment: environment, realWaits: true);
      final running = h.run(ask(const [_first]));
      while (!environment.isWatched) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(one.seen, isEmpty);
      environment.isOnline = true;
      final outcome = await running;
      expect(outcome.text, 'Hi');
      expect(outcome.retries, isEmpty);
      expect(environment.isWatched, isFalse);
    });

    test('it gives up after two minutes', () async {
      final h = harness(environment: TestEnvironment(isOnline: false));
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.error.failure, LlmFailure.network);
      expect(h.waits, [const Duration(minutes: 2)]);
      expect(one.seen, isEmpty);
    });

    test('a local server is asked anyway', () async {
      final h = harness(
        environment: TestEnvironment(isOnline: false),
        isLocal: true,
      );
      expect((await h.run(ask(const [_first]))).text, 'Hi');
    });
  });

  group('cancelling', () {
    test('the request closes the connection', () async {
      one.replies.add(
        Reply.sse(
          sse([
            chatChunk({'content': 'Once'}),
          ]),
          end: ReplyEnd.hang,
        ),
      );
      final cancel = CancelToken();
      final h = harness();
      final events = <LlmEvent>[];
      final done = Completer<Object>();
      h.router.generate(ask(const [_first], cancel: cancel)).listen((event) {
        events.add(event);
        if (event is TextDelta) cancel.cancel('stop button');
      }, onError: done.complete);
      final error = await done.future as LlmException;
      expect(error.failure, LlmFailure.cancelled);
      expect(error.partialText, 'Once');
      await one.clientGone.future.timeout(const Duration(seconds: 2));
    });

    test('the subscription closes the connection', () async {
      one.replies.add(Reply.silence);
      final arrived = one.arrivals.first;
      final h = harness();
      final subscription = h.router.generate(ask(const [_first])).listen(null);
      await arrived;
      await subscription.cancel();
      await one.clientGone.future.timeout(const Duration(seconds: 2));
    });

    test('ends a wait at once', () async {
      one.replies.add(_error(429, 'x', headers: {'retry-after': '25'}));
      final cancel = CancelToken();
      final h = harness(realWaits: true);
      final watch = Stopwatch()..start();
      final errors = <Object>[];
      final done = Completer<void>();
      h.router
          .generate(ask(const [_first], cancel: cancel))
          .listen(
            (event) {
              if (event is LlmRetrying) cancel.cancel();
            },
            onError: errors.add,
            onDone: done.complete,
          );
      await done.future;
      expect((errors.single as LlmException).isCancelled, isTrue);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('before the start sends nothing', () async {
      final outcome = await harness().run(
        ask(const [_first], cancel: CancelToken()..cancel()),
      );
      expect(outcome.error.isCancelled, isTrue);
      expect(one.seen, isEmpty);
    });

    test('closing the router ends everything', () async {
      one.replies.add(Reply.silence);
      final arrived = one.arrivals.first;
      final h = harness();
      final running = h.run(ask(const [_first]));
      await arrived;
      h.router.close();
      expect((await running).error.isCancelled, isTrue);
      await one.clientGone.future.timeout(const Duration(seconds: 2));
    });
  });

  test('a call of an answer that the provider broke off is asked for '
      'again', () async {
    one.replies.add(
      Reply.sse(
        sse([
          chatChunk({
            'tool_calls': [
              {
                'index': 0,
                'id': 'a',
                'function': {'name': 'read_file', 'arguments': '{"path":"x"}'},
              },
            ],
          }),
          chatChunk({}, finish: 'insufficient_system_resource'),
        ], done: true),
      ),
    );
    final outcome = await harness().run(
      ask(const [_first], tools: const [readFile]),
    );
    expect(outcome.completed.message.toolCalls, isEmpty);
    expect(outcome.text, 'Hi');
    expect(one.seen, hasLength(2));
  });
}
