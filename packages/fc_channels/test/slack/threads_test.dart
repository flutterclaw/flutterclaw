import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';
import 'phone.dart';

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

  test('a talk in a thread goes on without a mention', () async {
    final (phone, slack, socket) = await phoneWithSlack();
    final root = ts(1);
    void write(int number, String text, {String by = 'U7'}) => slack.deliver(
      socket,
      slackEvent(
        ts: ts(number),
        user: by,
        text: text,
        more: {'thread_ts': root, 'parent_user_id': 'U8'},
      ),
    );
    write(2, '<@UBOT> summarize this');
    await phone.until(() => slack.api('chat.postMessage').length == 1);
    write(3, 'And who has not answered yet?');
    await phone.until(() => slack.api('chat.postMessage').length == 2);
    expect(slack.api('chat.postMessage').last.form['thread_ts'], root);
  });

  test('a command in a thread begins with an exclamation mark', () async {
    final (phone, slack, socket) = await phoneWithSlack();
    final root = ts(1);
    void write(int number, String text) => slack.deliver(
      socket,
      slackEvent(
        ts: ts(number),
        user: 'U7',
        text: text,
        more: {'thread_ts': root},
      ),
    );
    phone.model.hangs();
    write(2, '<@UBOT> summarize this');
    await phone.until(() => phone.model.requests.isNotEmpty);
    write(3, '!stop');
    await phone.until(
      () => slack
          .api('chat.postMessage')
          .any((it) => it.form['markdown_text'] == 'Stopped.'),
    );
    write(4, '!nice work');
    await phone.until(() => phone.model.requests.length == 2);
    expect(asked(phone), contains('!nice work'));
  });

  test('a mention in a channel is answered in a thread below it', () async {
    final (phone, slack, socket) = await phoneWithSlack();
    final question = ts(1);
    slack.deliver(
      socket,
      slackEvent(ts: question, user: 'U8', text: '<@UBOT> how many days?'),
    );
    await phone.until(() => slack.api('chat.postMessage').isNotEmpty);
    expect(slack.api('chat.postMessage').single.form['thread_ts'], question);
    expect(slack.api('conversations.replies'), isEmpty);
  });
}
