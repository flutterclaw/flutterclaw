import '../api/chat.dart';

/// What the name of a session, `agent:<agent>:<rest>`, says about it.
final class SessionKey {
  const SessionKey._(this.agentId, this.rest, this.origin, this.channel);

  factory SessionKey.parse(String key, {String? defaultAgentId}) {
    final parts = key.split(':');
    final isFull = parts.length > 2 && parts.first == 'agent';
    final agentId = isFull ? parts[1] : defaultAgentId ?? 'main';
    final rest = isFull ? parts.sublist(2) : parts;
    final (origin, channel) = _origin(rest);
    return SessionKey._(agentId, rest.join(':'), origin, channel);
  }

  final String agentId;
  final String rest;
  final ChatOrigin origin;

  /// Id of the messenger, such as `telegram`.
  final String? channel;

  static (ChatOrigin, String?) _origin(List<String> rest) {
    final head = rest.first;
    if (head == 'cron') return (ChatOrigin.routine, null);
    if (head == 'subagent' || head.startsWith('subagent-')) {
      return (ChatOrigin.helper, null);
    }
    if (const {
          'hook',
          'openai',
          'openresponses',
          'openai-user',
        }.contains(head) ||
        head.startsWith('hook-')) {
      return (ChatOrigin.api, null);
    }
    if (head == 'tui' || head.startsWith('tui-')) {
      return (ChatOrigin.terminal, null);
    }
    // `<channel>:direct:<peer>`, `<channel>:<account>:group:<peer>`.
    final isPeer = rest.length > 2 && rest.any(_peerKinds.contains);
    if ((isPeer || _channels.contains(head)) && head != 'dashboard') {
      return (ChatOrigin.channel, head);
    }
    return (ChatOrigin.app, null);
  }

  static const _peerKinds = {'direct', 'dm', 'group', 'channel'};

  static const _channels = {
    'bluebubbles',
    'discord',
    'feishu',
    'googlechat',
    'imessage',
    'irc',
    'line',
    'matrix',
    'mattermost',
    'msteams',
    'nextcloud-talk',
    'nostr',
    'signal',
    'slack',
    'synology-chat',
    'telegram',
    'tlon',
    'twitch',
    'whatsapp',
    'zalo',
  };

  /// The key of a chat that this app starts, as the gateway's own apps name
  /// them.
  static String forNewChat(String agentId, String requestId) =>
      'agent:$agentId:dashboard:$requestId';
}
