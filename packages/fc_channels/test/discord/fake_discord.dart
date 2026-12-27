import 'package:fc_channels/src/discord/discord_channel.dart';
import 'package:fc_core/fc_core.dart';

import 'support.dart';

const token = 'MTAx.secret.bot-token-value';
const botId = '1000';

/// Gateway and REST v10, as far as the adapter uses them.
final class FakeDiscord extends FakeService {
  /// Milliseconds between heartbeats.
  int heartbeatInterval = 10000;
  bool acknowledgesHeartbeats = true;

  /// Whether identify and resume are answered with READY and RESUMED.
  bool isWelcoming = true;
  int remainingSessions = 1000;

  /// Where to resume; null names an address nobody listens at.
  String? resumePath = '/resume';
  int _messages = 0;

  /// Overrides the answer of a REST request; null leaves the default.
  Answer? Function(Recorded request)? rest;

  @override
  void opened(FakeSocket socket) {
    socket.onFrame = (frame) {
      switch (frame.integer('op')) {
        case 1 when acknowledgesHeartbeats:
          socket.send({'op': 11});
        case 2 when isWelcoming:
          ready(socket);
        case 6 when isWelcoming:
          socket.send({
            'op': 0,
            't': 'RESUMED',
            's': frame.object('d')!.integer('seq'),
            'd': <String, Object?>{},
          });
      }
    };
    socket.send({
      'op': 10,
      'd': {'heartbeat_interval': heartbeatInterval},
    });
  }

  void ready(FakeSocket socket) => dispatch(socket, 'READY', 1, {
    'session_id': 'session-1',
    'resume_gateway_url': resumePath == null
        ? 'ws://127.0.0.1:1'
        : '$ws$resumePath',
    'user': {'id': botId, 'username': 'claw', 'bot': true},
    'application': {'id': '2000'},
  });

  void dispatch(FakeSocket socket, String type, int number, JsonMap data) =>
      socket.send({'op': 0, 't': type, 's': number, 'd': data});

  @override
  Answer answer(Recorded request) {
    final special = rest?.call(request);
    if (special != null) return special;
    final path = request.path.replaceFirst('/api', '');
    if (path == '/gateway/bot') {
      return Answer({
        'url': '$ws/gateway',
        'session_start_limit': {
          'remaining': remainingSessions,
          'reset_after': 60000,
          'max_concurrency': 1,
        },
      });
    }
    if (path.endsWith('/callback') || path.endsWith('/typing')) {
      return const Answer(null, status: 204);
    }
    if (request.method == 'DELETE') return const Answer(null, status: 204);
    if (path.startsWith('/channels/') && request.method == 'GET') {
      return const Answer({'type': 0, 'name': 'general'});
    }
    if (path.contains('/messages')) {
      return Answer({'id': '${9000 + ++_messages}'});
    }
    return const Answer(<String, Object?>{});
  }

  Iterable<Recorded> posts(String channel) =>
      calls('POST', '/api/channels/$channel/messages');

  DiscordChannel get channel =>
      DiscordChannel(apiUrl: '$http/api', identifySpacing: Duration.zero);
}

Future<FakeDiscord> startDiscord() async {
  final fake = FakeDiscord();
  await fake.start();
  return fake;
}

/// A `MESSAGE_CREATE` in a direct chat, or in a server with [guildId].
JsonMap discordMessage({
  String id = '500',
  String channelId = '42',
  String? guildId,
  String content = 'hello',
  String authorId = '7',
  List<JsonMap> mentions = const [],
  List<String> mentionRoles = const [],
  List<JsonMap> attachments = const [],
  JsonMap? referenced,
  Map<String, Object?> more = const {},
}) => {
  'id': id,
  'channel_id': channelId,
  'guild_id': ?guildId,
  'type': referenced == null ? 0 : 19,
  'content': content,
  'timestamp': '2027-01-04T09:00:00.000000+00:00',
  'author': {'id': authorId, 'username': 'ada', 'global_name': 'Ada'},
  'mentions': mentions,
  'mention_roles': mentionRoles,
  'attachments': attachments,
  'referenced_message': ?referenced,
  ...more,
};
