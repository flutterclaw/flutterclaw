import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';

/// What was written while there was no connection to Slack.
void main() {
  late FakeSlack slack;
  late RecordingLink link;
  late int now;

  String at(int second) => '${now + second}.000100';

  JsonMap message(int second, String text, {String? thread}) => {
    'type': 'message',
    'ts': at(second),
    'user': 'U1',
    'text': text,
    'thread_ts': ?thread,
  };

  setUp(() async {
    now = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
    slack = await startSlack();
    link = RecordingLink();
  });

  ChannelAdapter open() => slack.channel.open(
    setupWith({'bot_token': botToken, 'app_token': appToken}),
  );

  /// A connection of a process that knows only what is on disk.
  Future<(Running, FakeSocket)> connect() async {
    link = RecordingLink()..storage.addAll(link.storage);
    final running = Running(open(), link);
    final socket = await slack.socket();
    await link.onConnected;
    return (running, socket);
  }

  /// Hears one message in a direct chat and one in a thread there.
  Future<void> talk() async {
    final (running, socket) = await connect();
    for (final thread in [null, at(1)]) {
      final envelope = slack.deliver(
        socket,
        slackEvent(
          channel: 'D1',
          channelType: 'im',
          ts: at(thread == null ? 1 : 2),
          text: 'hello',
          more: {'thread_ts': ?thread},
        ),
      );
      await slack.acknowledged(socket, envelope);
    }
    await running.stop();
    link.events.clear();
  }

  test('is fetched with the next connection, oldest first', () async {
    await talk();
    slack.rest = (request) => switch (request.path) {
      '/api/conversations.history' => Answer({
        'ok': true,
        'messages': [
          message(20, 'call Ben'),
          message(10, 'remind me'),
          message(1, 'hello'),
        ],
      }),
      '/api/conversations.replies' => Answer({
        'ok': true,
        'messages': [
          message(1, 'hello'),
          message(2, 'hello', thread: at(1)),
          message(12, 'and here', thread: at(1)),
        ],
      }),
      _ => null,
    };
    await connect();
    expect(
      link.events.cast<MessageReceived>().map(
        (it) => (it.text, it.chat.threadId),
      ),
      [('and here', at(1)), ('remind me', null), ('call Ben', null)],
    );
    final asked = slack.api('conversations.history').single.form;
    expect(asked['channel'], 'D1');
    expect(asked['oldest'], at(1));
    // Read up to here, so the next connection asks for what comes after.
    await connect();
    expect(slack.api('conversations.history').last.form['oldest'], at(20));
    expect(link.events, isEmpty);
  });

  test('a visit in the background reads it without a connection', () async {
    await talk();
    final sockets = slack.sockets.length;
    slack.rest = (request) => request.path == '/api/conversations.history'
        ? Answer({
            'ok': true,
            'messages': [message(10, 'remind me')],
          })
        : null;
    await open().sync(link, CancelToken());
    expect((link.events.single as MessageReceived).text, 'remind me');
    expect(slack.sockets, hasLength(sockets));
  });

  test('nothing is asked while no chat is known', () async {
    await connect();
    expect(slack.api('conversations.history'), isEmpty);
  });
}
