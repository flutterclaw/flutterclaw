part of 'hermes_machine.dart';

/// What a [HermesMachine] does with its chats and with what it asks the user.
mixin _ChatsAndAsks {
  String get id;
  MachineContext get _context;
  HermesLine get _line;
  HermesBooks get _books;
  AskBook get _asks;
  ChatDirectory get _directory;
  MachineChats get _chats;

  Live<List<Ask>> get asks => _asks.all;

  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) =>
      _asks.decide(ask, choice);

  AskState? fateOf(Ask ask) => _asks.fateOf(ask);

  void answering(QuestionAsk ask) => _asks.answering(ask);

  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) => _asks.answer(ask, answers);

  ChatFeed chats(ChatFilter filter) => _directory.feed(filter);

  ChatHandle openChat(String agentId, String chatId) => _chats.open(
    ChatRef(machineId: id, agentId: agentId, chatId: chatId),
    _books.agent(agentId),
  );

  ChatHandle newChat(String agentId) =>
      openChat(agentId, '$unbornPrefix${newUuid()}');

  /// The list can still have the name a chat had before it existed.
  ChatRef _real(ChatRef chat) => _context.outbox.refOf(chat).value;

  Future<void> rename(ChatRef chat, String title) =>
      _directory.actions.rename(_real(chat), title);

  Future<void> setPinned(ChatRef chat, {required bool pinned}) =>
      _directory.actions.setPinned(_real(chat), pinned: pinned);

  Future<void> setArchived(ChatRef chat, {required bool archived}) =>
      _directory.actions.setArchived(_real(chat), archived: archived);

  Future<void> setUnread(ChatRef chat, {required bool unread}) =>
      _directory.actions.setUnread(_real(chat), unread: unread);

  Future<void> delete(ChatRef chat) => _directory.actions.delete(_real(chat));

  Future<ChatExport> export(ChatRef chat, {bool withWork = false}) =>
      _directory.actions.export(_real(chat), withWork: withWork);

  Future<bool?> hasAnyOf(List<ChatRef> chats) async {
    for (final chat in chats.map(_real)) {
      try {
        await _line.attempt(
          () => _line.api.sessions.get(chat.chatId, profile: chat.agentId),
        );
        return true;
      } on Trouble catch (trouble) {
        if (trouble.kind != TroubleKind.notFound) rethrow;
      }
    }
    return chats.isEmpty ? null : false;
  }
}
