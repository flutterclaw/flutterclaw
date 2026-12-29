import 'dart:async';

import 'package:fc_core/fc_core.dart' show CancelToken, CancelledException;
import 'package:fc_runtime/testing.dart' show FakeTime;
import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:fc_whatsapp/src/connection/queries.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:test/test.dart';

const _question = WaNode('iq', attributes: {'type': 'get', 'xmlns': 'w:p'});

WaNode _result(String id) =>
    WaNode('iq', attributes: {'id': id, 'type': 'result'});

void main() {
  late FakeTime time;
  late List<WaNode> sent;
  late Queries queries;

  setUp(() {
    time = FakeTime();
    sent = [];
    queries = Queries(time.clock, sent.add);
  });

  test('brings answers to their questions in any order', () async {
    final first = queries.ask(_question);
    final second = queries.ask(_question);
    final [one, two] = [for (final stanza in sent) stanza['id']!];
    expect(one, isNot(two));

    expect(queries.take(_result(two)), isTrue);
    expect(queries.take(_result(one)), isTrue);
    expect((await first)['id'], one);
    expect((await second)['id'], two);
    // It is not a question any more.
    expect(queries.take(_result(one)), isFalse);
  });

  test('throws what the server refuses', () async {
    final answer = queries.ask(_question);
    queries.take(
      WaNode(
        'iq',
        attributes: {'id': sent.single['id']!, 'type': 'error'},
        children: const [
          WaNode('error', attributes: {'code': '404'}),
        ],
      ),
    );
    await expectLater(
      answer,
      throwsA(isA<WaRefused>().having((e) => e.code, 'code', 404)),
    );
  });

  test('somebody who knows the id cannot answer', () async {
    final answer = queries.ask(
      const WaNode('message', attributes: {'id': 'M1'}),
    );
    expect(
      queries.take(const WaNode('message', attributes: {'id': 'M1'})),
      isFalse,
    );
    expect(
      queries.take(
        const WaNode('ack', attributes: {'id': 'M1', 'class': 'receipt'}),
      ),
      isFalse,
    );
    expect(queries.take(_result('M1')), isFalse);
    expect(
      queries.take(
        const WaNode('ack', attributes: {'id': 'M1', 'class': 'message'}),
      ),
      isTrue,
    );
    await answer;
  });

  test('gives up after a while, and leaves nothing behind', () async {
    Object? failure;
    time.run(
      () => unawaited(
        queries
            .ask(_question)
            .then((_) {}, onError: (Object error) => failure = error),
      ),
    );
    await time.elapse(const Duration(seconds: 59));
    expect(failure, isNull);
    await time.elapse(const Duration(seconds: 1));
    expect(failure, isA<TimeoutException>());
    expect(queries.take(_result(sent.single['id']!)), isFalse);
  });

  test('what ran out while the phone slept is given up', () async {
    final failures = <Object>[];
    void ask(Duration limit) => time.run(
      () => unawaited(
        queries
            .ask(_question, limit: limit)
            .then((_) {}, onError: failures.add),
      ),
    );
    ask(const Duration(minutes: 1));
    ask(const Duration(minutes: 20));
    time.clock.advance(const Duration(minutes: 10));
    queries.giveUpOverdue();
    await time.settle();
    expect(failures.single, isA<TimeoutException>());
    expect(time.running, hasLength(1));
  });

  test('leaves no timer when it is cancelled', () async {
    final cancel = CancelToken();
    final answer = time.run(() => queries.ask(_question, cancel: cancel));
    final failed = expectLater(answer, throwsA(isA<CancelledException>()));
    cancel.cancel('stop');
    await failed;
    expect(time.running, isEmpty);
  });

  test('all questions fail with the connection', () async {
    final answers = [queries.ask(_question), queries.ask(_question)];
    final failed = [
      for (final answer in answers)
        expectLater(answer, throwsA(isA<WaClosed>())),
    ];
    queries.fail(const WaClosed(WaEnd.lost));
    await failed.wait;
  });
}
