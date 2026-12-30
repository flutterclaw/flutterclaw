import '../api/agents.dart';
import '../api/chat.dart';
import '../api/live.dart';
import '../api/models.dart';
import '../api/skills.dart';
import '../api/trouble.dart';

final class FakeAgentBook implements AgentBook {
  FakeAgentBook(List<AgentSummary> agents) : all = LiveValue(agents);

  @override
  final LiveValue<List<AgentSummary>> all;

  @override
  Future<void> refresh() async {}
}

final class FakeModelBook implements ModelBook {
  FakeModelBook(ModelMenu menu) : menu = LiveValue(menu);

  @override
  final LiveValue<ModelMenu> menu;

  /// What the next [refresh] brings.
  ModelMenu? next;

  /// Why nothing can be read from the machine now.
  Trouble? trouble;

  /// How often the companies themselves were to be asked.
  int asked = 0;

  @override
  Future<void> refresh({String? agentId, bool force = false}) async {
    if (force) asked++;
    if (trouble case final trouble?) throw trouble;
    if (next case final brought?) menu.value = brought;
  }
}

final class FakeSkillBook implements SkillBook {
  FakeSkillBook(List<SkillSummary> skills) : _skills = LiveValue(skills);

  @override
  bool isForAllAgents = false;

  /// What reading and switching them fails with.
  Trouble? trouble;

  /// As if they were read for the first time.
  void show(List<SkillSummary> skills) => _skills.value = skills;

  final LiveValue<List<SkillSummary>> _skills;
  final Map<String, String> texts = {};

  @override
  Live<List<SkillSummary>> of(String agentId) => _skills;

  @override
  Future<void> refresh(String agentId) async {
    if (trouble case final trouble?) throw trouble;
  }

  @override
  Future<void> setEnabled(
    String agentId,
    String skillId, {
    required bool enabled,
  }) async {
    if (trouble case final trouble?) throw trouble;
    _skills.value = [
      for (final skill in _skills.value)
        if (skill.id == skillId)
          SkillSummary(
            id: skill.id,
            name: skill.name,
            description: skill.description,
            emoji: skill.emoji,
            category: skill.category,
            isEnabled: enabled,
            missing: skill.missing,
          )
        else
          skill,
    ];
  }

  @override
  Future<String?> read(String agentId, String skillId) async =>
      texts[skillId] ?? '# $skillId\n\nInstructions of the skill.';
}

/// Shows what [read] returns, and reads again after [refresh] and [update].
final class FakeChatFeed implements ChatFeed {
  FakeChatFeed(
    this.read, {
    this.pageSize = 50,
    this.onClose,
    this.onMore,
    this.canGetMore,
  }) {
    update();
  }

  final List<ChatSummary> Function() read;
  final int pageSize;
  final void Function(FakeChatFeed feed)? onClose;

  /// Lets the lists this one is made of load more, before it does.
  final Future<void> Function()? onMore;
  final bool Function()? canGetMore;
  int _shown = 0;

  @override
  final LiveValue<ChatFeedState> state = LiveValue(const ChatFeedState());

  /// Shown instead of the chats until it is null again.
  Trouble? trouble;

  void update() {
    final all = read();
    if (_shown < pageSize) _shown = pageSize;
    state.value = ChatFeedState(
      chats: [...all.take(_shown)],
      hasMore: all.length > _shown || (canGetMore?.call() ?? false),
      trouble: trouble,
    );
  }

  @override
  Future<void> loadMore() async {
    await onMore?.call();
    _shown += pageSize;
    update();
  }

  @override
  Future<void> refresh() async => update();

  @override
  void close() => onClose?.call(this);
}
