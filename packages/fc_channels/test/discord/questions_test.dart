import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/discord/discord_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'fake_discord.dart';
import 'support.dart';

void main() {
  late FakeDiscord discord;
  late ChannelAdapter adapter;

  setUp(() async {
    discord = await startDiscord();
    adapter = discord.channel.open(setupWith({'token': token}));
  });

  const target = DeliveryTarget(channel: 'discord', chatId: '42');

  test('asks with buttons and closes the question', () async {
    final id = await adapter.ask(target, 'Run it?', const [
      ChannelButton(label: 'Yes', value: 'a:1', style: ButtonStyle.positive),
      ChannelButton(label: 'No', value: 'a:0', style: ButtonStyle.destructive),
    ], cancel: CancelToken());
    await adapter.closeQuestion(
      target,
      id,
      'Run it? Yes.',
      cancel: CancelToken(),
    );

    final row =
        (discord.posts('42').single.json['components']! as List).single as Map;
    expect(row['type'], 1);
    expect(
      [for (final it in row['components'] as List) (it as Map)['custom_id']],
      ['a:1', 'a:0'],
    );
    expect(
      [for (final it in row['components'] as List) (it as Map)['style']],
      [3, 4],
    );
    final closed = discord.calls('PATCH', '/api/channels/42/messages/$id');
    expect(closed.single.json['components'], isEmpty);
    expect(closed.single.json['content'], 'Run it? Yes.');
  });

  test('closing a long question keeps the outcome', () async {
    final question = '${'word ' * 600}Run it?';
    final id = await adapter.ask(target, question, const [
      ChannelButton(label: 'Yes', value: 'y'),
    ], cancel: CancelToken());
    await adapter.closeQuestion(
      target,
      id,
      '$question\n\nAllowed',
      cancel: CancelToken(),
    );

    final closed = discord.calls('PATCH', '/api/channels/42/messages/$id');
    expect(closed.single.json['content'], endsWith('Run it?\n\nAllowed'));
  });

  group('verify', () {
    Future<ChannelAccount> verify() =>
        discord.channel.verify(setupWith({'token': token}), CancelToken());

    test('names the bot', () async {
      discord.rest = (request) => Answer(
        request.path.endsWith('applications/@me')
            ? {'id': '2000', 'flags': 1 << 19}
            : {'id': botId, 'username': 'claw'},
      );

      final account = await verify();

      expect((account.id, account.name), (botId, '@claw'));
    });

    test('points at the page to turn the intent on', () async {
      discord.rest = (_) => const Answer({'id': '2000', 'flags': 0});

      await expectLater(
        verify(),
        throwsA(
          problem(
            needsOwner: true,
            message: contains('/developers/applications/2000/bot'),
            fault: ChannelFault.messageContentIntent,
          ).having((it) => it.details, 'details', [endsWith('/2000/bot')]),
        ),
      );
    });

    test('tells a bad token from a bad network', () async {
      discord.rest = (_) => const Answer({'message': '401'}, status: 401);
      await expectLater(
        verify(),
        throwsA(problem(needsOwner: true, fault: ChannelFault.tokenRejected)),
      );

      await discord.server.close(force: true);
      await expectLater(
        verify(),
        throwsA(problem(needsOwner: false, fault: ChannelFault.unreachable)),
      );
    });

    test('asks for a token', () async {
      await expectLater(
        const DiscordChannel().verify(setupWith(const {}), CancelToken()),
        throwsA(problem(needsOwner: true, fault: ChannelFault.incomplete)),
      );
    });
  });
}
