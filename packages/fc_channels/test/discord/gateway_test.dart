import 'dart:async';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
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

  test('identifies with the smallest intents and reports the bot', () async {
    final (_, socket) = await connect();

    final identify = sent(socket, 2)!.object('d')!;
    expect(identify['token'], token);
    // GUILDS, GUILD_MESSAGES, DIRECT_MESSAGES and MESSAGE_CONTENT.
    expect(identify['intents'], 1 + 512 + 4096 + 32768);
    expect(socket.uri.queryParameters, {'v': '10', 'encoding': 'json'});
    expect(link.accounts.single.id, botId);
    expect(link.accounts.single.name, '@claw');
    expect(discord.requests.first.headers['authorization'], 'Bot $token');
    expect(
      discord.requests.first.headers['user-agent'],
      startsWith('DiscordBot ('),
    );
  });

  test('cancelling completes, closes and keeps the session', () async {
    final (running, socket) = await connect();

    running.cancel.cancel();
    await running.done.timeout(const Duration(seconds: 5));

    expect(await socket.closed, 4000, reason: '1000 would end the session');
    final (_, second) = await connect();
    expect(sent(second, 6), isNotNull);
    expect(sent(second, 2), isNull);
  });

  test('sends heartbeats with the last sequence number', () async {
    // Long enough for an acknowledgement on a busy machine.
    discord.heartbeatInterval = 200;
    final (_, socket) = await connect();

    final beat = await socket.where((it) => it['op'] == 1 && it['d'] == 1);

    expect(beat['d'], 1);
    await until(() => socket.received.where((it) => it['op'] == 1).length >= 3);
  });

  test('a heartbeat that is not acknowledged ends the connection', () async {
    discord
      ..heartbeatInterval = 20
      ..acknowledgesHeartbeats = false;
    final running = Running(adapter, link);
    final socket = await discord.socket();

    await expectLater(running.done, throwsA(problem(needsOwner: false)));
    expect(await socket.closed, isNot(anyOf(1000, 1001)));
  });

  test('a heartbeat the phone slept through is sent when it wakes', () async {
    discord.heartbeatInterval = 60000;
    final clock = ManualClock();
    adapter = discord.channel.open(setupWith({'token': token}, clock: clock));
    final (running, socket) = await connect();
    final checks = adapter as ChecksConnection;
    await checks.checkConnection();
    expect(sent(socket, 1), isNull);

    // The first one is due somewhere in the first minute.
    clock.advance(const Duration(minutes: 1));
    await checks.checkConnection();

    await socket.where((it) => it['op'] == 1);
    await running.stop();
  });

  test('a connection that slept too long is resumed at once', () async {
    final clock = ManualClock();
    adapter = discord.channel.open(setupWith({'token': token}, clock: clock));
    final (running, _) = await connect();

    // No timer noticed any of it.
    clock.advance(const Duration(minutes: 12));
    await (adapter as ChecksConnection).checkConnection();

    await expectLater(
      running.done.timeout(const Duration(seconds: 5)),
      throwsA(problem(needsOwner: false)),
    );
    final (_, second) = await connect();
    expect(sent(second, 6), isNotNull);
  });

  test('op 1 is answered at once', () async {
    final (_, socket) = await connect();
    final before = socket.received.where((it) => it['op'] == 1).length;

    socket.send({'op': 1});

    await until(
      () => socket.received.where((it) => it['op'] == 1).length > before,
      reason: 'the requested heartbeat',
    );
  });

  test('op 7 ends the run and the next one resumes', () async {
    final (running, socket) = await connect();
    discord.dispatch(socket, 'MESSAGE_CREATE', 2, discordMessage());
    await link.event(0);

    socket.send({'op': 7});

    await expectLater(
      running.done,
      throwsA(
        problem(needsOwner: false)
            .having((it) => it.retryAfter, 'retryAfter', Duration.zero),
      ),
    );
    final (_, second) = await connect();
    final resume = sent(second, 6)!.object('d')!;
    expect(second.uri.path, '/resume');
    expect(resume['session_id'], 'session-1');
    expect(resume['seq'], 2);
    expect(discord.calls('GET', '/api/gateway/bot'), hasLength(1));
  });

  test('a dropped connection is resumed, not identified again', () async {
    final (running, socket) = await connect();

    await socket.close(1001);

    await expectLater(running.done, throwsA(problem(needsOwner: false)));
    final (_, second) = await connect();
    expect(sent(second, 6), isNotNull);
    expect(sent(second, 2), isNull);
  });

  test('op 9 with false forgets the session and identifies anew', () async {
    final (running, socket) = await connect();

    socket.send({'op': 9, 'd': false});

    await expectLater(
      running.done,
      throwsA(
        isA<ChannelProblem>().having(
          (it) => it.retryAfter!.inMilliseconds,
          'retryAfter',
          inInclusiveRange(1000, 5000),
        ),
      ),
    );
    final (_, second) = await connect();
    expect(sent(second, 2), isNotNull);
    expect(sent(second, 6), isNull);
  });

  test('op 9 with true keeps the session and resumes', () async {
    final (running, socket) = await connect();

    socket.send({'op': 9, 'd': true});

    await expectLater(running.done, throwsA(problem(needsOwner: false)));
    final (_, second) = await connect();
    expect(sent(second, 6), isNotNull);
    expect(sent(second, 2), isNull);
  });

  test('resuming that leads nowhere gives way to a new session', () async {
    final (running, socket) = await connect();
    discord.isWelcoming = false;
    await socket.close(4000);
    await expectLater(running.done, throwsA(isA<ChannelProblem>()));

    for (var attempt = 0; attempt < 3; attempt++) {
      final again = Running(adapter, link);
      final next = await discord.socket();
      await next.where((it) => it['op'] == 6);
      await next.close(4000);
      await expectLater(again.done, throwsA(isA<ChannelProblem>()));
    }

    discord.isWelcoming = true;
    final (_, last) = await connect();
    expect(sent(last, 2), isNotNull);
  });

  test('a long time without network does not give up the session', () async {
    discord.resumePath = null;
    final (running, socket) = await connect();
    await socket.close(1001);
    await expectLater(running.done, throwsA(isA<ChannelProblem>()));

    // The address for resuming does not answer, and then nothing does.
    discord.rest = (_) => const Answer.drop();
    for (var attempt = 0; attempt < 6; attempt++) {
      await expectLater(
        adapter.run(link, CancelToken()),
        throwsA(problem(needsOwner: false)),
      );
    }

    discord.rest = null;
    final (_, second) = await connect();
    expect(second.uri.path, '/gateway');
    expect(sent(second, 6)!.object('d')!['session_id'], 'session-1');
    expect(sent(second, 2), isNull);
  });

  for (final (code, text, fault) in [
    (4004, 'Reset Token', ChannelFault.tokenRejected),
    (
      4014,
      'https://discord.com/developers/applications/2000/bot',
      ChannelFault.messageContentIntent,
    ),
    (4013, 'Update the app', ChannelFault.appOutdated),
    (4011, 'servers', ChannelFault.tooManyServers),
  ]) {
    test('close code $code needs the owner', () async {
      final (running, socket) = await connect();

      await socket.close(code);

      await expectLater(
        running.done,
        throwsA(
          problem(needsOwner: true, message: contains(text), fault: fault),
        ),
      );
    });
  }

  test('4014 before READY still names the page to fix it', () async {
    discord.isWelcoming = false;
    final running = Running(adapter, link);
    final socket = await discord.socket();
    await socket.where((it) => it['op'] == 2);

    await socket.close(4014);

    await expectLater(
      running.done,
      throwsA(
        problem(needsOwner: true, message: contains('Message Content Intent')),
      ),
    );
  });

  test('an event that was not stored ends the run and comes again', () async {
    final (running, socket) = await connect();
    link.onReceive = (event) => event.id == '501'
        ? Future.error(StateError('disk full'))
        : Future.value();

    discord
      ..dispatch(socket, 'MESSAGE_CREATE', 2, discordMessage(id: '500'))
      ..dispatch(socket, 'MESSAGE_CREATE', 3, discordMessage(id: '501'))
      ..dispatch(socket, 'MESSAGE_CREATE', 4, discordMessage(id: '502'));

    await expectLater(running.done, throwsStateError);
    link.onReceive = null;
    final (_, second) = await connect();
    // Everything after the last complete event is asked for again.
    expect(sent(second, 6)!.object('d')!['seq'], 2);
  });

  test('a thread that cannot be looked up is asked for again', () async {
    final (running, socket) = await connect();
    discord.rest = (request) => request.path == '/api/channels/43'
        ? const Answer({'message': 'busy'}, status: 503)
        : null;

    discord.dispatch(
      socket,
      'MESSAGE_CREATE',
      2,
      discordMessage(channelId: '43', guildId: '900'),
    );

    // Taken for a channel it would be another conversation.
    await expectLater(running.done, throwsA(problem(needsOwner: false)));
    expect(link.events, isEmpty);
    discord.rest = (request) => request.path == '/api/channels/43'
        ? const Answer({'type': 11, 'parent_id': '42', 'name': 'plans'})
        : null;
    final (_, second) = await connect();
    expect(sent(second, 6)!.object('d')!['seq'], 1);
    discord.dispatch(
      second,
      'MESSAGE_CREATE',
      2,
      discordMessage(channelId: '43', guildId: '900'),
    );
    final chat = (await link.event(0) as MessageReceived).chat;
    expect((chat.id, chat.threadId), ('42', '43'));
  });

  test('hands events over without waiting for the one before', () async {
    final (_, socket) = await connect();
    final gate = Completer<void>();
    link.onReceive = (_) => gate.future;

    discord
      ..dispatch(socket, 'MESSAGE_CREATE', 2, discordMessage(id: '1'))
      ..dispatch(socket, 'MESSAGE_CREATE', 3, discordMessage(id: '2'));

    await link.event(1);
    expect(link.events.map((it) => it.id), ['1', '2']);
    gate.complete();
  });

  test('keeps the token out of logs and problems', () async {
    final lines = <String>[];
    Logger.root.level = Level.ALL;
    final logs = Logger.root.onRecord.listen(
      (record) => lines.add('${record.message} ${record.error}'),
    );
    addTearDown(logs.cancel);
    discord.rest = (request) => request.method == 'PUT'
        ? const Answer({'message': 'no'}, status: 500)
        : null;
    final (running, socket) = await connect();

    await socket.close(4004);

    final error = await running.done.then<Object?>(
      (_) => null,
      onError: (Object error) => error,
    );
    await adapter.showTyping(
      const DeliveryTarget(channel: 'discord', chatId: '42'),
      cancel: CancelToken(),
    );
    expect('$error ${lines.join(' ')}', isNot(contains('secret')));
  });
}
