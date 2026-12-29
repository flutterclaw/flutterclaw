import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/slack/slack_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';

void main() {
  late FakeSlack slack;
  late ChannelAdapter adapter;

  setUp(() async {
    slack = await startSlack();
    adapter = slack.channel.open(
      setupWith({'bot_token': botToken, 'app_token': appToken}),
    );
  });

  const target = DeliveryTarget(channel: 'slack', chatId: 'C1');

  test('asks with buttons and closes the question', () async {
    final id = await adapter.ask(target, 'Run it?', const [
      ChannelButton(label: 'Yes', value: 'a:1', style: ButtonStyle.positive),
      ChannelButton(label: 'No', value: 'a:0', style: ButtonStyle.destructive),
      ChannelButton(label: 'Later', value: 'a:2'),
    ], cancel: CancelToken());
    await adapter.closeQuestion(
      target,
      id,
      'Run it? Yes.',
      cancel: CancelToken(),
    );

    final form = slack.api('chat.postMessage').single.form;
    expect(form['text'], 'Run it?');
    expect(
      form['blocks'],
      '[{"type":"markdown","text":"Run it?"},{"type":"actions","elements":['
      '{"type":"button","action_id":"fc_0","text":{"type":"plain_text",'
      '"text":"Yes"},"value":"a:1","style":"primary"},'
      '{"type":"button","action_id":"fc_1","text":{"type":"plain_text",'
      '"text":"No"},"value":"a:0","style":"danger"},'
      '{"type":"button","action_id":"fc_2","text":{"type":"plain_text",'
      '"text":"Later"},"value":"a:2"}]}]',
    );
    final closed = slack.api('chat.update').single.form;
    expect(closed['ts'], id);
    expect(closed['blocks'], '[{"type":"markdown","text":"Run it? Yes."}]');
  });

  test('closing a long question keeps the outcome', () async {
    await adapter.closeQuestion(
      target,
      '9.0',
      '${'word ' * 4000}\n\nApproved.',
      cancel: CancelToken(),
    );

    final form = slack.api('chat.update').single.form;
    expect(form['blocks'], contains('Approved.'));
  });

  group('verify', () {
    Future<ChannelAccount> verify([Map<String, String>? secrets]) =>
        slack.channel.verify(
          setupWith(secrets ?? {'bot_token': botToken, 'app_token': appToken}),
          CancelToken(),
        );

    Answer granted(String scopes) => Answer(
      {'ok': true, 'user_id': 'UBOT', 'user': 'claw'},
      headers: {'x-oauth-scopes': scopes},
    );

    test('checks both tokens and the scopes', () async {
      slack.rest = (request) => request.path.endsWith('auth.test')
          ? granted(slackBotScopes.join(','))
          : null;

      final account = await verify();

      expect((account.id, account.name), ('UBOT', '@claw'));
      expect(slack.api('apps.connections.open'), hasLength(1));
      expect(slack.sockets, isEmpty);
    });

    test('names the missing scopes', () async {
      slack.rest = (_) => granted('chat:write,commands');

      await expectLater(
        verify(),
        throwsA(
          problem(
            needsOwner: true,
            fault: ChannelFault.scopesMissing,
          ).having((it) => it.details, 'details', contains('files:read')),
        ),
      );
    });

    test('tells apart the two kinds of token', () async {
      for (final secrets in [
        {'bot_token': appToken, 'app_token': appToken},
        {'bot_token': botToken, 'app_token': botToken},
      ]) {
        await expectLater(
          verify(secrets),
          throwsA(
            problem(
              needsOwner: true,
              message: isNot(contains('secret')),
              fault: ChannelFault.malformed,
            ),
          ),
        );
      }
      expect(slack.requests, isEmpty);
    });

    test('the manifest asks for every scope it checks, and one more', () {
      final manifest = tryDecodeJsonObject(slackAppManifest)!;
      final asked = manifest.object('oauth_config')!.object('scopes')!['bot'];
      expect(asked, containsAll(slackBotScopes));
      // Only for the mark on a message, so an app without it keeps working.
      expect((asked! as List).toSet().difference({...slackBotScopes}), {
        'reactions:write',
      });
      final settings = manifest.object('settings')!;
      expect(settings['socket_mode_enabled'], isTrue);
      expect(settings.object('interactivity')!['is_enabled'], isTrue);
    });
  });
}
