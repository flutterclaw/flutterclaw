import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('cancelling a parent cancels its children, not the reverse', () {
    final parent = CancelToken();
    final child = parent.child();
    final sibling = parent.child();
    child.cancel('mine');
    expect(parent.isCancelled, isFalse);
    expect(sibling.isCancelled, isFalse);
    parent.cancel('all');
    expect(sibling.isCancelled, isTrue);
    expect(sibling.reason, 'all');
    expect(child.reason, 'mine', reason: 'the first reason wins');
  });

  test('a child of a cancelled token is born cancelled', () {
    final parent = CancelToken()..cancel('stop');
    expect(parent.child().isCancelled, isTrue);
  });

  test('listeners run once and can be removed', () {
    final token = CancelToken();
    var calls = 0;
    token.onCancel((_) => calls++);
    final remove = token.onCancel((_) => calls += 100);
    remove();
    token
      ..cancel()
      ..cancel();
    expect(calls, 1);
  });

  test('race throws on cancel and ignores the late result', () async {
    final token = CancelToken();
    final work = Completer<int>();
    final raced = token.race(work.future);
    token.cancel('user');
    await expectLater(
      raced,
      throwsA(
        isA<CancelledException>().having((e) => e.reason, 'reason', 'user'),
      ),
    );
    work.completeError(StateError('late')); // must not surface anywhere
    await pumpEventQueue();
  });

  test('delay ends early when cancelled', () async {
    final token = CancelToken();
    final watch = Stopwatch()..start();
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 10), token.cancel),
    );
    await expectLater(
      token.delay(const Duration(seconds: 30)),
      throwsA(isA<CancelledException>()),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
