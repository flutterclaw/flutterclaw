import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';

const ModelRef _first = ModelRef('one', 'model-a');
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
