import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../adapter/service_client.dart';
import 'slack_api.dart';

final _log = Logger('fc.channels.slack');

typedef SlackUser = ({String? name, String? handle, bool isBot});

/// Names of people, which events only give as ids. The owner needs them to
/// recognize who asks for access.
final class SlackNames {
  SlackNames(this._api);

  static const _capacity = 500;

  final SlackApi _api;

  /// Null for ids that Slack does not know.
  final Map<String, SlackUser?> _known = {};

  String? nameOf(String id) => _known[id]?.name;

  /// Null when Slack does not say, or not in time.
  Future<SlackUser?> lookUp(String id, CancelToken cancel) async {
    if (_known.containsKey(id)) return _known[id];
    SlackUser? user;
    try {
      final reply = await cancel.race(
        _api
            .call(
              'users.info',
              arguments: {'user': id},
              maxWait: Duration.zero,
              cancel: cancel,
            )
            // A name is not worth holding an event back for long.
            .timeout(const Duration(seconds: 2)),
      );
      final json = reply.json.object('user');
      final profile = json?.object('profile');
      user = (
        name:
            profile?.text('display_name') ??
            json?.text('real_name') ??
            json?.text('name'),
        handle: json?.str('name'),
        isBot: json?.flag('is_bot') ?? false,
      );
    } on SlackError catch (error) {
      _log.fine('No name for a user: ${error.code}');
      if (error.isRateLimited || error.mayHaveArrived) return null;
    } on ServiceUnreachable catch (error) {
      _log.fine('No name for a user: ${error.reason}');
      return null;
    } on TimeoutException {
      _log.fine('No name for a user in time');
      return null;
    }
    if (_known.length >= _capacity) _known.remove(_known.keys.first);
    return _known[id] = user;
  }
}
