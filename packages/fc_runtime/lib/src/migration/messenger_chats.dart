import '../api/prompt.dart';

/// Which chats version 1 had on the messengers. Who may write now, and where the
/// results of routines go, depends on them.
final class MessengerChats {
  final Map<(String channel, String chatId), _Chat> _all = {};

  /// Those whose conversation the user has deleted since.
  final Set<(String channel, String chatId)> _gone = {};

  /// Those in which somebody has written, and not only a program.
  final Set<(String channel, String chatId)> _withSomebody = {};

  /// Notes a conversation. A chat that was started anew has several of them.
  /// [isInUse] is whether version 1 had it on its list, on which a chat was for
  /// 30 days after its last message. [isOnlyByProgram] is whether nobody but a
  /// program seems to have written in it.
  void add({
    required String channel,
    required String chatId,
    required bool isGroup,
    required bool isInUse,
    required bool isOnlyByProgram,
    required DateTime usedAt,
  }) {
    final chat = _all[(channel, chatId)] ??= _Chat(
      channel,
      chatId,
      isGroup: isGroup,
      usedAt: usedAt,
    );
    if (usedAt.isAfter(chat.usedAt)) chat.usedAt = usedAt;
    chat.isInUse |= isInUse;
    if (!isOnlyByProgram) _withSomebody.add((channel, chatId));
  }

  /// Notes a private conversation that is gone.
  void addGone({
    required String channel,
    required String chatId,
    required bool isOnlyByProgram,
  }) {
    _gone.add((channel, chatId));
    if (!isOnlyByProgram) _withSomebody.add((channel, chatId));
  }

  /// Whether nobody but a program seems to have written in [chat].
  bool isOnlyByProgram(DeliveryTarget chat) =>
      !_withSomebody.contains((chat.channel, chat.chatId));

  /// The one that was used last comes first.
  List<_Chat> get _inOrder => _all.values.toList()
    ..sort((a, b) {
      final order = b.usedAt.compareTo(a.usedAt);
      return order != 0 ? order : a.id.compareTo(b.id);
    });

  /// Ids of the groups on [channel]. On Discord version 1 did not write down
  /// which ones were groups, so there every chat may be one.
  Set<String> groupsOn(String channel) => {
    for (final chat in _inOrder)
      if (chat.channel == channel && (chat.isGroup || channel == 'discord'))
        chat.id,
  };

  /// Ids of the chats with one person on [channel], or of those that may be with
  /// one, however old they are. Those that only a program seems to have used are
  /// among them when there are no others.
  Set<String> privateOn(String channel) {
    final all = {
      for (final chat in _inOrder)
        if (chat.channel == channel && !chat.isGroup) chat.id,
      for (final (where, id) in _gone)
        if (where == channel) id,
    };
    final used = {
      for (final id in all)
        if (_withSomebody.contains((channel, id))) id,
    };
    return used.isEmpty ? all : used;
  }

  /// Those chats of all messengers that were in use. Version 1 told the agent to
  /// send the results of routines to such chats.
  List<DeliveryTarget> get privateInUse => [
    for (final chat in _inOrder)
      if (chat.isInUse && !chat.isGroup)
        DeliveryTarget(channel: chat.channel, chatId: chat.id),
  ];
}

final class _Chat {
  _Chat(this.channel, this.id, {required this.isGroup, required this.usedAt});

  final String channel;
  final String id;
  final bool isGroup;
  DateTime usedAt;
  bool isInUse = false;
}
