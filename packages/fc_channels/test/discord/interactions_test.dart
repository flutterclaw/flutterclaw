import 'dart:async';
import 'dart:io';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_core/fc_core.dart';
// Outgoing files are MediaParts, which fc_runtime does not re-export.
// ignore: depend_on_referenced_packages
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'fake_discord.dart';
import 'support.dart';

void main() {
  late FakeDiscord discord;
  late RecordingLink link;
  late ChannelAdapter adapter;
  late FakeSocket socket;
  var number = 1;

  setUp(() async {
    discord = await startDiscord();
    link = RecordingLink();
    adapter = discord.channel.open(setupWith({'token': token}));
    number = 1;
    Running(adapter, link);
    socket = await discord.socket();
    await link.onConnected;
  });

  void dispatch(String type, JsonMap data) =>
      discord.dispatch(socket, type, ++number, data);

  Future<Recorded> callback(String id) async {
    final path = '/api/interactions/$id/tok-$id/callback';
    await until(() => discord.calls('POST', path).isNotEmpty);
    return discord.calls('POST', path).single;
  }

  JsonMap command(String id, {String name = 'model', String? argument}) => {
    'id': id,
    'token': 'tok-$id',
    'type': 2,
    'application_id': '2000',
    'channel_id': '43',
    'guild_id': '900',
    'channel': {'id': '43', 'type': 11, 'parent_id': '42', 'name': 'plans'},
    'member': {
      'nick': 'Countess',
      'user': {'id': '7', 'username': 'ada'},
    },
    'data': {
      'name': name,
      'options': [
        if (argument != null) {'name': 'arguments', 'value': argument},
      ],
    },
  };

  test('registers the commands once per change', () async {
    await until(
      () => discord.calls('PUT', '/api/applications/2000/commands').isNotEmpty,
    );
    await until(() => link.storage.containsKey('discord_commands'));
    final body = discord.calls('PUT', '/api/applications/2000/commands').single;
    expect(body.text, contains('"name":"model"'));
    expect(body.text, contains('"name":"arguments"'));

    socket.send({'op': 9, 'd': false});
    Running(discord.channel.open(setupWith({'token': token})), link);
    await discord.socket();
    await until(() => link.accounts.length == 2);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(
      discord.calls('PUT', '/api/applications/2000/commands'),
      hasLength(1),
    );
  });

  test('a command is deferred, then answered in its place', () async {
    dispatch('INTERACTION_CREATE', command('11', argument: 'sonnet 5'));

    final event = await link.event(0) as MessageReceived;

    expect((await callback('11')).json, {'type': 5});
    expect((await callback('11')).headers, isNot(contains('authorization')));
    expect(event.id, '11');
    expect(event.text, '/model sonnet 5');
    expect(event.isForUs, isTrue);
    expect(event.chat.id, '42');
    expect(event.chat.threadId, '43');
    expect(event.sender.name, 'Countess');

    final target = DeliveryTarget(
      channel: 'discord',
      chatId: '42',
      threadId: '43',
      replyTo: event.messageId,
    );
    final first = await adapter.send(
      OutgoingMessage(target: target, text: 'Done'),
      cancel: CancelToken(),
    );
    final second = await adapter.send(
      OutgoingMessage(target: target, text: 'And more'),
      cancel: CancelToken(),
    );

    expect(first, isA<SendSucceeded>());
    expect(second, isA<SendSucceeded>());
    final edits = discord.calls(
      'PATCH',
      '/api/webhooks/2000/tok-11/messages/@original',
    );
    expect(edits.single.json['content'], 'Done');
    final posted = discord.posts('43').single.json;
    expect(posted['content'], 'And more');
    expect(
      posted.containsKey('message_reference'),
      isFalse,
      reason: 'there is no message behind a command',
    );
  });

  test('a command can be answered with a file alone', () async {
    dispatch('INTERACTION_CREATE', command('15'));
    final event = await link.event(0) as MessageReceived;
    await callback('15');
    final directory = await Directory.systemTemp.createTemp('discord');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/a.txt';
    await File(path).writeAsString('alpha');

    final outcome = await adapter.send(
      OutgoingMessage(
        target: DeliveryTarget(
          channel: 'discord',
          chatId: '42',
          threadId: '43',
          replyTo: event.messageId,
        ),
        text: '',
        media: [
          MediaPart(
            mimeType: 'text/plain',
            blob: BlobRef(path: path, sha256: '', bytes: 5),
          ),
        ],
      ),
      cancel: CancelToken(),
    );

    expect(outcome, isA<SendSucceeded>());
    // Otherwise "thinking" would stay.
    final edit = discord
        .calls('PATCH', '/api/webhooks/2000/tok-15/messages/@original')
        .single;
    expect(edit.text, contains('alpha'));
    expect(discord.posts('43'), isEmpty);
  });

  test('a command whose token died is answered as the bot', () async {
    discord.rest = (request) => request.path.contains('/webhooks/')
        ? const Answer({'message': 'Unknown Webhook'}, status: 404)
        : null;
    dispatch('INTERACTION_CREATE', command('12', name: 'new'));
    await link.event(0);
    await callback('12');

    final outcome = await adapter.send(
      const OutgoingMessage(
        target: DeliveryTarget(
          channel: 'discord',
          chatId: '42',
          threadId: '43',
        ),
        text: 'Fresh',
      ),
      cancel: CancelToken(),
    );

    expect(outcome, isA<SendSucceeded>());
    expect(discord.posts('43').single.json['content'], 'Fresh');
  });

  test('a button is acknowledged and reported', () async {
    dispatch('INTERACTION_CREATE', {
      'id': '13',
      'token': 'tok-13',
      'type': 3,
      'channel_id': '42',
      'user': {'id': '7', 'username': 'ada'},
      'message': {'id': '600'},
      'data': {'custom_id': 'approve:1'},
    });

    final event = await link.event(0) as ButtonPressed;

    expect((await callback('13')).json, {'type': 6});
    expect(event.value, 'approve:1');
    expect(event.messageId, '600');
    expect(event.chat.kind, ChatKind.direct);
  });

  test('the answer to Discord does not wait for the core', () async {
    final gate = Completer<void>();
    link.onReceive = (_) => gate.future;

    dispatch('INTERACTION_CREATE', command('14'));

    await callback('14');
    gate.complete();
  });
}
