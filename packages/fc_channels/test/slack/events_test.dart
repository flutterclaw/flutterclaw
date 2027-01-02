import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/slack/slack_text.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';

void main() {
  late FakeSlack slack;
  late RecordingLink link;
  late FakeSocket socket;

  setUp(() async {
    slack = await startSlack();
    link = RecordingLink();
    Running(
      slack.channel.open(
        setupWith({'bot_token': botToken, 'app_token': appToken}),
      ),
      link,
    );
    socket = await slack.socket();
    await link.onConnected;
  });

  Future<T> receive<T extends ChannelEvent>(
    JsonMap payload, {
    String type = 'events_api',
  }) async {
    final index = link.events.length;
    slack.deliver(socket, payload, type: type);
    return await link.event(index) as T;
  }

  /// Delivers and waits until the adapter is done with it.
  Future<void> ignored(JsonMap payload, {String type = 'events_api'}) async {
    final before = link.events.length;
    await slack.acknowledged(
      socket,
      slack.deliver(socket, payload, type: type),
    );
    expect(link.events, hasLength(before));
  }

  test(
    'a direct message is for the bot, with the name of its author',
    () async {
      final event = await receive<MessageReceived>(
        slackEvent(channel: 'D1', channelType: 'im'),
      );

      expect(event.id, 'D1:1700000001.000100');
      expect(event.messageId, '1700000001.000100');
      expect(event.chat.id, 'D1');
      expect(event.chat.kind, ChatKind.direct);
      expect(event.chat.threadId, isNull);
      expect(event.sender.id, 'U1');
      expect(event.sender.name, 'Name U1');
      expect(event.sender.handle, 'handle-U1');
      expect(event.isForUs, isTrue);
      expect(
        event.at,
        DateTime.fromMicrosecondsSinceEpoch(1700000001000100, isUtc: true),
      );
    },
  );

  test('asks for a name once', () async {
    await receive<MessageReceived>(slackEvent());
    await receive<MessageReceived>(slackEvent(ts: '2.0'));

    expect(slack.api('users.info'), hasLength(1));
  });

  test('a failed name lookup does not lose the message', () async {
    slack.rest = (request) => request.path.endsWith('users.info')
        ? const Answer({'ok': false, 'error': 'missing_scope'})
        : null;

    final event = await receive<MessageReceived>(slackEvent());

    expect(event.sender.id, 'U1');
    expect(event.sender.name, isNull);
  });

  test('a name that was not known in time is asked for again', () async {
    var isDown = true;
    slack.rest = (request) => isDown && request.path.endsWith('users.info')
        ? const Answer.drop()
        : null;
    final nameless = await receive<MessageReceived>(slackEvent());
    isDown = false;

    final event = await receive<MessageReceived>(slackEvent(ts: '2.0'));

    expect(nameless.sender.name, isNull);
    expect(event.sender.name, 'Name U1');
  });

  test('a mention is the same event whichever way it arrives', () async {
    final asMessage = await receive<MessageReceived>(
      slackEvent(text: '<@UBOT> status <@U2>'),
    );
    final asMention = await receive<MessageReceived>(
      slackEvent(
        type: 'app_mention',
        channelType: null,
        text: '<@UBOT> status <@U2>',
      ),
    );

    for (final event in [asMessage, asMention]) {
      expect(event.id, 'C1:1700000001.000100');
      expect(event.isForUs, isTrue);
      expect(event.chat.kind, ChatKind.group);
      expect(event.text, 'status @Name U2');
    }
  });

  test('channel talk is not for the bot', () async {
    for (final type in ['channel', 'group', 'mpim']) {
      final event = await receive<MessageReceived>(
        slackEvent(channelType: type, ts: '${link.events.length}.1'),
      );
      expect(event.isForUs, isFalse);
      expect(event.chat.kind, ChatKind.group);
    }
  });

  test('a thread is a conversation, and ours is for us', () async {
    final theirs = await receive<MessageReceived>(
      slackEvent(more: {'thread_ts': '1.0', 'parent_user_id': 'U2'}),
    );
    final ours = await receive<MessageReceived>(
      slackEvent(
        ts: '2.0',
        more: {
          'thread_ts': '1.5',
          'parent_user_id': 'UBOT',
          'subtype': 'thread_broadcast',
        },
      ),
    );
    final root = await receive<MessageReceived>(
      slackEvent(ts: '3.0', more: {'thread_ts': '3.0'}),
    );

    expect((theirs.chat.threadId, theirs.isForUs), ('1.0', false));
    expect((ours.chat.threadId, ours.isForUs), ('1.5', true));
    expect(root.chat.threadId, isNull);
  });

  test('its own messages, edits and notices are not events', () async {
    await ignored(slackEvent(user: 'UBOT'));
    await ignored(
      slackEvent(
        user: null,
        more: {'subtype': 'bot_message', 'bot_id': 'BBOT'},
      ),
    );
    await ignored(slackEvent(more: {'subtype': 'message_changed'}));
    await ignored(slackEvent(more: {'subtype': 'message_deleted'}));
    await ignored(slackEvent(more: {'subtype': 'channel_join'}));
    await ignored(slackEvent(type: 'reaction_added'));
    await ignored({'type': 'view_submission'}, type: 'interactive');
    await ignored({}, type: 'something_new');
  });

  test('another bot is reported as a bot', () async {
    final event = await receive<MessageReceived>(
      slackEvent(
        user: null,
        more: {'subtype': 'bot_message', 'bot_id': 'B9', 'username': 'deploys'},
      ),
    );

    expect((event.sender.id, event.sender.name), ('B9', 'deploys'));
    expect(event.sender.isBot, isTrue);
  });

  test('a shared file is read with the bot token', () async {
    slack.rest = (request) =>
        request.path == '/files-pri/report.pdf' ? const Answer([4, 5]) : null;

    final event = await receive<MessageReceived>(
      slackEvent(
        text: '',
        more: {
          'subtype': 'file_share',
          'files': [
            {
              'id': 'F1',
              'name': 'report.pdf',
              'mimetype': 'application/pdf',
              'size': 2,
              'url_private_download': '${slack.http}/files-pri/report.pdf',
            },
            {'id': 'F2', 'mode': 'tombstone'},
          ],
        },
      ),
    );
    final file = event.files.single;

    expect(
      (file.name, file.mimeType, file.bytes),
      ('report.pdf', 'application/pdf', 2),
    );
    expect(await file.open(CancelToken()).expand((it) => it).toList(), [4, 5]);
    expect(
      slack
          .calls('GET', '/files-pri/report.pdf')
          .single
          .headers['authorization'],
      'Bearer $botToken',
    );
  });

  Future<MessageReceived> shareFile(Map<String, Object?> file) =>
      receive<MessageReceived>(
        slackEvent(
          more: {
            'files': [file],
          },
        ),
      );

  test('the token is not sent to a foreign host', () async {
    final event = await shareFile({
      'id': 'F1',
      'url_private': 'https://evil.example.com/steal',
    });

    await expectLater(
      event.files.single.open(CancelToken()).drain<void>(),
      throwsA(anything),
    );
  });

  test('a sign-in page instead of the file is an error', () async {
    slack.rest = (request) => request.path == '/files-pri/a'
        ? const Answer('<!DOCTYPE html><html></html>')
        : null;

    final event = await shareFile({
      'id': 'F1',
      'mimetype': 'image/png',
      'url_private': '${slack.http}/files-pri/a',
    });

    await expectLater(
      event.files.single.open(CancelToken()).drain<void>(),
      throwsA(predicate<Object>((error) => '$error'.contains('files:read'))),
    );
  });

  test('a file without an address is looked up', () async {
    slack.rest = (request) {
      if (request.path == '/api/files.info') {
        return Answer({
          'ok': true,
          'file': {'url_private_download': '${slack.http}/files-pri/b'},
        });
      }
      return request.path == '/files-pri/b' ? const Answer([1]) : null;
    };

    final event = await shareFile({
      'id': 'F1',
      'file_access': 'check_file_info',
    });

    expect(
      await event.files.single.open(CancelToken()).expand((it) => it).toList(),
      [1],
    );
  });

  JsonMap command(
    String text, {
    String name = '/claw',
    String channel = 'D1',
  }) => {
    'command': name,
    'text': text,
    'channel_id': channel,
    'user_id': 'U1',
    'user_name': 'ada',
    'trigger_id': 'trigger.$text.$name',
    'response_url': '${slack.http}/respond/1',
  };

  for (final (input, text) in [
    ('model sonnet 5', '/model sonnet 5'),
    ('/model sonnet', '/model sonnet'),
    ('new', '/new'),
    ('', '/help'),
    ('what is new today?', 'what is new today?'),
    ('/unknown x', '/unknown x'),
  ]) {
    test('/claw $input is $text', () async {
      final event = await receive<MessageReceived>(
        command(input),
        type: 'slash_commands',
      );

      expect(event.text, text);
      expect(event.isForUs, isTrue);
      expect(event.chat.kind, ChatKind.direct);
      expect(event.sender.id, 'U1');
    });
  }

  test('another command of the app keeps its arguments', () async {
    final event = await receive<MessageReceived>(
      command('claude', name: '/model', channel: 'C1'),
      type: 'slash_commands',
    );

    expect(event.text, '/model claude');
    expect(event.chat.kind, ChatKind.group);
    expect(event.id, 'cmd:trigger.claude./model');
  });

  test('a button of the app is reported', () async {
    JsonMap tap(String actionId) => {
      'type': 'block_actions',
      'user': {'id': 'U1', 'username': 'ada'},
      'channel': {'id': 'C1'},
      'message': {'ts': '5.0', 'thread_ts': '4.0'},
      'actions': [
        {'action_id': actionId, 'value': 'a:1', 'action_ts': '6.0'},
      ],
    };

    await ignored(tap('somebody-elses'), type: 'interactive');
    final event = await receive<ButtonPressed>(
      tap('fc_0'),
      type: 'interactive',
    );

    expect(event.value, 'a:1');
    expect(event.messageId, '5.0');
    expect(event.chat.threadId, '4.0');
    expect(event.id, 'act:C1:5.0:U1:6.0');
  });

  test('Slack markup becomes plain text', () {
    String plain(String text) => slackToText(
      text,
      botUserId: 'UBOT',
      name: (id) => id == 'U2' ? 'Grace' : null,
    );

    expect(plain('<@UBOT> hi <@U2> <@U3>'), 'hi @Grace @U3');
    expect(
      plain('see <https://a.test/x?q=1&amp;r=2|the page>'),
      'see [the page](https://a.test/x?q=1&r=2)',
    );
    expect(
      plain('<https://a.test> <mailto:a@b.test|a@b.test>'),
      'https://a.test a@b.test',
    );
    expect(
      plain('<#C1|general> <!here> <!subteam^S1|@team>'),
      '#general @here @team',
    );
    expect(plain('a &lt;b&gt; &amp;lt;'), 'a <b> &lt;');
  });
}
