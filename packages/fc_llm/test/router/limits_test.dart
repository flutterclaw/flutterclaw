import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';
import '../support/refusals.dart';

const ModelRef _first = ModelRef('one', 'model-a');

/// Another model of the same account.
const ModelRef _sibling = ModelRef('one', 'model-a-lite');
const ModelRef _second = ModelRef('two', 'model-b');

Reply _busy(int status, {required int seconds}) => Reply.json(
  const {
    'error': {'message': 'Too many requests'},
  },
  status: status,
  headers: {'retry-after': '$seconds'},
);

/// What happens when an account, or one of its models, can do no more for a
/// while.
void main() {
  late FakeServer one;
  late FakeServer two;

  setUp(() async {
    one = await FakeServer.start();
    two = await FakeServer.start();
    one.fallback = (_) => Reply.sse(chatAnswer('from one'));
    two.fallback = (_) => Reply.sse(chatAnswer('from two'));
  });
  tearDown(() async {
    await one.close();
    await two.close();
  });

  Harness harness({
    List<Credential>? credentials,
    bool isForeground = true,
    DateTime? now,
  }) {
    final harness = Harness(
      providers: [
        providerAt(one.url, id: 'one'),
        providerAt(two.url, id: 'two'),
      ],
      credentials: credentials,
      environment: TestEnvironment(isForeground: isForeground),
      now: now,
    );
    addTearDown(harness.close);
    return harness;
  }

  List<Object?> asked(FakeServer server) => [
    for (final request in server.seen) request.json['model'],
  ];

  test('a limit of the month lets another account answer, and is asked about '
      'again long before', () async {
    one.fallback = (_) => Reply.json(const {
      'error': {
        'type': 'invalid_request_error',
        'message':
            'You have reached your specified API usage limits. You will regain '
            'access on 2026-02-01 at 00:00 UTC.',
      },
    }, status: 400);
    final h = harness(now: DateTime.utc(2026, 1, 15, 12));
    for (var i = 0; i < 2; i++) {
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.text, 'from two');
    }
    expect(one.seen, hasLength(1));
    // Somebody may have raised it in the meantime.
    h.clock.advance(const Duration(hours: 1, seconds: 1));
    one.fallback = (_) => Reply.sse(chatAnswer('from one'));
    expect((await h.run(ask(const [_first, _second]))).text, 'from one');
  });

  group('a limit of one model', () {
    setUp(() {
      one.fallback = (request) => request.json['model'] == _first.model
          ? _busy(429, seconds: 3600)
          : Reply.sse(chatAnswer('from the sibling'));
    });

    test('leaves the other models of the account alone', () async {
      final h = harness();
      await h.run(ask(const [_first, _second]));
      final outcome = await h.run(ask(const [_sibling, _second]));
      expect(outcome.text, 'from the sibling');
      expect(outcome.changes, isEmpty);
    });

    test('is remembered until it ends, also when a sibling answers '
        'meanwhile', () async {
      final h = harness();
      await h.run(ask(const [_first, _second]));
      await h.run(ask(const [_sibling]));
      one.seen.clear();
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.text, 'from two');
      expect(one.seen, isEmpty);

      h.clock.advance(const Duration(hours: 1));
      await h.run(ask(const [_first, _second]));
      expect(asked(one), [_first.model]);
    });

    test('says how long it still lasts', () async {
      two.fallback = (_) => Reply.json(const {'error': 'Oops'}, status: 400);
      final h = harness();
      await h.run(ask(const [_first, _second]));
      h.clock.advance(const Duration(minutes: 20));
      final outcome = await h.run(ask(const [_first, _second]));
      expect(outcome.changes.single.error.failure, LlmFailure.rateLimit);
      expect(
        outcome.changes.single.error.retryAfter,
        const Duration(minutes: 40),
      );
    });

    test('is no reason to call the key blocked', () async {
      final h = harness();
      await h.run(ask(const [_first, _second]));
      expect(h.router.restsOf('one'), isEmpty);
      expect(h.router.problemOf('one'), isNull);
    });

    test('lets another key answer with the same model', () async {
      final provider = providerAt(one.url, id: 'one');
      one.fallback = (request) =>
          request.headers['authorization'] == 'Bearer secret-of-a' &&
              request.json['model'] == _first.model
          ? _busy(429, seconds: 3600)
          : Reply.sse(chatAnswer('Hi'));
      final h = harness(
        credentials: [
          for (final id in const ['a', 'b'])
            keyFor(provider, id: id, secret: 'secret-of-$id'),
        ],
      );
      for (final model in const [_first, _first, _sibling]) {
        expect((await h.run(ask([model]))).text, 'Hi');
      }
      expect(
        [for (final request in one.seen) request.headers['authorization']],
        [
          'Bearer secret-of-a',
          'Bearer secret-of-b',
          'Bearer secret-of-b',
          'Bearer secret-of-a',
        ],
      );
    });

    test('is forgotten with a new key, and when the account is '
        'checked', () async {
      final provider = providerAt(one.url, id: 'one');
      final h = harness();
      await h.run(ask(const [_first, _second]));
      one.seen.clear();
      h.store.credentials[0] = keyFor(provider, secret: 'a-newer-secret');
      await h.run(ask(const [_first, _second]));
      expect(asked(one), [_first.model]);

      one.replies.add(Reply.json(const {'data': <Object>[]}));
      await h.router.check(provider);
      one.seen.clear();
      await h.run(ask(const [_first, _second]));
      expect(asked(one), [_first.model]);
    });
  });

  group('a limit of the whole account', () {
    for (final (name, reply) in [
      ('by a plan', Reply.json(planLimit(seconds: 600), status: 429)),
      ('for hours that nobody explains', _busy(429, seconds: 3 * 3600)),
    ]) {
      test('$name keeps its other models from being asked', () async {
        one.fallback = (_) => reply;
        final h = harness();
        await h.run(ask(const [_first, _second]));
        one.seen.clear();
        final outcome = await h.run(ask(const [_sibling, _second]));
        expect(outcome.text, 'from two');
        expect(one.seen, isEmpty);
        expect(h.router.restsOf('one'), contains('main'));
      });
    }
  });

  group('the free requests of a day at Google', () {
    setUp(() {
      one.fallback = (request) => request.json['model'] == _first.model
          ? Reply.json(googleLimit(googleDayOfModel), status: 429)
          : Reply.sse(chatAnswer('from the sibling'));
    });

    for (final isForeground in const [true, false]) {
      test('keep nobody waiting, ${isForeground ? 'watched' : 'unwatched'}, '
          'and say when they are back', () async {
        final h = harness(
          isForeground: isForeground,
          now: DateTime.utc(2027, 1, 15, 12),
        );
        final outcome = await h.run(ask(const [_first]));
        expect(h.waits, isEmpty);
        expect(one.seen, hasLength(1));
        expect(outcome.error.failure, LlmFailure.rateLimit);
        expect(outcome.error.retryAfter, const Duration(hours: 20));
      });
    }

    test('are asked for once, and again on the next day', () async {
      final h = harness(now: DateTime.utc(2027, 1, 15, 12));
      for (var i = 0; i < 3; i++) {
        final outcome = await h.run(ask(const [_first, _second]));
        expect(outcome.text, 'from two');
        h.clock.advance(const Duration(hours: 6));
      }
      expect(asked(one), [_first.model]);
      expect(
        (await h.run(ask(const [_sibling, _second]))).text,
        'from the sibling',
      );
      h.clock.advance(const Duration(hours: 2));
      await h.run(ask(const [_first, _second]));
      expect(asked(one), [_first.model, _sibling.model, _first.model]);
    });
  });

  group('while the app is in the background', () {
    for (final (status, seconds) in const [
      (429, 31),
      (429, 300),
      (429, 590),
      (503, 300),
    ]) {
      test('another account answers at once after a $status for $seconds '
          'seconds', () async {
        one.fallback = (_) => _busy(status, seconds: seconds);
        final h = harness(isForeground: false);
        final outcome = await h.run(ask(const [_first, _second]));
        expect(outcome.text, 'from two');
        expect(h.waits, isEmpty);
        expect(one.seen, hasLength(1));
      });
    }

    test('another key answers at once', () async {
      one.fallback = (request) =>
          request.headers['authorization'] == 'Bearer secret-of-a'
          ? _busy(429, seconds: 300)
          : Reply.sse(chatAnswer('from the other key'));
      final provider = providerAt(one.url, id: 'one');
      final h = harness(
        isForeground: false,
        credentials: [
          for (final id in const ['a', 'b'])
            keyFor(provider, id: id, secret: 'secret-of-$id'),
        ],
      );
      final outcome = await h.run(ask(const [_first]));
      expect(outcome.text, 'from the other key');
      expect(h.waits, isEmpty);
    });

    test('a title is given up at once, and an answer is waited for', () async {
      one.fallback = (_) => _busy(429, seconds: 300);
      final h = harness(isForeground: false);
      final title = await h.run(ask(const [_first], purpose: LlmPurpose.title));
      expect(title.error.failure, LlmFailure.rateLimit);
      expect(h.waits, isEmpty);

      one.replies.add(_busy(429, seconds: 300));
      one.fallback = (_) => Reply.sse(chatAnswer('from one'));
      expect((await h.run(ask(const [_first]))).text, 'from one');
      expect(h.waits, [const Duration(minutes: 5)]);
    });
  });
}
