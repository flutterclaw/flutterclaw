import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'discord_api.dart';

final class DiscordChannelInfo {
  const DiscordChannelInfo({required this.type, this.parentId, this.name});

  factory DiscordChannelInfo.fromJson(JsonMap json) => DiscordChannelInfo(
    type: json.integer('type') ?? 0,
    parentId: json.str('parent_id'),
    name: json.str('name'),
  );

  final int type;
  final String? parentId;
  final String? name;

  /// Announcement, public and private threads.
  bool get isThread => type >= 10 && type <= 12;

  /// Not on a server.
  bool get isPrivate => type == 1 || type == 3;
}

/// What messages do not say about where they were written: which channels are
/// threads, and which role stands for the bot in each server.
final class DiscordDirectory {
  DiscordDirectory(this._api);

  final DiscordApi _api;
  final Map<String, DiscordChannelInfo> _channels = {};
  final Map<String, String> _botRoles = {};

  /// The role Discord created for the bot in [guildId]. People mention it as
  /// often as the bot itself.
  String? botRole(String? guildId) => _botRoles[guildId];

  /// Keeps what a gateway event tells about channels and roles.
  void note(String event, JsonMap data, String botId) {
    switch (event) {
      case 'GUILD_CREATE':
        for (final channel in [
          ...data.objects('channels'),
          ...data.objects('threads'),
        ]) {
          _noteChannel(channel);
        }
        for (final role in data.objects('roles')) {
          _noteRole(data.str('id'), role, botId);
        }
      case 'CHANNEL_CREATE' ||
          'CHANNEL_UPDATE' ||
          'THREAD_CREATE' ||
          'THREAD_UPDATE':
        _noteChannel(data);
      case 'CHANNEL_DELETE' || 'THREAD_DELETE':
        _channels.remove(data.str('id'));
      case 'GUILD_ROLE_CREATE' || 'GUILD_ROLE_UPDATE':
        final role = data.object('role');
        if (role != null) _noteRole(data.str('guild_id'), role, botId);
    }
  }

  /// Asks Discord about a channel no event has described, such as a thread that
  /// was archived when the bot connected. Null when it does not say. Throws a
  /// passing [ChannelProblem] when it could not be asked: a thread taken for a
  /// channel would be another conversation under other rules.
  Future<DiscordChannelInfo?> channel(String id, CancelToken cancel) async {
    final known = _channels[id];
    if (known != null) return known;
    try {
      final reply = await _api.call(
        'GET',
        ['channels', id],
        maxWait: const Duration(seconds: 3),
        timeout: const Duration(seconds: 5),
        cancel: cancel,
      );
      if (reply.isOk) {
        return _channels[id] = DiscordChannelInfo.fromJson(reply.json);
      }
      if (reply.status < 500) return null;
      throw ChannelProblem.passing('Discord answered HTTP ${reply.status}');
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'Discord is unreachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    } on DiscordRateLimited catch (error) {
      throw ChannelProblem.passing(
        '$error',
        fault: ChannelFault.rateLimited,
        retryAfter: error.retryAfter,
      );
    }
  }

  void _noteChannel(JsonMap json) {
    final id = json.str('id');
    if (id != null) _channels[id] = DiscordChannelInfo.fromJson(json);
  }

  void _noteRole(String? guildId, JsonMap role, String botId) {
    final id = role.str('id');
    if (guildId != null &&
        id != null &&
        role.object('tags')?.str('bot_id') == botId) {
      _botRoles[guildId] = id;
    }
  }
}
