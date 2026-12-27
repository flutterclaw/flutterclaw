import 'dart:async';
import 'dart:math';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/src/core/channel_memo.dart';
import 'package:fc_channels/src/core/supervisor.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/memory_storage.dart';
import 'support/quiet_listener.dart';
import 'support/virtual_time.dart';

const Duration _day = Duration(days: 1);
const ChannelProblem _down = ChannelProblem.passing('The service is down');

/// What a channel costs over a day, in connections and timers.
void main() {
  late VirtualTime time;
  late FakeChannel channel;
  late QuietListener listener;
  late Supervisor supervisor;
  late DeviceStatus status;
  final http = ServiceClient();
  tearDownAll(http.close);

  void change({
    bool isOnline = true,
    bool isForeground = false,
    bool isSaving = false,
    int battery = 80,
  }) {
    status = DeviceStatus(
      isOnline: isOnline,
      isForeground: isForeground,
      isLowPowerMode: isSaving,
      batteryPercent: battery,
    );
    supervisor.onStatus(status);
  }

  setUp(() async {
    time = VirtualTime();
    channel = FakeChannel();
    listener = QuietListener();
    status = const DeviceStatus(isForeground: false);
    supervisor = listener.supervisor = Supervisor(
      kind: channel,
      memo: ChannelMemo(MemoryStorage(), 'telegram'),
      status: () => status,
      longestRetry: () => retryLimit(status),
      listener: listener,
      clock: time,
      random: Random(1),
    );
  });
  tearDown(() => supervisor.stop());

  Future<void> start() => time.zone(
    () => supervisor.start(
      ChannelSetup(settings: const {}, secrets: const {}, http: http),
    ),
  );

  test('connected: nothing at all', () async {
    await start();
    await channel.connected;
    for (var hour = 0; hour < 24; hour++) {
      await time.pass(const Duration(hours: 1));
      expect(time.timers, 0);
      change(battery: 80 - hour);
    }
    expect(channel.connections, 1);
  });

  test('offline: nothing at all, then one connection at once', () async {
    status = const DeviceStatus(isOnline: false, isForeground: false);
    await start();
    for (var hour = 0; hour < 24; hour++) {
      await time.pass(const Duration(hours: 1));
      change(isOnline: false, isForeground: hour.isOdd);
      expect(time.timers, 0);
    }
    expect(channel.connections, 0);
    change();
    await time.pass(Duration.zero);
    expect(channel.connections, 1);
    expect(supervisor.canSend, isTrue);
  });

  test('a service that is down: a few attempts per hour', () async {
    channel.connectProblem = _down;
    await start();
    for (var minute = 0; minute < _day.inMinutes; minute++) {
      await time.pass(const Duration(minutes: 1));
      // News about the battery change nothing.
      change(battery: minute % 100);
      expect(time.timers, lessThanOrEqualTo(1));
    }
    // Half of the longest wait of five minutes, on average.
    expect(channel.connections, inInclusiveRange(400, 750));

    final before = channel.connections;
    change(isSaving: true);
    await time.pass(_day);
    expect(channel.connections - before, lessThan(250));
  });

  test('a connection that breaks soon does not count as a success', () async {
    listener.connected = () =>
        Timer(const Duration(seconds: 5), () => channel.fail(_down));
    await start();
    await time.pass(_day);
    expect(channel.connections, inInclusiveRange(300, 750));
  });

  test(
    'opening the app connects at once, but not before the service allows',
    () async {
      channel.connectProblem = _down;
      await start();
      await time.pass(const Duration(hours: 6));
      channel.connectProblem = null;
      change(isForeground: true);
      await time.pass(Duration.zero);
      expect(supervisor.phase, ConnectionPhase.connected);

      channel
        ..connectProblem = const ChannelProblem.passing(
          'Slow down',
          retryAfter: Duration(hours: 1),
        )
        ..fail(_down);
      await time.pass(const Duration(minutes: 1));
      final before = channel.connections;
      channel.connectProblem = null;
      for (var i = 0; i < 5; i++) {
        change(isOnline: false);
        await time.pass(const Duration(minutes: 5));
        change();
        change(isForeground: true);
        await supervisor.suspend();
        await time.zone(supervisor.resume);
        await time.pass(const Duration(minutes: 5));
      }
      expect(channel.connections, before);
      await time.pass(const Duration(minutes: 15));
      expect(channel.connections, before + 1);
    },
  );

  test('a sleeping app: only what it fetches', () async {
    await start();
    await channel.connected;
    await supervisor.suspend();
    for (var hour = 0; hour < 24; hour++) {
      change(isOnline: hour.isEven, isForeground: false);
      await time.pass(const Duration(hours: 1));
      expect(time.timers, 0);
    }
    expect(channel.connections, 1);
  });
}
