import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'fake_discord.dart';
import 'support.dart';

/// Connects [phone] to the fake Discord. 7 is the owner, and C1 is an added
/// channel.
Future<LocalChannelHub> connect(TestRuntime phone, FakeDiscord discord) async {
  final http = ServiceClient();
  final hub = LocalChannelHub(
    phone.runtime,
    kinds: [discord.channel],
    http: http,
    partsWindow: const Duration(milliseconds: 5),
  );
  addTearDown(http.close);
  addTearDown(hub.close);
  phone.runtime.attachChannels(hub);
  await hub.start();
  await hub.configure(
    'discord',
    settings: {
      'owners': ['7'],
      'groups': {
        'C1': {'enabled': true},
      },
    },
    secrets: {'token': token},
  );
  await phone.until(() => hub.canSend('discord'));
  return hub;
}

/// [rest] answers what the test is about.
Future<FakeDiscord> discordThat([
  Answer? Function(Recorded request)? rest,
]) async {
  final discord = await startDiscord();
  discord.rest = (request) => request.path.endsWith('/applications/@me')
      ? const Answer({'id': '2000', 'flags': 1 << 18})
      : request.path.endsWith('/users/@me')
      ? const Answer({'id': botId, 'username': 'claw'})
      : rest?.call(request);
  return discord;
}

JsonMap written(
  String text, {
  String id = '501',
  String channel = '42',
  String? guild,
  JsonMap? referenced,
}) => discordMessage(
  id: id,
  channelId: channel,
  guildId: guild,
  authorId: '7',
  content: text,
  mentions: [
    if (text.contains('<@1000>')) const {'id': '1000', 'username': 'claw'},
  ],
  referenced: referenced,
  more: {'timestamp': DateTime.now().toUtc().toIso8601String()},
);

String asked(TestRuntime phone) => phone.model.requests.last.messages.last.parts
    .whereType<TextPart>()
    .map((part) => part.text)
    .join('\n');
