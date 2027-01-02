import 'package:fc_channels/fc_channels.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';

/// A phone on the fake Slack. U7 is the owner, and C1 is an added channel.
Future<(TestRuntime, FakeSlack, FakeSocket)> phoneWithSlack() async {
  final slack = await startSlack();
  final phone = await TestRuntime.open(tearDown: addTearDown);
  final http = ServiceClient();
  final hub = LocalChannelHub(
    phone.runtime,
    kinds: [slack.channel],
    http: http,
    partsWindow: const Duration(milliseconds: 5),
  );
  addTearDown(http.close);
  addTearDown(hub.close);
  phone.runtime.attachChannels(hub);
  await hub.start();
  await hub.configure(
    'slack',
    settings: {
      'owners': ['U7'],
      'groups': {
        'C1': {'enabled': true},
      },
    },
    secrets: {'bot_token': botToken, 'app_token': appToken},
  );
  await phone.until(() => hub.canSend('slack'));
  return (phone, slack, await slack.socket());
}

/// A time of Slack from just now: older messages are not answered.
String ts(int number) =>
    '${DateTime.now().millisecondsSinceEpoch ~/ 1000}.${'$number'.padLeft(6, '0')}';

String asked(TestRuntime phone) => phone.model.requests.last.messages.last.parts
    .whereType<TextPart>()
    .map((part) => part.text)
    .join('\n');

void main() {
  test('what stands above in a thread is read when it begins', () async {
    final (phone, slack, socket) = await phoneWithSlack();
    final root = ts(1);
    slack.rest = (request) => request.path != '/api/conversations.replies'
        ? null
        : Answer({
            'ok': true,
            'messages': [
              {
                'ts': root,
                'thread_ts': root,
                'user': 'UBOT',
                'bot_id': 'BBOT',
                'text': 'Pasta with cream and bacon.',
              },
            ],
          });
    slack.deliver(
      socket,
      slackEvent(
        channel: 'D7',
        channelType: 'im',
        ts: ts(2),
        user: 'U7',
        text: 'Make it vegetarian',
        more: {'thread_ts': root, 'parent_user_id': 'UBOT'},
      ),
    );
    await phone.until(() => slack.api('chat.postMessage').isNotEmpty);
    expect(asked(phone), contains('Pasta with cream and bacon.'));
    final request = slack.api('conversations.replies').single.form;
    expect(request['ts'], root);
    expect(request['channel'], 'D7');
  });

  test('a channel thread is told with the names of its people', () async {
    final (phone, slack, socket) = await phoneWithSlack();
    final root = ts(1);
    final question = ts(4);
    slack.rest = (request) => request.path != '/api/conversations.replies'
        ? null
        : Answer({
            'ok': true,
            'messages': [
              {'ts': root, 'user': 'U8', 'text': 'Who books the hotel?'},
              {
                'ts': ts(2),
                'thread_ts': root,
                'user': 'U9',
                'text': 'Sol costs 80, ask <@U8>',
                'files': [
                  {'id': 'F1', 'name': 'sol.pdf', 'url_private': 'https://x/1'},
                ],
              },
              {'ts': question, 'user': 'U7', 'text': '<@UBOT> and now?'},
            ],
          });
    slack.deliver(
      socket,
      slackEvent(
        ts: question,
        user: 'U7',
        text: '<@UBOT> and now?',
        more: {'thread_ts': root},
      ),
    );
    await phone.until(() => slack.api('chat.postMessage').isNotEmpty);
    final facts = asked(phone);
    expect(facts, contains('Name U8: Who books the hotel?'));
    expect(facts, contains('Name U9: Sol costs 80, ask @Name U8'));
    expect(facts, contains('[file: sol.pdf]'));
    expect('and now?'.allMatches(facts), hasLength(1));
  });
}
