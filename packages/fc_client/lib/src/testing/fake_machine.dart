import '../api/agents.dart';
import '../api/asks.dart';
import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/fleet.dart' show SignInWay;
import '../api/live.dart';
import '../api/machine.dart';
import '../api/models.dart';
import '../api/routines.dart';
import '../api/skills.dart';
import '../api/timeline.dart';
import '../api/trouble.dart';
import 'fake_books.dart';
import 'fake_chat.dart';
import 'fake_routine_book.dart';

/// A machine in memory. Tests fill it, change it and look at what the screens
/// asked it to do.
final class FakeMachine implements Machine {
  FakeMachine({
    this.id = 'studio',
    this.kind = MachineKind.hermes,
    String name = 'Studio Mac',
    String version = '1.0.6',
    Set<Ability>? abilities,
    MachineLink link = const LinkUp(),
    List<AgentSummary>? agents,
    ModelMenu? models,
    List<Routine>? routines,
    List<SkillSummary>? skills,
  }) : info = LiveValue(
         MachineInfo(
           name: name,
           version: version,
           abilities: abilities ?? {...Ability.values},
           address: switch (kind) {
             MachineKind.phone => null,
             MachineKind.hermes => 'http://$id.local:9119',
             MachineKind.openClaw => 'ws://$id.local:18789',
           },
           signInWays: switch (kind) {
             MachineKind.phone => const [],
             MachineKind.hermes => const [SignInWay.browser, SignInWay.key],
             MachineKind.openClaw => const [SignInWay.key, SignInWay.approval],
           },
         ),
       ),
       link = LiveValue(link),
       agents = FakeAgentBook(
         agents ??
             [
               AgentSummary(
                 machineId: id,
                 id: 'default',
                 name: 'Molty',
                 emoji: '🦞',
                 model: 'claude-sonnet-5-6',
                 isDefault: true,
               ),
             ],
       ),
       models = FakeModelBook(models ?? sampleModels),
       routines = routines == null ? null : FakeRoutineBook(id, routines),
       skills = skills == null ? null : FakeSkillBook(skills);

  static const ModelMenu sampleModels = ModelMenu(
    defaultId: 'anthropic/claude-sonnet-5-6',
    options: [
      ModelOption(
        id: 'anthropic/claude-sonnet-5-6',
        name: 'Claude Sonnet 5.6',
        provider: 'anthropic',
        providerName: 'Anthropic',
        efforts: ['low', 'medium', 'high'],
        seesImages: true,
        contextWindow: 1000000,
      ),
      ModelOption(
        id: 'anthropic/claude-haiku-5-5',
        name: 'Claude Haiku 5.5',
        provider: 'anthropic',
        providerName: 'Anthropic',
        seesImages: true,
        contextWindow: 400000,
      ),
      ModelOption(
        id: 'ollama/qwen3:8b',
        name: 'qwen3:8b',
        provider: 'ollama',
        providerName: 'Ollama',
        contextWindow: 32768,
      ),
    ],
  );

  @override
  final String id;

  @override
  final MachineKind kind;

  @override
  final LiveValue<MachineInfo> info;

  @override
  final LiveValue<MachineLink> link;

  @override
  final FakeAgentBook agents;

  @override
  final FakeModelBook models;

  @override
  final FakeRoutineBook? routines;

  @override
  final FakeSkillBook? skills;

  @override
  final LiveValue<List<Ask>> asks = LiveValue(const []);

  final List<FakeChat> allChats = [];
  final List<FakeChatFeed> _feeds = [];

  /// What the screens asked for, in words.
  final List<String> calls = [];

  /// Thrown by the next call that can fail.
  Trouble? nextTrouble;
  int _count = 0;

  FakeChat addChat({
    String? agentId,
    String? chatId,
    String? title,
    List<TimelineItem> items = const [],
    ChatDetails Function(ChatDetails details)? details,
    ChatOrigin origin = ChatOrigin.app,
    String? channel,
    DateTime? lastActiveAt,
    bool isPinned = false,
    bool isUnread = false,
    bool isArchived = false,
    DateTime? failedAt,
  }) {
    final agent = _agent(agentId);
    final chat = FakeChat(
      machine: this,
      agent: agent,
      ref: ChatRef(
        machineId: id,
        agentId: agent.id,
        chatId: chatId ?? '$id-chat-${++_count}',
      ),
      title: title,
      items: items,
      details: details,
      origin: origin,
      channel: channel,
      lastActiveAt: lastActiveAt ?? DateTime.now(),
      isPinned: isPinned,
      isUnread: isUnread,
      isArchived: isArchived,
      failedAt: failedAt,
    );
    allChats.add(chat);
    _updateFeeds();
    return chat;
  }

  AgentSummary _agent(String? agentId) => agents.all.value.firstWhere(
    (agent) => agentId == null ? agent.isDefault : agent.id == agentId,
    // A chat keeps the agent it is asked for, like on a real machine.
    orElse: () => agentId == null
        ? agents.all.value.first
        : AgentSummary(machineId: id, id: agentId, name: agentId),
  );

  FakeChat? chatOf(ChatRef ref) {
    for (final chat in allChats) {
      if (chat.ref == ref || chat.firstRef == ref) return chat;
    }
    return null;
  }

  void chatChanged(FakeChat chat) => _updateFeeds();

  void _updateFeeds() {
    for (final chat in allChats) {
      chat.listed();
    }
    for (final feed in _feeds) {
      feed.update();
    }
  }

  void addAsk(Ask ask) {
    asks.value = [...asks.value, ask];
    _updateFeeds();
  }

  /// How requests ended that nobody finds in a chat.
  final Map<String, AskState> fates = {};

  @override
  AskState? fateOf(Ask ask) {
    if (asks.value.any((other) => other.id == ask.id)) return null;
    for (final item in chatOf(ask.chat)?.items ?? const <TimelineItem>[]) {
      if (item case AskItem(ask: Ask(:final id), :final state)
          when id == ask.id && (state is AskAnswered || state is AskOver)) {
        return state;
      }
    }
    return fates[ask.id];
  }

  void removeAsk(Ask ask, {AskState? fate}) {
    if (fate != null) fates[ask.id] = fate;
    asks.value = [
      for (final other in asks.value)
        if (other.id != ask.id) other,
    ];
    _updateFeeds();
  }

  void _check(String call) {
    calls.add(call);
    final trouble = nextTrouble;
    nextTrouble = null;
    if (trouble != null) throw trouble;
  }

  @override
  void retry() => calls.add('retry');

  @override
  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) async {
    _check('decide ${choice.name}');
    if (chatOf(ask.chat) case final chat?) return chat.decide(ask, choice);
    final isOpen = asks.value.any((other) => other.id == ask.id);
    removeAsk(ask);
    return isOpen ? AskOutcome.accepted : AskOutcome.tooLate;
  }

  /// The questions that the user was filling in, once for each key.
  final List<QuestionAsk> filledIn = [];

  @override
  void answering(QuestionAsk ask) => filledIn.add(ask);

  @override
  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) async {
    _check('answer');
    if (chatOf(ask.chat) case final chat?) return chat.answer(ask, answers);
    final isOpen = asks.value.any((other) => other.id == ask.id);
    removeAsk(ask);
    return isOpen ? AskOutcome.accepted : AskOutcome.tooLate;
  }

  List<ChatSummary> _find(ChatFilter filter) {
    final words = filter.query.toLowerCase();
    bool isHere(FakeChat chat) =>
        (!chat.ref.isUnborn || chat.sent.isNotEmpty) &&
        chat.isArchived == filter.archived &&
        (filter.agentId == null || chat.ref.agentId == filter.agentId) &&
        (filter.origins?.contains(chat.origin) ??
            switch (chat.origin) {
              ChatOrigin.app ||
              ChatOrigin.terminal ||
              ChatOrigin.channel => true,
              ChatOrigin.routine ||
              ChatOrigin.helper ||
              ChatOrigin.api => false,
            }) &&
        (words.isEmpty ||
            '${chat.details.value.title} ${chat.summary.preview}'
                .toLowerCase()
                .contains(words));
    return sortChats([
      for (final chat in allChats)
        if (isHere(chat)) chat.summary,
    ]);
  }

  @override
  ChatFeed chats(ChatFilter filter) {
    final feed = FakeChatFeed(() => _find(filter), onClose: _feeds.remove);
    _feeds.add(feed);
    return feed;
  }

  @override
  FakeChat openChat(String agentId, String chatId) {
    final ref = ChatRef(machineId: id, agentId: agentId, chatId: chatId);
    if (chatOf(ref) case final chat?) return chat;
    final chat = addChat(agentId: agentId, chatId: chatId);
    if (!ref.isUnborn) chat.show(const Timeline(state: TimelineState.gone));
    return chat;
  }

  @override
  FakeChat newChat(String agentId) =>
      openChat(agentId, ChatRef.unborn(machineId: id, agentId: agentId).chatId);

  /// The first message of [chat] has arrived.
  void bear(FakeChat chat) => chat.beBorn('$id-chat-${++_count}');

  @override
  Future<void> rename(ChatRef chat, String title) async {
    _check('rename $title');
    chatOf(chat)?.update(title: title);
  }

  @override
  Future<void> setPinned(ChatRef chat, {required bool pinned}) async {
    _check('setPinned $pinned');
    chatOf(chat)?.isPinned = pinned;
    _updateFeeds();
  }

  @override
  Future<void> setArchived(ChatRef chat, {required bool archived}) async {
    _check('setArchived $archived');
    chatOf(chat)?.isArchived = archived;
    _updateFeeds();
  }

  @override
  Future<void> setUnread(ChatRef chat, {required bool unread}) async {
    _check('setUnread $unread');
    chatOf(chat)?.isUnread = unread;
    _updateFeeds();
  }

  @override
  Future<void> delete(ChatRef chat) async {
    _check('delete');
    allChats.removeWhere((other) => other.ref == chat);
    _updateFeeds();
  }

  @override
  Future<ChatExport> export(ChatRef chat, {bool withWork = false}) async {
    _check(withWork ? 'export with work' : 'export');
    return const ChatExport(fileName: 'chat.md', content: '# Chat\n');
  }
}

/// Pinned ones first, then the most recently active.
List<ChatSummary> sortChats(Iterable<ChatSummary> chats) {
  final never = DateTime.fromMillisecondsSinceEpoch(0);
  return [...chats]..sort((a, b) {
    if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
    return (b.lastActiveAt ?? never).compareTo(a.lastActiveAt ?? never);
  });
}
