import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';
import 'phone.dart';

/// What `/claw` does with the words behind it.
void main() {
  late TestRuntime phone;
  late FakeSlack slack;
  late FakeSocket socket;
  var number = 0;

  setUp(() async => (phone, slack, socket) = await phoneWithSlack());

  void claw(String text, {String channel = 'D7', String by = 'U7'}) =>
      slack.deliver(socket, {
        'command': '/claw',
        'text': text,
        'user_id': by,
        'user_name': 'kim',
        'channel_id': channel,
        'trigger_id': 'trigger${++number}',
        'response_url': '${slack.http}/respond',
      }, type: 'slash_commands');

  /// The next answer to [text], and whether the model gave it.
  Future<(String, bool)> answerTo(
    String text, {
    String channel = 'D7',
    String by = 'U7',
  }) async {
    final before = slack.api('chat.postMessage').length;
    final requests = phone.model.requests.length;
    phone.model.says('From the model');
    claw(text, channel: channel, by: by);
    await phone.until(() => slack.api('chat.postMessage').length > before);
    await phone.until(() => phone.runtime.sessions.active.isEmpty);
    return (
      slack.api('chat.postMessage').last.form['markdown_text'] ?? '',
      phone.model.requests.length > requests,
    );
  }

  for (final text in ['doctor', 'agents', 'agent', 'help stop', 'undo 2']) {
    test('"$text" is a command', () async {
      expect((await answerTo(text)).$2, isFalse);
    });
  }

  for (final text in [
    'stop smoking tips',
    'help me plan a trip',
    'new ideas for dinner',
    'status of my order',
    'agents of change in history',
    'skills for a job interview',
  ]) {
    test('"$text" is a message', () async {
      expect(await answerTo(text), ('From the model', true));
    });
  }

  test('a slash makes a command of anything', () async {
    expect((await answerTo('/help me plan a trip')).$2, isFalse);
  });

  group('in a channel', () {
    List<JsonMap> answers() => [
      for (final it in slack.calls('POST', '/respond')) it.json,
    ];

    test('only whoever used a command sees what the app answers', () async {
      claw('doctor', channel: 'C1', by: 'U8');
      await phone.until(() => answers().isNotEmpty);
      expect(answers().single['text'], contains('/doctor'));
      expect(answers().single, isNot(contains('response_type')));
      expect(phone.model.requests, isEmpty);
      expect(slack.api('chat.postMessage'), isEmpty);
    });

    test('also when the address of the command is over', () async {
      slack.rest = (request) => request.path == '/respond'
          ? const Answer({'ok': false, 'error': 'used_url'}, status: 404)
          : null;
      claw('help', channel: 'C1');
      await phone.until(() => slack.api('chat.postEphemeral').isNotEmpty);
      final form = slack.api('chat.postEphemeral').single.form;
      expect((form['channel'], form['user']), ('C1', 'U7'));
      expect(form['text'], contains('/stop'));
      expect(slack.api('chat.postMessage'), isEmpty);
    });

    test('everybody sees an answer of the agent, which knows nothing of '
        'what one person saw', () async {
      claw('help', channel: 'C1');
      await phone.until(() => answers().isNotEmpty);
      final (text, isOfModel) = await answerTo('which hotel?', channel: 'C1');
      expect((text, isOfModel), ('From the model', true));
      slack.deliver(
        socket,
        slackEvent(ts: ts(1), user: 'U7', text: '<@UBOT> and now?'),
      );
      await phone.until(() => slack.api('chat.postMessage').length == 2);
      expect(asked(phone), contains('From the model'));
      expect(asked(phone), isNot(contains('/stop')));
    });
  });
}
