import '../api/agents.dart';
import '../api/chat.dart';
import '../api/live.dart';
import '../api/models.dart';
import '../api/routines.dart';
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

  @override
  Future<void> refresh({String? agentId, bool force = false}) async {}
}

final class FakeSkillBook implements SkillBook {
  FakeSkillBook(List<SkillSummary> skills) : _skills = LiveValue(skills);

  final LiveValue<List<SkillSummary>> _skills;
  final Map<String, String> texts = {};

  @override
  Live<List<SkillSummary>> of(String agentId) => _skills;

  @override
  Future<void> refresh(String agentId) async {}

  @override
  Future<void> setEnabled(
    String agentId,
    String skillId, {
    required bool enabled,
  }) async {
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

final class FakeRoutineBook implements RoutineBook {
  FakeRoutineBook(this.machineId, List<Routine> routines)
    : all = LiveValue(routines);

  final String machineId;
  final Map<String, List<RoutineRun>> history = {};

  /// Ids of routines that were run by hand.
  final List<String> started = [];
  int _count = 0;

  @override
  final LiveValue<List<Routine>> all;

  /// What goes wrong the next time the machine is asked.
  Trouble? nextTrouble;

  void _check() {
    final trouble = nextTrouble;
    nextTrouble = null;
    if (trouble != null) throw trouble;
  }

  @override
  Future<void> refresh() async => _check();

  Routine _build(String id, RoutineDraft draft, {Routine? from}) => Routine(
    machineId: machineId,
    agentId: draft.agentId,
    id: id,
    name: draft.name,
    timing: draft.timing,
    prompt: draft.prompt,
    model: draft.model,
    deliverTo: draft.deliverTo,
    isEnabled: draft.isEnabled,
    nextRunAt: from?.nextRunAt,
    lastRunAt: from?.lastRunAt,
    lastResult: from?.lastResult,
    lastError: from?.lastError,
    waitingFor: from?.waitingFor,
  );

  @override
  Future<Routine> create(RoutineDraft draft) async {
    final routine = _build('routine-${++_count}', draft);
    all.value = [...all.value, routine];
    return routine;
  }

  @override
  Future<Routine> save(Routine routine, RoutineDraft draft) async {
    final saved = _build(routine.id, draft, from: routine);
    _replace(routine.id, saved);
    return saved;
  }

  void _replace(String id, Routine? next) => all.value = [
    for (final routine in all.value)
      if (routine.id != id) routine else ?next,
  ];

  @override
  Future<void> setEnabled(Routine routine, {required bool enabled}) => save(
    routine,
    RoutineDraft(
      agentId: routine.agentId,
      name: routine.name,
      prompt: routine.prompt,
      timing: routine.timing,
      model: routine.model,
      deliverTo: routine.deliverTo,
      isEnabled: enabled,
    ),
  );

  @override
  Future<void> delete(Routine routine) async => _replace(routine.id, null);

  @override
  Future<void> run(Routine routine) async => started.add(routine.id);

  @override
  Future<List<RoutineRun>> runs(Routine routine, {int limit = 20}) async {
    _check();
    return [...?history[routine.id]?.take(limit)];
  }
}

/// Shows what [read] returns, and reads again after [refresh] and [update].
final class FakeChatFeed implements ChatFeed {
  FakeChatFeed(this.read, {this.pageSize = 50, this.onClose}) {
    update();
  }

  final List<ChatSummary> Function() read;
  final int pageSize;
  final void Function(FakeChatFeed feed)? onClose;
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
      hasMore: all.length > _shown,
      trouble: trouble,
    );
  }

  @override
  Future<void> loadMore() async {
    _shown += pageSize;
    update();
  }

  @override
  Future<void> refresh() async => update();

  @override
  void close() => onClose?.call(this);
}
