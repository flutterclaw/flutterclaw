import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/router/retry_policy.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

final Reply _overloaded = _error(503, 'Overloaded');
final Reply _ok = Reply.sse(chatAnswer('Hi'));

const Map<String, String> _eventStream = {'content-type': 'text/event-stream'};

http.StreamedResponse _streamed(String body) => http.StreamedResponse(
  Stream.value(utf8.encode(body)),
  200,
  headers: _eventStream,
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

  group('passing failures', () {
    test('are tried again after growing waits', () async {
      one.replies.addAll([_overloaded, _error(500, 'Oops'), _ok]);
      final h = harness();
      final outcome = await h.run(ask(const [_first]));
      expect(outcome.text, 'Hi');
      expect(outcome.errors, isEmpty);
      expect(outcome.retries.map((r) => r.attempt), [2, 3]);
      expect(outcome.retries.map((r) => r.wait), h.waits);
      expect(outcome.retries.map((r) => r.error.failure), [
        LlmFailure.overloaded,
        LlmFailure.serverError,
      ]);
      expect(h.waits.first, greaterThanOrEqualTo(const Duration(seconds: 1)));
      expect(h.waits.last, greaterThan(h.waits.first));
    });

    test('end after three attempts for what can be done without', () async {
      one.fallback = (_) => _overloaded;
      final outcome = await harness().run(
        ask(const [_first], purpose: LlmPurpose.title),
      );
      expect(outcome.error.failure, LlmFailure.overloaded);
      expect(outcome.error.provider, 'one');
      expect(outcome.error.model, 'model-a');
      expect(outcome.events.whereType<LlmCompleted>(), isEmpty);
      expect(one.seen, hasLength(3));
    });

    group('are waited out when nobody else can answer', () {
      final cases = {
        'a limit that says when it ends': _error(
          429,
          'Rate limit reached for tokens per minute',
          headers: {'retry-after': '45'},
        ),
        'a limit that does not': _error(
          429,
          'Rate limit reached for tokens per minute',
        ),
        'an overloaded provider': _error(529, 'Overloaded'),
        'a broken provider': _error(500, 'Oops'),
      };
      for (final MapEntry(key: name, value: reply) in cases.entries) {
        for (final isForeground in [true, false]) {
          test('$name, ${isForeground ? 'watched' : 'unwatched'}', () async {
            final h = harness(
              environment: TestEnvironment(isForeground: isForeground),
            );
            final start = h.clock.now();
            one.fallback = (_) =>
                h.clock.now().difference(start) >= const Duration(seconds: 40)
                ? _ok
                : reply;
            final outcome = await h.run(ask(const [_first]));
            expect(outcome.text, 'Hi');
            expect(outcome.errors, isEmpty);
            expect(outcome.retries.map((r) => r.wait), h.waits);
          });
        }
      }

      test('for a few minutes and not for ever', () async {
        one.fallback = (_) => _overloaded;
        final h = harness();
        final outcome = await h.run(ask(const [_first]));
        expect(outcome.error.failure, LlmFailure.overloaded);
        expect(h.waits.skip(2), RetryPolicy.patience);
        expect(one.seen, hasLength(8));
      });

      test('for ten minutes at most when it keeps asking for more', () async {
        one.fallback = (_) =>
            _error(429, 'Slow down', headers: {'retry-after': '200'});
        final h = harness();
        final outcome = await h.run(ask(const [_first]));
        expect(outcome.error.failure, LlmFailure.rateLimit);
        expect(h.waits, List.filled(3, const Duration(seconds: 200)));
      });

      test('unless it would take longer than that', () async {
        one.fallback = (_) =>
            _error(429, 'Slow down', headers: {'retry-after': '900'});
        final h = harness();
        final outcome = await h.run(ask(const [_first]));
        expect(outcome.error.failure, LlmFailure.rateLimit);
        expect(h.waits, isEmpty);
      });

      test('until the user stops it', () async {
        one.fallback = (_) => _overloaded;
        final cancel = CancelToken();
        final h = harness();
        h.onWait = (wait) async {
          if (wait == RetryPolicy.patience.first) cancel.cancel('user');
        };
        final outcome = await h.run(ask(const [_first], cancel: cancel));
        expect(outcome.errors.single, isA<Exception>());
        expect(one.seen, hasLength(3));
      });
    });

    test('of the chosen model move on, and the last model is waited '
        'for', () async {
      one.fallback = (_) => _overloaded;
      two.fallback = (_) => _overloaded;
      final outcome = await harness().run(ask(const [_first, _second]));
      // Why the chosen one failed is what the user is told.
      expect(outcome.error.provider, 'one');
      expect(one.seen, hasLength(3));
      expect(two.seen, hasLength(8));
    });

    test('a dropped connection before any text is one of them', () async {
      one.replies.addAll([Reply.sse(': hello\n\n', end: ReplyEnd.drop), _ok]);
      final outcome = await harness().run(ask(const [_first]));
      expect(outcome.text, 'Hi');
      expect(outcome.retries.single.error.failure, LlmFailure.network);
    });

    group('a connection that fails while the phone is online', () {
      final dropped = Reply.sse('', end: ReplyEnd.drop);

      test('is waited out at a server that has answered before', () async {
        final h = harness();
        one.fallback = (_) =>
            h.waits.fold(Duration.zero, (sum, wait) => sum + wait) <
                const Duration(seconds: 10)
            ? dropped
            : _ok;
        final outcome = await h.run(
          ask(const [_first], answeredBy: const {'one'}),
        );
        expect(outcome.errors, isEmpty);
        expect(outcome.text, 'Hi');
      });

      test('soon ends at one that never has, which may be a typing '
          'error', () async {
        one.fallback = (_) => dropped;
        final outcome = await harness().run(
          ask(const [_first], answeredBy: const {'two'}),
        );
        expect(outcome.error.failure, LlmFailure.network);
        expect(one.seen, hasLength(3));
      });
    });

    group('silence', () {
      /// Gives [first] to the first request and a good answer to the second.
      /// Without sockets, a busy machine cannot make the good one late.
      Harness silentOnce(Future<http.StreamedResponse> first) {
        var isFirst = true;
        final h = Harness(
          providers: [providerAt(one.url, id: 'one')],
          silenceLimit: const Duration(milliseconds: 40),
          client: MockClient.streaming((_, _) {
            if (!isFirst) return Future.value(_streamed(chatAnswer('Hi')));
            isFirst = false;
            return first;
          }),
        );
        addTearDown(h.close);
        return h;
      }

      test('before an answer starts is one of them', () async {
        final h = silentOnce(Completer<http.StreamedResponse>().future);
        final outcome = await h.run(ask(const [_first]));
        expect(outcome.text, 'Hi');
        expect(outcome.retries.single.error.failure, LlmFailure.timeout);
      });

      test('in the middle of an answer is one of them', () async {
        final left = Completer<void>();
        final body = StreamController<List<int>>(onCancel: left.complete)
          ..add(utf8.encode(': hello\n\n'));
        addTearDown(body.close);
        final h = silentOnce(
          Future.value(
            http.StreamedResponse(body.stream, 200, headers: _eventStream),
          ),
        );
        final outcome = await h.run(ask(const [_first]));
        expect(outcome.text, 'Hi');
        expect(outcome.retries.single.error.failure, LlmFailure.timeout);
        await left.future;
      });
    });

    test('reasoning alone does not prevent another attempt', () async {
      one.replies.addAll([
        Reply.sse(
          sse([
            chatChunk({'reasoning': 'Hm'}),
          ]),
          end: ReplyEnd.drop,
        ),
        _ok,
      ]);
      final outcome = await harness().run(ask(const [_first]));
      expect(outcome.errors, isEmpty);
      expect(outcome.text, 'Hi');
    });
  });

  test('nothing is repeated once the user has read text', () async {
    one.replies.add(
      Reply.sse(
        sse([
          chatChunk({'content': 'Once upon'}),
        ]),
        end: ReplyEnd.drop,
      ),
    );
    final outcome = await harness().run(ask(const [_first, _second]));
    expect(outcome.text, 'Once upon');
    expect(outcome.error.partialText, 'Once upon');
    expect(outcome.retries, isEmpty);
    expect(outcome.changes, isEmpty);
    expect(one.seen, hasLength(1));
    expect(two.seen, isEmpty);
  });

  group('Retry-After', () {
    test('is respected', () async {
      one.replies.add(_error(429, 'Slow down', headers: {'retry-after': '7'}));
      final h = harness();
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect(h.waits, [const Duration(seconds: 7)]);
    });

    test('too long for a person moves on at once', () async {
      one.fallback = (_) =>
          _error(429, 'Slow down', headers: {'retry-after': '120'});
      final h = harness();
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.completed.model, _second);
      expect(h.waits, isEmpty);
    });

    test('is waited out in the background', () async {
      one.replies.add(
        _error(429, 'Slow down', headers: {'retry-after': '120'}),
      );
      final h = harness(environment: TestEnvironment(isForeground: false));
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect(h.waits, [const Duration(minutes: 2)]);
    });
  });

  group('failures that repeat themselves are not repeated', () {
    const cases = {
      LlmFailure.contextOverflow: (
        400,
        "This model's maximum context length is 1000 tokens",
        null,
      ),
      LlmFailure.contentPolicy: (400, 'x', 'content_filter'),
      LlmFailure.formatError: (400, 'messages[0] is malformed', null),
      LlmFailure.payloadTooLarge: (413, 'Request too large: 40 MB', null),
    };
    for (final MapEntry(key: failure, value: (status, message, code))
        in cases.entries) {
      test(failure.name, () async {
        one.fallback = (_) => _error(status, message, code: code);
        final outcome = await harness().run(ask(const [_first, _second]));
        expect(outcome.error.failure, failure);
        expect(one.seen, hasLength(1));
        // Another model would refuse it too, or hide a mistake of ours.
        expect(two.seen, isEmpty);
      });
    }
  });

  group('a limit of the provider behind an aggregator', () {
    final limited = Reply.json(const {
      'error': {
        'code': 429,
        'message': 'Provider returned error',
        'metadata': {'provider_name': 'DeepInfra'},
      },
    }, status: 429);

    test('is waited out when there is no other model', () async {
      one.replies.add(limited);
      final h = harness();
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect(h.waits, hasLength(1));
    });

    test('moves on at once when there is one', () async {
      one.replies.add(limited);
      final h = harness();
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.completed.model, _second);
      expect(h.waits, isEmpty);
    });
  });

  group('little credit', () {
    Reply afford(String tokens) => _error(
      402,
      'This request requires more credits, or fewer max_tokens. You requested '
      'up to 65536 tokens, but can only afford $tokens. To increase, add more '
      'credits',
    );
    Object? limitOf(int index) => one.seen[index].json['max_tokens'];

    test('is enough for a shorter answer, also for the calls after '
        'it', () async {
      one.replies.addAll([afford('7117'), _ok, _ok]);
      final h = harness();
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.text, 'Hi');
      expect(outcome.completed.model, _first);
      expect([limitOf(0), limitOf(1)], [null, 7053]);
      await h.run(ask(const [_first]));
      expect(one.seen, hasLength(3));
      expect(limitOf(2), 7053);

      // By then somebody may have paid.
      h.clock.advance(const Duration(minutes: 10));
      await h.run(ask(const [_first]));
      expect(limitOf(3), isNull);
    });

    test('that shrinks makes the answers shorter again', () async {
      one.replies.addAll([afford('7,117'), _ok, afford('5000'), _ok]);
      final h = harness();
      await h.run(ask(const [_first]));
      expect((await h.run(ask(const [_first]))).text, 'Hi');
      expect(limitOf(3), 4936);
    });

    test('is left alone while somebody else can answer in full', () async {
      one.replies.add(afford('600'));
      final h = harness();
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.completed.model, _second);
      expect(
        one.seen.where((request) => request.json['max_tokens'] == 536),
        isEmpty,
      );
    });

    test('is used up when nobody else can answer', () async {
      one.replies.addAll([afford('600'), _ok]);
      final outcome = await harness().run(ask(const [_first]));
      expect(outcome.text, 'Hi');
      expect(limitOf(1), 536);
    });

    test('that is still refused is none', () async {
      one.fallback = (_) => afford('7117');
      final outcome = await harness().run(ask(const [_first]));
      expect(outcome.error.failure, LlmFailure.billing);
      expect(one.seen, hasLength(2));
    });

    test('that is too little to say anything is none', () async {
      one.fallback = (_) => afford('200');
      final outcome = await harness().run(ask(const [_first]));
      expect(outcome.error.failure, LlmFailure.billing);
      expect(one.seen, hasLength(1));
    });

    test('is no reason to ask for a longer answer', () async {
      one.fallback = (_) => afford('7117');
      final outcome = await harness().run(
        ask(const [_first], maxOutputTokens: 1000),
      );
      expect(outcome.error.failure, LlmFailure.billing);
      expect(one.seen, hasLength(1));
      expect(limitOf(0), 1000);
    });
  });

  group('other models', () {
    test('are used in order, and the change is announced', () async {
      one.fallback = (_) => _error(402, 'Insufficient credits');
      final outcome = await harness().run(ask(const [_first, _second]));
      expect(outcome.completed.model, _second);
      final change = outcome.changes.single;
      expect((change.from, change.to), (_first, _second));
      expect(change.error.failure, LlmFailure.billing);
    });

    test('are never used without being asked for', () async {
      one.fallback = (_) => _error(402, 'Insufficient credits');
      final h = harness();
      final outcome = await h.run(ask(const [_first]));
      expect(outcome.error.failure, LlmFailure.billing);
      expect(outcome.changes, isEmpty);
      expect(two.seen, isEmpty);
    });

    test('that also fail leave the first error', () async {
      one.fallback = (_) => _error(402, 'Insufficient credits');
      two.fallback = (_) => _overloaded;
      final outcome = await harness().run(ask(const [_first, _second]));
      expect(outcome.error.failure, LlmFailure.billing);
      expect(outcome.error.provider, 'one');
    });

    test('attempts are counted for each', () async {
      one.fallback = (_) => _overloaded;
      two.replies.add(_overloaded);
      final outcome = await harness().run(ask(const [_first, _second]));
      expect(outcome.retries.map((r) => r.attempt), [2, 3, 2]);
    });

    test('an unknown provider does not end up at another', () async {
      final outcome = await harness().run(
        ask(const [ModelRef('missing', 'x')]),
      );
      expect(outcome.error.failure, LlmFailure.notConfigured);
      expect(one.seen, isEmpty);
      expect(two.seen, isEmpty);
    });
  });

  group('retired models', () {
    ProviderConfig groq() => providerAt(one.url, id: 'groq');
    const old = ModelRef('groq', 'llama-3.3-70b-versatile');
    const replacement = ModelRef('groq', 'openai/gpt-oss-120b');

    test('are replaced once their day has come', () async {
      final h = Harness(providers: [groq()], now: DateTime.utc(2026, 8, 16, 1));
      addTearDown(h.close);
      final outcome = await h.run(ask(const [old]));
      expect(outcome.completed.model, replacement);
      expect(outcome.changes.single.to, replacement);
      expect(one.seen.single.json['model'], replacement.model);
    });

    test('are left alone until then, unless they fail', () async {
      final h = Harness(providers: [groq()], now: DateTime.utc(2026, 8));
      addTearDown(h.close);
      expect((await h.run(ask(const [old]))).completed.model, old);
      one.replies.add(_error(404, 'x', code: 'model_not_found'));
      final outcome = await h.run(ask(const [old]));
      expect(outcome.completed.model, replacement);
      expect(outcome.changes.single.error.failure, LlmFailure.modelNotFound);
    });
  });

  test('requests share one connection', () async {
    final h = harness();
    for (var i = 0; i < 3; i++) {
      await h.run(ask(const [_first]));
      // Lets the client put the connection back.
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(one.seen.map((request) => request.clientPort).toSet(), hasLength(1));
  });

  test('a finished answer is followed by nothing', () async {
    final outcome = await harness().run(ask(const [_first]));
    expect(outcome.events.last, isA<LlmCompleted>());
    expect(outcome.errors, isEmpty);
  });
}
