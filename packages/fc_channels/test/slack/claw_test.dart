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

  test(
    'a command of the owner is refused to others, without a model',
    () async {
      final (text, isOfModel) = await answerTo(
        'doctor',
        channel: 'C1',
        by: 'U8',
      );
      expect(text, contains('/doctor'));
      expect(isOfModel, isFalse);
    },
  );
}
