import 'dart:async';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/discord/discord_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import 'fake_discord.dart';
import 'support.dart';

void main() {
  late FakeDiscord discord;
  late RecordingLink link;
  late ChannelAdapter adapter;

  setUp(() async {
    discord = await startDiscord();
    link = RecordingLink();
    adapter = discord.channel.open(setupWith({'token': token}));
  });

  /// Runs the adapter until it is ready.
  Future<(Running, FakeSocket)> connect() async {
    final count = link.accounts.length;
    final running = Running(adapter, link);
    final socket = await discord.socket();
    await until(() => link.accounts.length > count, reason: 'READY');
    return (running, socket);
  }

  JsonMap? sent(FakeSocket socket, int op) =>
      socket.received.where((it) => it['op'] == op).firstOrNull;

  test('a session that never begins is given up', () async {
    discord.isWelcoming = false;
    adapter = DiscordChannel(
      apiUrl: '${discord.http}/api',
      identifySpacing: Duration.zero,
      stepTimeout: const Duration(milliseconds: 100),
    ).open(setupWith({'token': token}));

    await expectLater(
      adapter.run(link, CancelToken()).timeout(const Duration(seconds: 5)),
      throwsA(problem(needsOwner: false, message: contains('start'))),
    );
    expect(link.accounts, isEmpty);
  });

  test('stops identifying after a handful of failures', () async {
    discord.isWelcoming = false;
    Future<void> failOnce(ChannelAdapter it) async {
      final running = Running(it, link);
      final socket = await discord.socket();
      await socket.where((frame) => frame['op'] == 2);
      socket.send({'op': 9, 'd': false});
      await expectLater(running.done, throwsA(isA<ChannelProblem>()));
    }

    for (var attempt = 0; attempt < 5; attempt++) {
      await failOnce(adapter);
    }

    // Also after the app restarted: the history is remembered.
    final fresh = discord.channel.open(setupWith({'token': token}));
    for (final it in [adapter, fresh]) {
      await expectLater(
        it.run(link, CancelToken()),
        throwsA(
          isA<ChannelProblem>().having(
            (problem) => problem.retryAfter!.inMinutes,
            'minutes',
            inInclusiveRange(58, 60),
          ),
        ),
      );
    }
    expect(discord.sockets, hasLength(5));
  });

  test('sessions that worked do not count against identifying', () async {
    // Eight restarts of the app, each with a session that was stopped on
    // purpose.
    for (var attempt = 0; attempt < 8; attempt++) {
      final (running, socket) = await connect();
      expect(sent(socket, 2), isNotNull, reason: 'attempt $attempt');
      await running.stop();
      adapter = discord.channel.open(setupWith({'token': token}));
    }
  });

  test('respects the session start limit of the bot', () async {
    discord.remainingSessions = 3;

    await expectLater(
      adapter.run(link, CancelToken()),
      throwsA(
        isA<ChannelProblem>().having(
          (it) => it.retryAfter,
          'retryAfter',
          const Duration(minutes: 1),
        ),
      ),
    );
    expect(discord.sockets, isEmpty);
  });

  test('a bad token is found before any connection', () async {
    discord.rest = (_) => const Answer({'message': '401'}, status: 401);

    await expectLater(
      adapter.run(link, CancelToken()),
      throwsA(problem(needsOwner: true)),
    );
  });

  test('no network is a passing problem', () async {
    await discord.server.close(force: true);

    await expectLater(
      adapter.run(link, CancelToken()),
      throwsA(problem(needsOwner: false)),
    );
  });

  test('cancelling while Discord does not answer is prompt', () async {
    discord.isWelcoming = false;
    final running = Running(adapter, link);
    final socket = await discord.socket();
    await socket.where((it) => it['op'] == 2);
    final watch = Stopwatch()..start();

    running.cancel.cancel();
    await running.done;

    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
