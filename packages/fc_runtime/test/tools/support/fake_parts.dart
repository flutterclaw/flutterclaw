import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/kernel/kernel.dart';
import 'package:fc_runtime/src/kernel/ports.dart';

final class FakeAgents implements AgentService {
  FakeAgents(List<AgentProfile> agents)
    : profiles = {for (final agent in agents) agent.id: agent};

  final Map<String, AgentProfile> profiles;

  @override
  List<AgentProfile> get all => profiles.values.toList();

  @override
  AgentProfile get defaultAgent => profiles.values.first;

  @override
  AgentProfile? find(String id) => profiles[id];

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One model with adjustable abilities.
final class FakeModels implements ModelService {
  FakeModels({this.window = 200000, this.inputs = const {'text'}});

  static const ModelRef model = ModelRef('test', 'big');

  /// Null means that no model is set up.
  ModelRef? ref = model;
  int window;
  Set<String> inputs;

  /// What the providers of all of them take. Null when that is not known.
  Set<String>? fileTypes;

  /// Abilities of models other than [model].
  final Map<ModelRef, Set<String>> others = {};

  @override
  List<ProviderView> providers = const [];

  @override
  ModelRef? modelOf(AgentProfile agent) => ref;

  /// Levels of thinking of every model.
  List<ReasoningEffort> efforts = const [];

  @override
  ModelInfo info(ModelRef ref) => ModelInfo(
    ref: ref,
    contextWindow: window,
    inputs: ref == model ? inputs : others[ref] ?? const {'text'},
    efforts: efforts,
    fileTypes: fileTypes,
  );

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Sessions as far as the store has them.
final class StoreSessions implements SessionService {
  StoreSessions(this._kernel);

  final Kernel _kernel;

  @override
  List<String> earlierIds(String id) => _kernel.store.sessions.earlierIds(id);

  @override
  String resolve(String id) => _kernel.store.sessions.resolve(id);

  @override
  SessionRecord? find(String id) => _kernel.store.sessions.find(id);

  @override
  SessionPage list(SessionQuery query) => _kernel.store.search.sessions(query);

  @override
  MessagePage messages(String id, MessageQuery query) =>
      _kernel.store.messages.page(id, query);

  @override
  MessageRecord? message(String sessionId, int messageId) =>
      _kernel.store.messages.find(sessionId, messageId);

  @override
  List<SearchHit> search(
    String text, {
    String? agentId,
    Set<String>? sources,
    Set<String> excludeSources = const {},
    bool? archived,
    int limit = 20,
    int offset = 0,
  }) {
    final seen = <String>{};
    return [
      for (final hit in _kernel.store.search.messages(
        text,
        agentId: agentId,
        sources: sources,
        excludeSources: excludeSources,
        archived: archived,
        limit: limit,
        offset: offset,
      ))
        if (seen.add(hit.session.id)) hit,
    ];
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Who can be asked, as the engine decides it.
final class FakeInteractions implements InteractionService {
  FakeInteractions(this._kernel);

  final Kernel _kernel;

  @override
  bool canAsk(Principal by) => switch (by.surface) {
    Surface.group => by.isOwnerInGroup,
    Surface.scheduled => false,
    Surface.subagent => switch (_kernel.store.subagents
        .ofSession(by.id.replaceFirst('subagent:', ''))
        ?.parentPrincipal) {
      final parent? => canAsk(parent),
      null => false,
    },
    _ => true,
  };

  @override
  bool mayAdminister(Principal by) => by.canAdminister;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Answers prompts at once and remembers what was asked.
final class FakeGate implements PromptGate {
  final List<ApprovalRequest> requests = [];
  final List<List<ClarifyQuestion>> questions = [];

  ApprovalDecision decision = const ApprovalDecision(
    ApprovalChoice.once,
    PromptSettledBy.answer,
  );
  Map<String, String>? answers = {};
  bool isTimeOver = false;

  /// Replaces [decision] when set.
  Future<ApprovalDecision> Function()? onAsk;

  void answer(ApprovalChoice choice) =>
      decision = ApprovalDecision(choice, PromptSettledBy.answer);

  @override
  Future<ApprovalDecision> askApproval(
    ToolContext context, {
    required ToolDescriptor tool,
    required ToolActionSummary action,
    required ToolRisk risk,
    required List<ApprovalChoice> choices,
    bool goesOnInApp = false,
  }) async {
    requests.add(
      ApprovalRequest(tool, action, risk, choices, goesOnInApp: goesOnInApp),
    );
    return await onAsk?.call() ?? decision;
  }

  @override
  Future<QuestionReply?> askQuestions(
    ToolContext context,
    List<ClarifyQuestion> questions,
  ) async {
    this.questions.add(questions);
    final given = answers;
    return given == null ? null : (answers: given, isTimeOver: isTimeOver);
  }

  /// How many tools operate the screen now.
  int screenUsers = 0;

  @override
  Future<void Function()> takeScreen(CancelToken cancel) async {
    screenUsers++;
    return () => screenUsers--;
  }
}

final class ApprovalRequest {
  const ApprovalRequest(
    this.tool,
    this.action,
    this.risk,
    this.choices, {
    this.goesOnInApp = false,
  });

  final ToolDescriptor tool;
  final ToolActionSummary action;
  final ToolRisk risk;
  final List<ApprovalChoice> choices;
  final bool goesOnInApp;
}

final class FakeSubagents implements SubagentRunner {
  @override
  void holdTime(String sessionId, {required bool isHeld}) {}

  /// By parent session.
  final Map<String, List<SubagentHandle>> handles = {};
  final List<SubagentTask> spawned = [];
  final List<String> steered = [];
  final List<String> stopped = [];

  @override
  Future<List<SubagentHandle>> spawn(
    List<SubagentTask> tasks,
    ToolContext context,
  ) async {
    final started = [
      for (final task in tasks)
        SubagentHandle(
          id: 'sub-${spawned.length + tasks.indexOf(task)}',
          sessionId: 'child-${tasks.indexOf(task)}',
          goal: task.goal,
          status: 'queued',
        ),
    ];
    spawned.addAll(tasks);
    (handles[context.sessionId!] ??= []).addAll(started);
    return started;
  }

  @override
  List<SubagentHandle> of(String sessionId) => handles[sessionId] ?? const [];

  @override
  List<SubagentHandle> earlier(ToolContext context, {int limit = 10}) =>
      const [];

  @override
  String? endingOf(String id) => null;

  /// Whether a helper may start others.
  bool hasRoomBelow = true;

  @override
  bool mayStart(String sessionId) => hasRoomBelow;

  @override
  Future<bool> steer(String id, String text, ToolContext context) async {
    steered.add('$id: $text');
    return true;
  }

  @override
  Future<bool> stop(String id, ToolContext context) async {
    stopped.add(id);
    return true;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One connected channel, `telegram`, that sends nothing.
final class SilentChannels implements ChannelHub {
  @override
  List<ChannelView> channels = const [
    ChannelView(
      id: 'telegram',
      name: 'Telegram',
      isConfigured: true,
      isEnabled: true,
      state: 'connected',
    ),
  ];

  @override
  bool canSend(String channel) => false;

  @override
  ({String id, String name})? chatMeant(String channel, String text) => null;

  @override
  Set<String>? idsOf(String channel, {Set<String>? people}) => null;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

extension AgentVariants on AgentProfile {
  AgentProfile _with({ApprovalMode? mode, Set<String>? disabled}) =>
      AgentProfile(
        id: id,
        name: name,
        home: home,
        workspace: workspace,
        createdAt: createdAt,
        isDefault: isDefault,
        approvalMode: mode ?? approvalMode,
        disabledToolsets: disabled ?? disabledToolsets,
      );

  AgentProfile withMode(ApprovalMode mode) => _with(mode: mode);

  AgentProfile withoutToolsets(Set<String> toolsets) =>
      _with(disabled: toolsets);
}
