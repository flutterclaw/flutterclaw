import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  test('Mutex runs sections in order and survives errors', () async {
    final mutex = Mutex();
    final log = <int>[];
    final futures = [
      for (var i = 0; i < 5; i++)
        mutex.run(() async {
          await Future<void>.delayed(Duration(milliseconds: 5 - i));
          log.add(i);
          if (i == 2) throw StateError('boom');
        }),
    ];
    await Future.wait(futures.map((f) => f.catchError((Object _) {})));
    expect(log, [0, 1, 2, 3, 4]);
    expect(mutex.isBusy, isFalse);
  });

  test('Semaphore never exceeds its permits and honours a new limit', () async {
    final semaphore = Semaphore(2);
    var running = 0;
    var peak = 0;
    Future<void> job() => semaphore.run(() async {
      peak = max(peak, ++running);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      running--;
    });
    await Future.wait([for (var i = 0; i < 9; i++) job()]);
    expect(peak, 2);
    peak = 0;
    semaphore.permits = 4;
    await Future.wait([for (var i = 0; i < 9; i++) job()]);
    expect(peak, 4);
    expect(semaphore.held, 0);
  });

  test(
    'Coalescer delivers the first update at once and merges the rest',
    () async {
      final out = <String>[];
      final coalescer = Coalescer<String>(
        window: const Duration(milliseconds: 20),
        onFlush: out.add,
        merge: (a, b) => a + b,
      );
      'hello'.split('').forEach(coalescer.add);
      expect(out, ['h']);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(out, ['h', 'ello']);
      coalescer
        ..add('x')
        ..add('y')
        ..flush();
      expect(out, ['h', 'ello', 'x', 'y']);
      expect(coalescer.hasPending, isFalse);
    },
  );

  test('RingBuffer honours both limits and keeps the newest entry', () {
    final ring = RingBuffer<String>(
      maxEntries: 3,
      maxBytes: 10,
      sizeOf: (s) => s.length,
    );
    ['aa', 'bb', 'cc', 'dd'].forEach(ring.add);
    expect(ring.values, ['bb', 'cc', 'dd']);
    ring.add('123456789');
    expect(ring.values, ['123456789']);
    ring.add('01234567890123');
    expect(ring.values, ['01234567890123']);
    ring.replaceLast('z');
    expect(ring.bytes, 1);
  });

  test(
    'ReconnectBackoff stays within the ceiling and resets only when stable',
    () {
      final backoff = ReconnectBackoff(random: Random(7));
      for (var attempt = 0; attempt < 12; attempt++) {
        final ceiling = min(15000, 300 * pow(2, attempt));
        expect(backoff.next().inMilliseconds, inInclusiveRange(0, ceiling));
      }
      backoff.connectionClosed(const Duration(seconds: 4));
      expect(backoff.attempt, 12);
      backoff.connectionClosed(const Duration(seconds: 5));
      expect(backoff.attempt, 0);
    },
  );
}
