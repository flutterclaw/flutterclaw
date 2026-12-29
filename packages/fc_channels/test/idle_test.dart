import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_channels/src/whatsapp/whatsapp_channel.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import 'discord/fake_discord.dart';
import 'discord/support.dart';
import 'signal/fake_signal.dart';
import 'slack/fake_slack.dart';
import 'telegram/fake_telegram.dart' show FakeTelegram, adapterFor;
import 'whatsapp/support.dart' as whatsapp;

const _hour = Duration(hours: 1);

/// What wakes the phone while a channel is connected and nobody writes. Real
/// sockets to a service on this machine, in a time that passes when the test
/// says so. What is left is what the service demands.
void main() {
  late FakeTime time;
  late RecordingLink link;

  setUp(() {
    time = FakeTime();
    link = RecordingLink();
  });

  /// Runs the adapter that [open] makes, and lets the start come to its end.
  Future<void> connect(ChannelAdapter Function() open) async {
    time.run(() => Running(open(), link));
    await link.onConnected;
    await time.settle(const Duration(milliseconds: 20));
  }

  test('Slack: nothing', () async {
    final slack = await startSlack();
    await connect(
      () => slack.channel.open(
        setupWith({
          'bot_token': botToken,
          'app_token': appToken,
        }, clock: time.clock),
      ),
    );
    await time.elapse(const Duration(minutes: 5));
    time.forget();
    final requests = slack.requests.length;

    await time.elapse(_hour);
    expect(time.wakes, isEmpty);
    expect(time.running, isEmpty);
    expect(slack.requests, hasLength(requests));
    expect(slack.sockets.single.isClosed, isFalse);
  });

  test('Discord: the heartbeat, as often as the service says', () async {
    final discord = await startDiscord();
    // What Discord asks for.
    discord.heartbeatInterval = 41250;
    await connect(
      () =>
          discord.channel.open(setupWith({'token': token}, clock: time.clock)),
    );
    await time.elapse(const Duration(minutes: 5));
    time.forget();

    await time.elapse(_hour);
    expect(time.wakes, hasLength(inInclusiveRange(87, 88)));
    expect(
      time.wakes.map((wake) => wake.origin),
      everyElement(startsWith('discord/discord_connection.dart')),
    );
    expect(time.running, hasLength(1));
    expect(discord.sockets.single.isClosed, isFalse);
  });

  test('Telegram: a request every 50 seconds, the longest there is', () async {
    final telegram = await FakeTelegram.start();
    addTearDown(telegram.close);
    await connect(() => adapterFor(telegram, clock: time.clock));
    final before = telegram.of('getUpdates').length;

    for (var i = 0; i < 72; i++) {
      await time.elapse(const Duration(seconds: 50));
      telegram.endWait();
      await until(() => telegram.of('getUpdates').length > before + i);
    }
    expect(telegram.of('getUpdates'), hasLength(before + 72));
    expect(time.wakes, isEmpty);
  });

  test('WhatsApp: nothing but the pings of its connection', () async {
    // The account is a fake, so what is counted here is what the adapter adds.
    final client = FakeWhatsApp(account: FakeWhatsApp.sample);
    final channel = WhatsAppChannel(() async => client);
    await connect(
      () =>
          channel.open(whatsapp.setupOf({'mode': 'number'}, clock: time.clock)),
    );
    await time.run(() => client.receive('Hello', from: '34611111111'));
    await time.elapse(const Duration(minutes: 5));
    time.forget();

    await time.elapse(_hour);
    expect(time.wakes, isEmpty);
    expect(time.running, isEmpty);
    expect(client.connections, 1);
  });

  group('Signal', () {
    late FakeSignal signal;

    setUp(() async {
      signal = await FakeSignal.start();
      addTearDown(signal.close);
    });

    test('over a socket: nothing', () async {
      signal.mode = 'json-rpc';
      await connect(
        () => const SignalChannel().open(
          signalSetup(signal.url, clock: time.clock),
        ),
      );
      await time.elapse(const Duration(minutes: 5));
      time.forget();
      final requests = signal.requests.length;

      await time.elapse(_hour);
      expect(time.wakes, isEmpty);
      expect(time.running, isEmpty);
      expect(signal.requests, hasLength(requests));
    });

    test('with a server that has to be asked: every 30 seconds', () async {
      await connect(
        () => const SignalChannel().open(
          signalSetup(signal.url, clock: time.clock),
        ),
      );
      await until(() => signal.of('/v1/receive/').isNotEmpty);
      final before = signal.of('/v1/receive/').length;
      for (var i = 0; i < 120; i++) {
        await time.elapse(const Duration(seconds: 30));
        signal.endWait();
        await until(() => signal.of('/v1/receive/').length > before + i);
      }
      expect(signal.of('/v1/receive/'), hasLength(before + 120));
      expect(time.wakes, isEmpty);
    });
  });
}
