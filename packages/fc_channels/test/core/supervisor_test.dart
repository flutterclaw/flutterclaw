import 'dart:async';
import 'dart:math';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/channel_memo.dart';
import 'package:fc_channels/src/core/reconnect_policy.dart';
import 'package:fc_channels/src/core/supervisor.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/bench.dart' show HastyRandom;
import 'support/memory_storage.dart';
import 'support/quiet_listener.dart';
import 'support/timers.dart';

void main() {
  late FakeChannel channel;
  late QuietListener listener;
  late Supervisor supervisor;
  late DeviceStatus status;
  final http = ServiceClient();
  tearDownAll(http.close);

  setUp(() {
    channel = FakeChannel();
    listener = QuietListener();
    status = const DeviceStatus();
    supervisor = listener.supervisor = Supervisor(
      kind: channel,
      memo: ChannelMemo(MemoryStorage(), 'telegram'),
      status: () => status,
      longestRetry: () => retryLimit(status),
      listener: listener,
      clock: const SystemClock(),
      random: HastyRandom(),
      patience: const Duration(milliseconds: 30),
    );
  });
  tearDown(() => supervisor.stop());

  Future<void> start() => supervisor.start(
    ChannelSetup(settings: const {}, secrets: const {}, http: http),
  );
  Future<void> until(bool Function() condition) async {
    final watch = Stopwatch()..start();
    while (!condition()) {
      if (watch.elapsed > const Duration(seconds: 5)) fail('It never happened');
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  void change({bool isOnline = true, bool isForeground = true}) {
    status = DeviceStatus(isOnline: isOnline, isForeground: isForeground);
    supervisor.onStatus(status);
  }

  test('connects again after a failure', () async {
    await start();
    await channel.connected;
    channel.fail(const ChannelProblem.passing('lost'));
    await until(() => channel.connections == 2);
    await channel.connected;
    expect(channel.opened, hasLength(1), reason: 'the adapter goes on');
    expect(listener.phases, [
      ConnectionPhase.connecting,
      ConnectionPhase.connected,
      ConnectionPhase.reconnecting,
      ConnectionPhase.connected,
    ]);
  });

  test('stops for good when only the owner can help', () async {
    final timers = await countTimers((timers) async {
      channel.connectProblem = const ChannelProblem.needsOwner(
        'Bad token.',
        fault: ChannelFault.tokenRejected,
      );
      await start();
      await until(() => supervisor.phase == ConnectionPhase.needsOwner);
      expect(supervisor.problem?.message, 'Bad token.');
      change(isOnline: false);
      change();
      change(isForeground: false);
      await supervisor.suspend();
      await supervisor.resume();
      await pumpEventQueue();
      return timers.active;
    });
    expect(channel.connections, 1);
    expect(timers, 0);
    channel.connectProblem = null;
    await start();
    await channel.connected;
    expect(supervisor.problem, isNull);
  });

  test('waits offline without a timer, and connects when it is back', () async {
    status = const DeviceStatus(isOnline: false);
    await countTimers((timers) async {
      await start();
      await pumpEventQueue();
      expect(channel.connections, 0);
      expect(timers.active, 0);
      change();
      await channel.connected;
      change(isOnline: false);
      await until(() => !channel.isRunning);
      await pumpEventQueue();
      expect(timers.active, 0);
      expect(channel.connections, 1);
      expect(supervisor.canSend, isFalse);
    });
    change();
    await channel.connected;
  });

  test('going offline ends a wait for the next attempt', () async {
    channel.connectProblem = const ChannelProblem.passing(
      'busy',
      retryAfter: Duration(hours: 1),
    );
    await countTimers((timers) async {
      await start();
      await until(() => channel.connections == 1 && timers.active == 1);
      change(isOnline: false);
      await pumpEventQueue();
      expect(timers.active, 0);
      // What the service asked for holds, whatever the network does.
      change();
      await pumpEventQueue();
      expect(channel.connections, 1);
      expect(timers.active, 1);
      await supervisor.stop();
      expect(timers.active, 0);
    });
  });

  test('a wait that ended while the phone slept ends when it wakes', () async {
    final clock = ManualClock();
    listener = QuietListener();
    supervisor = listener.supervisor = Supervisor(
      kind: channel,
      memo: ChannelMemo(MemoryStorage(), 'telegram'),
      status: () => status,
      longestRetry: () => retryLimit(status),
      listener: listener,
      clock: clock,
      random: HastyRandom(),
    );
    channel.connectProblem = const ChannelProblem.passing(
      'Busy',
      retryAfter: Duration(minutes: 10),
    );
    await start();
    await until(() => supervisor.phase == ConnectionPhase.reconnecting);
    channel.connectProblem = null;
    await supervisor.check();
    expect(channel.connections, 1);

    // No timer noticed it.
    clock.advance(const Duration(minutes: 11));
    await supervisor.check().timeout(const Duration(seconds: 5));

    expect(supervisor.phase, ConnectionPhase.connected);
  });

  test('news about the battery do not cut a wait short', () async {
    listener = QuietListener();
    supervisor = _slowSupervisor(channel, listener, () => status);
    listener.supervisor = supervisor;
    channel.connectProblem = const ChannelProblem.passing('down');
    await start();
    await until(() => channel.connections == 1);
    for (var i = 0; i < 20; i++) {
      change();
      await pumpEventQueue(times: 2);
    }
    expect(channel.connections, 1);
    change(isForeground: false);
    change();
    await until(() => channel.connections == 2);
  });

  test('settings that change quickly leave one connection', () async {
    final starts = [start(), start(), supervisor.stop(), start()];
    await Future.wait(starts);
    await channel.connected;
    await pumpEventQueue();
    expect(channel.isRunning, isTrue);
    await supervisor.stop();
    expect(channel.isRunning, isFalse);
    expect(supervisor.phase, ConnectionPhase.off);
  });

  test('stopping waits for the adapter, but not for ever', () async {
    await start();
    await channel.connected;
    final gate = Completer<void>();
    channel.onStop = () => gate.future;
    final watch = Stopwatch()..start();
    await supervisor.stop();
    expect(watch.elapsedMilliseconds, inInclusiveRange(25, 10000));
    expect(listener.endings, 1);
    gate.complete();
  });

  test('an old connection that ends late leaves the new one alone', () async {
    await start();
    await channel.connected;
    final gate = Completer<void>();
    channel.onStop = () => gate.future;
    await supervisor.stop();
    channel.onStop = null;
    await start();
    await channel.connected;
    gate.complete();
    await pumpEventQueue();
    change(isOnline: false);
    await until(() => !channel.isRunning);
    expect(supervisor.canSend, isFalse);
  });

  test('an old connection cannot store anything any more', () async {
    await start();
    await channel.connected;
    final link = channel.link..remember('offset', '7');
    await supervisor.stop();
    link.remember('offset', '8');
    expect(link.recall('offset'), '7');
    await expectLater(
      link.receive(channel.message('late')),
      throwsA(isA<CancelledException>()),
    );
  });

  test('stopping lets a message on its way arrive', () async {
    await start();
    await channel.connected;
    final gate = Completer<String>();
    final work = supervisor.request((_, _) => gate.future);
    final stopping = supervisor.stop();
    await pumpEventQueue();
    gate.complete('sent');
    expect(await work, 'sent');
    await stopping;
  });

  test('stopping cancels a request that takes too long', () async {
    await start();
    await channel.connected;
    final work = supervisor.request(
      (_, cancel) => cancel.race(Completer<void>().future),
    );
    final result = expectLater(work, throwsA(isA<CancelledException>()));
    await supervisor.suspend();
    await result;
    await expectLater(
      supervisor.request((_, _) async {}),
      throwsA(isA<ChannelProblem>()),
    );
  });

  test('a sync opens the way out until the app sleeps again', () async {
    await start();
    await channel.connected;
    await supervisor.suspend();
    expect(supervisor.canSend, isFalse);
    final received = <String>[];
    listener.receive = (event, _) async => received.add(event.id);
    channel.waiting.add(channel.message('hi', id: 'x'));
    await supervisor.sync(CancelToken());
    expect(received, ['x']);
    expect(supervisor.canSend, isTrue);
    expect(channel.isRunning, isFalse);
    await supervisor.suspend();
    expect(supervisor.canSend, isFalse);
  });

  test('a sync ends with its budget', () async {
    await start();
    await channel.connected;
    await supervisor.suspend();
    channel.onSync = (_, _) => Completer<void>().future;
    final cancel = CancelToken();
    final sync = supervisor.sync(cancel);
    cancel.cancel();
    await sync;
    expect(supervisor.canSend, isFalse);
  });

  test('another limit counts at once, and changes nothing else', () {
    final policy = ReconnectPolicy(random: _Highest());
    const night = Duration(minutes: 5);
    const day = Duration(seconds: 15);
    for (var i = 0; i < 20; i++) {
      expect(policy.next(night), lessThanOrEqualTo(night));
    }
    expect(policy.next(day), lessThanOrEqualTo(day));
    expect(policy.next(night), greaterThan(const Duration(minutes: 4)));
  });

  test('only a connection that lasted starts the series over', () {
    final policy = ReconnectPolicy(random: _Highest());
    const limit = Duration(minutes: 5);
    final first = policy.next(limit);
    final second = policy.next(limit);
    expect(second, greaterThan(first));
    policy.connectionClosed(const Duration(seconds: 59));
    expect(policy.next(limit), greaterThan(second));
    policy.connectionClosed(const Duration(seconds: 60));
    expect(policy.next(limit), first);
  });
}

Supervisor _slowSupervisor(
  FakeChannel channel,
  QuietListener listener,
  DeviceStatus Function() status,
) => Supervisor(
  kind: channel,
  memo: ChannelMemo(MemoryStorage(), 'telegram'),
  status: status,
  longestRetry: () => retryLimit(status()),
  listener: listener,
  clock: const SystemClock(),
  random: _Highest(),
);

final class _Highest implements Random {
  @override
  double nextDouble() => 0.999;
  @override
  int nextInt(int max) => max - 1;
  @override
  bool nextBool() => true;
}
