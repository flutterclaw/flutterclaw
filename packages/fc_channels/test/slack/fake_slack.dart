import 'package:fc_channels/src/slack/slack_channel.dart';
import 'package:fc_core/fc_core.dart';

import '../discord/support.dart';

const botToken = 'xoxb-secret-bot-token';
const appToken = 'xapp-secret-app-token';

/// The Web API and Socket Mode, as far as the adapter uses them.
final class FakeSlack extends FakeService {
  bool isGreeting = true;
  int _messages = 0;
  int _envelopes = 0;

  /// Overrides the answer of a request; null leaves the default.
  Answer? Function(Recorded request)? rest;

  @override
  void opened(FakeSocket socket) {
    if (isGreeting) hello(socket);
  }

  void hello(FakeSocket socket) =>
      socket.send({'type': 'hello', 'num_connections': 1});

  /// Sends a payload in an envelope and returns the envelope id.
  String deliver(
    FakeSocket socket,
    JsonMap payload, {
    String type = 'events_api',
  }) {
    final id = 'env-${++_envelopes}';
    socket.send({'envelope_id': id, 'type': type, 'payload': payload});
    return id;
  }

  /// Completes when the adapter acknowledged [envelope] on [socket].
  Future<void> acknowledged(FakeSocket socket, String envelope) =>
      socket.where((it) => it['envelope_id'] == envelope);

  @override
  Answer answer(Recorded request) {
    final special = rest?.call(request);
    if (special != null) return special;
    switch (request.path) {
      case '/api/auth.test':
        return const Answer({
          'ok': true,
          'user_id': 'UBOT',
          'bot_id': 'BBOT',
          'user': 'claw',
        });
      case '/api/apps.connections.open':
        return Answer({'ok': true, 'url': '$ws/link?ticket=secret-ticket'});
      case '/api/users.info':
        final id = request.form['user'];
        return Answer({
          'ok': true,
          'user': {
            'id': id,
            'name': 'handle-$id',
            'profile': {'display_name': 'Name $id'},
          },
        });
      case '/api/chat.postMessage':
        return Answer({'ok': true, 'ts': '17000000${++_messages}.000100'});
      case '/api/files.getUploadURLExternal':
        final number = ++_messages;
        return Answer({
          'ok': true,
          'upload_url': '$http/upload/$number',
          'file_id': 'F$number',
        });
      default:
        return const Answer({'ok': true});
    }
  }

  Iterable<Recorded> api(String method) => calls('POST', '/api/$method');

  SlackChannel get channel => SlackChannel(apiUrl: '$http/api');
}

Future<FakeSlack> startSlack() async {
  final fake = FakeSlack();
  await fake.start();
  return fake;
}

/// The payload of an `events_api` envelope with one message.
JsonMap slackEvent({
  String type = 'message',
  String channel = 'C1',
  String? channelType = 'channel',
  String ts = '1700000001.000100',
  String? user = 'U1',
  String text = 'hello',
  Map<String, Object?> more = const {},
}) => {
  'type': 'event_callback',
  'event_id': 'Ev$ts$type',
  'event': {
    'type': type,
    'channel': channel,
    'channel_type': ?channelType,
    'ts': ts,
    'user': ?user,
    'text': text,
    ...more,
  },
};
