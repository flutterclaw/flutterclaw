import '../api/session.dart';

/// Where a conversation of version 1 belongs in version 2.
final class ChatAddress {
  const ChatAddress({
    required this.agentId,
    required this.source,
    this.key,
    this.chatId,
    this.chatType,
    this.parentKey,
  });

  final String agentId;
  final String source;

  /// Under which the next message of the same chat finds it. Null in the app,
  /// where every conversation has only its id.
  final String? key;
  final String? chatId;
  final String? chatType;

  /// Key of version 1 of the conversation that started this one.
  final String? parentKey;
}

/// Reads the keys of version 1, such as `telegram:123`.
final class ChatAddressBook {
  const ChatAddressBook({
    required this.agents,
    required this.activeAgent,
    required this.numbers,
  });

  /// New id of an agent by its old one.
  final Map<String, String> agents;

  /// The agent that answered in all channels.
  final String activeAgent;

  /// The id by which this version knows a chat on WhatsApp, by the other one it
  /// can have. See `numbersOfVersion1`.
  final Map<String, String> numbers;

  static const Set<String> _channels = {
    'telegram',
    'discord',
    'slack',
    'signal',
    'whatsapp',
  };

  /// A copy somebody made of a conversation has the key of the original with
  /// this at its end. No new message can reach it.
  static final RegExp _fork = RegExp(r'_fork_\d+$');

  /// A task that `/bg` gave to a helper has the key of the conversation with this
  /// at its end. Nobody has such a chat on a messenger.
  static final RegExp _background = RegExp(r'_bg_\d+(?:_fork_\d+)?$');

  /// What version 1 called the way by which something came that was not from a
  /// messenger or a program.
  static const Set<String> _ownChannels = {'webchat', 'system', 'inter_agent'};

  /// [channelType] is what version 1 noted beside the key. The name that a program
  /// gave its conversation can be anything, and only this tells whose it was.
  ChatAddress find(String key, {String? channelType}) {
    if (_background.firstMatch(key)?.start case final end?) {
      final parent = key.substring(0, end);
      return ChatAddress(
        agentId: find(parent).agentId,
        source: SessionSource.subagent,
        parentKey: parent,
      );
    }
    final colon = key.indexOf(':');
    final kind = colon < 0 ? key : key.substring(0, colon);
    final rest = colon < 0 ? '' : key.substring(colon + 1);
    if (_channels.contains(kind) && rest.isNotEmpty) {
      final isFork = _fork.hasMatch(rest);
      final written = rest.replaceFirst(_fork, '');
      final chat = numbers[written] ?? written;
      final type = _isGroup(kind, chat) ? 'group' : 'direct';
      return ChatAddress(
        agentId: activeAgent,
        source: kind,
        key: isFork
            ? null
            : ChatRoute(
                agentId: activeAgent,
                channel: kind,
                type: type,
                chatId: chat,
              ).key,
        chatId: chat,
        chatType: type,
      );
    }
    return switch (kind) {
      'cron' || 'heartbeat' => ChatAddress(
        agentId: activeAgent,
        source: SessionSource.cron,
      ),
      'subagent' => ChatAddress(
        agentId: _ownerOf(rest),
        source: SessionSource.subagent,
        parentKey: rest.contains(':')
            ? rest.substring(0, rest.lastIndexOf(':'))
            : null,
      ),
      // What one agent gave another to do. Nobody noted who it was.
      'agent' => ChatAddress(
        agentId: _ownerOf(key),
        source: SessionSource.subagent,
      ),
      'webchat' || 'automation' => ChatAddress(
        agentId: _ownerOf(key),
        source: SessionSource.app,
      ),
      _ => ChatAddress(
        agentId: activeAgent,
        source:
            kind == 'webhook' ||
                channelType != null && !_ownChannels.contains(channelType)
            ? SessionSource.api
            : SessionSource.app,
      ),
    };
  }

  /// `webchat:<agent>` and `agent:<agent>:…` name their agent, also after the
  /// prefix of a subagent.
  String _ownerOf(String key) {
    final parts = key.replaceFirst(_fork, '').split(':');
    if (parts.length > 1 && (parts[0] == 'webchat' || parts[0] == 'agent')) {
      return agents[parts[1]] ?? activeAgent;
    }
    return activeAgent;
  }

  static bool _isGroup(String channel, String chat) => switch (channel) {
    'telegram' => chat.startsWith('-'),
    'whatsapp' => chat.endsWith('@g.us'),
    'slack' => chat.startsWith('C') || chat.startsWith('G'),
    _ => false,
  };
}
