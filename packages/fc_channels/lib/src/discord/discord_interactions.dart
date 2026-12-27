import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../adapter/service_client.dart';
import 'discord_api.dart';
import 'discord_replies.dart';

final _log = Logger('fc.channels.discord');

/// Tells Discord that the answer to a command or a button will follow, which
/// it expects within three seconds. Discord never repeats an interaction, so
/// this loses nothing if storing it fails afterwards.
///
/// [applicationId] is used when [data] does not name one.
Future<void> deferInteraction(
  JsonMap data, {
  required DiscordApi api,
  required DiscordReplies replies,
  required String? applicationId,
  required CancelToken cancel,
}) async {
  final id = data.str('id');
  final token = data.str('token');
  final channelId = data.str('channel_id');
  final application = data.str('application_id') ?? applicationId;
  final type = data.integer('type');
  if (id == null || token == null || (type != 2 && type != 3)) return;
  try {
    final reply = await api.call(
      'POST',
      ['interactions', id, token, 'callback'],
      // A command shows "thinking"; a button changes nothing yet.
      json: {'type': type == 2 ? 5 : 6},
      authorized: false,
      maxWait: Duration.zero,
      timeout: const Duration(seconds: 3),
      cancel: cancel,
    );
    if (!reply.isOk) {
      _log.warning('Interaction not acknowledged: HTTP ${reply.status}');
    } else if (type == 2 && channelId != null && application != null) {
      replies.deferred(
        interactionId: id,
        applicationId: application,
        token: token,
        channelId: channelId,
      );
    }
  } on ServiceUnreachable catch (error) {
    _log.warning('Interaction not acknowledged: ${error.reason}');
  } on DiscordRateLimited catch (error) {
    _log.warning('Interaction not acknowledged: $error');
  }
}
