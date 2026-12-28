import 'dart:async';
import 'dart:math';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

/// A phone with a runtime, one fake channel and the hub between them.
final class Bench {
  Bench._(this.phone, this.channel, this.http, this._clock, this._wrap);

  /// Opens a bench whose channel is connected, unless [isConnected] is false.
  /// [rules] are settings of the channel; `ana` may write and `me` is the owner.
  /// [wrap] puts something between the hub and the runtime.
  static Future<Bench> open({
    FakeChannel? channel,
    JsonMap rules = const {},
    bool isConnected = true,
    FakeHost? host,
    TestRuntime? phone,
    Clock clock = const SystemClock(),
    ClawRuntime Function(ClawRuntime runtime)? wrap,
  }) async {
    phone ??= await TestRuntime.open(
      tearDown: addTearDown,
      host: host,
      clock: clock,
    );
    final bench = Bench._(
      phone,
      channel ?? FakeChannel(),
      ServiceClient(),
      clock,
      wrap,
    );
    addTearDown(bench.http.close);
    addTearDown(() => bench.hub.close());
    bench._attach();
    await bench.hub.start();
    if (isConnected) {
      await bench.hub.configure(
        bench.channel.id,
        settings: {
          'allow_from': ['ana', 'ben'],
          'owners': ['me'],
          ...rules,
        },
        secrets: {'token': 'good'},
      );
      await bench.channel.connected;
      await bench.until(() => bench.hub.canSend(bench.channel.id));
    }
    return bench;
  }

  final TestRuntime phone;
  final FakeChannel channel;
  final ServiceClient http;
  final Clock _clock;
  final ClawRuntime Function(ClawRuntime runtime)? _wrap;
  late LocalChannelHub hub;

  void _attach() {
    hub = LocalChannelHub(
      _wrap?.call(phone.runtime) ?? phone.runtime,
      kinds: [channel],
      http: http,
      clock: _clock,
      random: HastyRandom(),
      partsWindow: const Duration(milliseconds: 5),
      patience: const Duration(milliseconds: 50),
      visit: const Duration(milliseconds: 500),
    );
    phone.runtime.attachChannels(hub);
  }

  /// The process dies now, and starts again.
  Future<void> crash() async {
    final old = hub;
    channel.cutOff();
    await phone.crash();
    await old.close();
    _attach();
    await hub.start();
    await until(() => hub.canSend(channel.id));
  }

  ChannelView get view => hub.channels.single;

  List<String> get texts => [for (final message in channel.sent) message.text];

  /// Waits until [count] messages went out.
  Future<void> sent(int count) => until(() => channel.sent.length >= count);

  /// Patient, because the machine that runs the tests can be very busy.
  Future<void> until(bool Function() condition) =>
      phone.until(condition, limit: const Duration(seconds: 25));

  JsonMap get settings => hub.settingsOf(channel.id);
}

/// Keeps random waiting times short.
final class HastyRandom implements Random {
  final Random _random = Random(1);

  @override
  double nextDouble() => _random.nextDouble() / 100;

  @override
  int nextInt(int max) => _random.nextInt(max);

  @override
  bool nextBool() => _random.nextBool();
}

/// The real time, moved by [offset]. Timers do not notice, as after a sleep of
/// the phone.
final class ShiftedClock implements Clock {
  static const Clock _real = SystemClock();
  Duration offset = Duration.zero;

  @override
  DateTime now() => _real.now().add(offset);

  @override
  Duration elapsed() => _real.elapsed() + offset;
}
