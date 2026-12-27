import 'dart:async';
import 'dart:isolate';

import 'package:fc_daemon/src/isolate/remote.dart';
import 'package:test/test.dart';

/// Lives in the other isolate.
final class _Counter {
  int value = 0;
  int cancelled = 0;
  int emitted = 0;
  final RawReceivePort unsendable = RawReceivePort();

  Stream<int> count() {
    // Ends with its isolate.
    // ignore: close_sinks
    late final StreamController<int> controller;
    Timer? timer;
    controller = StreamController<int>(
      onListen: () => timer = Timer.periodic(
        const Duration(milliseconds: 1),
        (_) => controller.isPaused ? null : controller.add(++emitted),
      ),
      onCancel: () {
        cancelled++;
        timer?.cancel();
      },
    );
    return controller.stream;
  }
}

final class _Refusal implements Exception {
  const _Refusal(this.code);

  final String code;
}

void _serve(SendPort home) => home.send(RemoteServer(_Counter()).port);

extension on Remote<_Counter> {
  Future<int> add(int step) => run((c) => c.value += step);

  Future<int> addLater(int step) => run((c) async => c.value += step);

  Future<bool> withPort(RawReceivePort port) =>
      run((_) => port.sendPort == port.sendPort);
}

void main() {
  late Isolate isolate;
  late Remote<_Counter> remote;

  setUp(() async {
    final port = ReceivePort();
    isolate = await Isolate.spawn(_serve, port.sendPort);
    remote = Remote(await port.first as SendPort);
  });

  tearDown(() {
    remote.close();
    isolate.kill(priority: Isolate.immediate);
  });

  test('runs code next to the object', () async {
    expect(await remote.add(3), 3);
    expect(await remote.addLater(3), 6);
  });

  test('a null result is a result', () async {
    expect(await remote.run<int?>((_) => null), isNull);
    await remote.run<void>((c) => c.value = 1);
  });

  test('errors keep their type', () async {
    await expectLater(
      remote.run((_) => throw const _Refusal('busy')),
      throwsA(isA<_Refusal>().having((e) => e.code, 'code', 'busy')),
    );
    await expectLater(
      remote.run((_) async => throw const _Refusal('late')),
      throwsA(isA<_Refusal>()),
    );
  });

  test('what cannot travel is reported instead of lost', () async {
    await expectLater(
      remote.run((c) => c.unsendable),
      throwsA(isA<RemoteError>()),
    );
    await expectLater(
      remote.run((c) => throw StateError('${c.unsendable.hashCode > 0}')),
      throwsA(anything),
    );
  });

  test('capturing something of this isolate fails at once', () async {
    final port = RawReceivePort();
    addTearDown(port.close);
    await expectLater(remote.withPort(port), throwsArgumentError);
    // And leaves nothing broken behind.
    expect(await remote.run((c) => c.value), 0);
  });

  test('streams arrive in order and stop when cancelled', () async {
    final seen = await remote.watch((c) => c.count()).take(5).toList();
    expect(seen, [1, 2, 3, 4, 5]);
    // Requests are handled in order, so the cancellation came first.
    expect(await remote.run((c) => c.cancelled), 1);
  });

  test('a paused stream does not pile up', () async {
    final subscription = remote.watch((c) => c.count()).listen(null);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    subscription.pause();
    final before = await remote.run((c) => c.emitted);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await remote.run((c) => c.emitted), lessThanOrEqualTo(before + 1));
    subscription.resume();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await remote.run((c) => c.emitted), greaterThan(before + 1));
    await subscription.cancel();
  });

  test('everything open ends when the isolate is gone', () async {
    final waiting = remote.run((_) => Completer<int>().future);
    final watching = remote.watch((c) => c.count()).drain<void>();
    final outcomes = Future.wait([
      expectLater(waiting, throwsA(isA<RemoteGone>())),
      expectLater(watching, throwsA(isA<RemoteGone>())),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    remote.close();
    await outcomes;
    await expectLater(remote.run((c) => c.value), throwsA(isA<RemoteGone>()));
  });
}
