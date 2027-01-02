import 'dart:async';
import 'dart:collection';

import 'package:fc_core/fc_core.dart';

import '../api/event.dart';
import '../api/host.dart';
import '../api/interaction.dart';
import '../api/principal.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../kernel/ports.dart';
import '../kernel/refuse.dart';
import 'parts.dart';
import 'prompt_notices.dart';
import 'prompt_places.dart';
import 'tied_hands.dart';
import 'waiting_prompt.dart';

/// Keeps the approvals and questions the agent waits for.
///
/// They live in memory only: a tool that waits for an answer does not survive
/// the process either, and its turn asks again when it continues.
final class LocalInteractions implements InteractionService, PromptGate {
  LocalInteractions(this._kernel);

  late final TiedHands _hands = TiedHands(() => _kernel.host.tools);

  late final PromptNotices _notices = PromptNotices(_kernel);

  static const int _rememberedAnswers = 500;

  final Kernel _kernel;
  late final PromptPlaces _places = PromptPlaces(_kernel.store);

  /// In the order in which they were opened. Changes when the event about it is
  /// delivered, so that snapshots and events agree.
  final LinkedHashMap<String, WaitingPrompt> _open = LinkedHashMap();

  /// Ids of prompts that are over, oldest first.
  final LinkedHashSet<String> _settled = LinkedHashSet();
  StreamSubscription<DeviceStatus>? _status;

  @override
  List<OpenPrompt> open({String? sessionId}) => [
    for (final waiting in _open.values)
      if (sessionId == null || waiting.prompt.sessionId == sessionId)
        waiting.prompt,
  ];

  @override
  bool canAsk(Principal by) => switch (by.surface) {
    Surface.app ||
    Surface.client ||
    Surface.directMessage ||
    Surface.peer => true,
    // Anyone can write in a group, so its requests do not reach the owner.
    Surface.group => by.isOwnerInGroup,
    Surface.scheduled => false,
    Surface.subagent => switch (_places.parentOf(by)) {
      final parent? => canAsk(parent),
      null => false,
    },
  };

  /// Whether the one who asked for the work can also answer questions about it.
  bool _canAnswer(Principal by) => switch (by.surface) {
    Surface.app ||
    Surface.client ||
    Surface.directMessage ||
    Surface.group => true,
    _ => false,
  };

  @override
  Future<ApprovalDecision> askApproval(
    ToolContext context, {
    required ToolDescriptor tool,
    required ToolActionSummary action,
    required ToolRisk risk,
    required List<ApprovalChoice> choices,
    bool goesOnInApp = false,
  }) async {
    if (!canAsk(context.principal)) {
      return const ApprovalDecision(
        ApprovalChoice.deny,
        PromptSettledBy.policy,
      );
    }
    final place = _places.of(context);
    final outcome = await _ask(
      context,
      ({required isAtRest}) => ApprovalPrompt(
        id: _kernel.randomId(),
        sessionId: place.sessionId,
        agentId: context.agentId,
        generation: place.generation,
        createdAt: _kernel.now,
        deadline: _kernel.now.add(_patience),
        origin: place.origin,
        toolName: tool.name,
        toolCallId: context.callId,
        action: action.action,
        explanation: action.explanation,
        risk: risk,
        choices: List.unmodifiable({
          ApprovalChoice.once,
          ...choices,
          ApprovalChoice.deny,
        }),
        scopeLabel:
            action.scopeLabel ??
            (action.grants.isEmpty
                ? null
                : _kernel.say.list(action.grants.values)),
        facts: action.facts,
        isOnlyForApp:
            _reach == ScreenReach.programs ||
            _reach == ScreenReach.chats && !isAtRest,
        goesOnInApp: goesOnInApp,
        isDecidedOnPhone: action.isDecidedOnPhone,
        typedCode: _reach == ScreenReach.nobody
            ? null
            : '${1000 + _kernel.random.nextInt(9000)}',
      ),
    );
    return ApprovalDecision(outcome.choice ?? ApprovalChoice.deny, outcome.by);
  }

  @override
  Future<QuestionReply?> askQuestions(
    ToolContext context,
    List<ClarifyQuestion> questions,
  ) async {
    if (questions.isEmpty || !_canAnswer(context.principal)) return null;
    final place = _places.of(context);
    final outcome = await _ask(
      context,
      ({required isAtRest}) => ClarifyPrompt(
        id: _kernel.randomId(),
        sessionId: place.sessionId,
        agentId: context.agentId,
        generation: place.generation,
        createdAt: _kernel.now,
        deadline: _kernel.now.add(_patience),
        origin: place.origin,
        questions: List.unmodifiable(questions),
      ),
    );
    return switch (outcome.by) {
      PromptSettledBy.answer => (answers: outcome.answers, isTimeOver: false),
      PromptSettledBy.timeout when outcome.answers.isNotEmpty => (
        answers: outcome.answers,
        isTimeOver: true,
      ),
      _ => null,
    };
  }

  Duration get _patience => Duration(
    milliseconds: (_kernel.setting<num>('approvals.timeout', 300) * 1000)
        .round(),
  );

  @override
  Future<void Function()> takeScreen(CancelToken cancel) => _hands.take(cancel);

  ScreenReach get _reach => _kernel.host.tools.screenReach;

  @override
  bool mayAdminister(Principal by) => by.canAdminister && !mayBeAgent(by);

  /// Whether an agent that operates the screen could be the one who speaks as
  /// [by] at this moment.
  bool mayBeAgent(Principal by) => _isWithin(_reach, by);

  /// Whether an agent with this [reach] could be the one who speaks as [by]. The
  /// app itself is out of its reach.
  static bool _isWithin(ScreenReach reach, Principal by) => switch (reach) {
    ScreenReach.nobody => false,
    ScreenReach.chats => by.rulesOf == Surface.directMessage,
    ScreenReach.programs =>
      by.rulesOf == Surface.directMessage || by.isOnThisPhone,
  };

  Future<PromptOutcome> _ask(
    ToolContext context,
    OpenPrompt Function({required bool isAtRest}) prompt,
  ) async {
    final isAtRest = await _hands.tie(context.cancel);
    try {
      return await _wait(context, prompt(isAtRest: isAtRest));
    } finally {
      _hands.untie();
    }
  }

  Future<PromptOutcome> _wait(ToolContext context, OpenPrompt prompt) {
    if (context.cancel.isCancelled) {
      return Future.value(const PromptOutcome(PromptSettledBy.stop));
    }
    final waiting = WaitingPrompt(prompt, asker: prompt.origin!.asker);
    // Before anybody hears of the prompt: a listener may answer at once.
    waiting
      ..startTimer(_patience, () => _giveUp(waiting))
      ..removeCancel = context.cancel.onCancel(
        (_) => _settle(waiting, const PromptOutcome(PromptSettledBy.stop)),
      );
    _kernel.events.emit((cursor) {
      _open[prompt.id] = waiting;
      _status ??= _kernel.host.statusChanges.listen(_onStatus);
      return PromptOpened(
        cursor: cursor,
        at: prompt.createdAt,
        agentId: prompt.agentId,
        sessionId: prompt.sessionId,
        prompt: prompt,
      );
    });
    _notices.show(waiting);
    return waiting.outcome.future;
  }

  void _onStatus(DeviceStatus status) {
    if (!status.isForeground) _open.values.forEach(_notices.show);
  }

  /// Nobody answered in time, or not everything.
  void _giveUp(WaitingPrompt waiting) => _settle(
    waiting,
    PromptOutcome(
      PromptSettledBy.timeout,
      answers: Map.unmodifiable(waiting.given),
    ),
  );

  /// Ends a wait. Only the first call for a prompt has an effect.
  void _settle(
    WaitingPrompt waiting,
    PromptOutcome outcome, {
    Principal? answeredBy,
  }) {
    if (waiting.isOver) return;
    waiting
      ..isOver = true
      ..stopTimer()
      ..removeCancel?.call();
    final prompt = waiting.prompt;
    _settled.add(prompt.id);
    if (_settled.length > _rememberedAnswers) _settled.remove(_settled.first);
    _notices.dismiss(waiting);
    _kernel.events.emit((cursor) {
      _open.remove(prompt.id);
      if (_open.isEmpty) {
        unawaited(_status?.cancel());
        _status = null;
      }
      return PromptSettled(
        cursor: cursor,
        at: _kernel.now,
        agentId: prompt.agentId,
        sessionId: prompt.sessionId,
        prompt: prompt,
        by: outcome.by,
        choice: prompt is ApprovalPrompt
            ? outcome.choice ?? ApprovalChoice.deny
            : null,
        answeredBy: answeredBy?.label,
        isPartlyAnswered:
            outcome.by == PromptSettledBy.timeout &&
            outcome.answers.values.any(_isAnswer),
      );
    });
    // The clients close their dialogs before the tool goes on.
    waiting.outcome.complete(outcome);
  }

  /// The prompt [id] if it still waits, or null if it is over.
  WaitingPrompt? _find(String id) {
    final waiting = _open[id];
    if (waiting == null) {
      if (_settled.contains(id)) return null;
      throw RuntimeRefusal(
        RefusalReason.notFound,
        field: 'prompt_id',
        detail: 'No open prompt "$id".',
      );
    }
    // Timers stand still while the phone sleeps, the deadline does not.
    if (!waiting.isOver && !_kernel.now.isBefore(waiting.prompt.deadline!)) {
      _giveUp(waiting);
    }
    return waiting.isOver ? null : waiting;
  }

  @override
  Future<AnswerStatus> approve(
    String promptId,
    ApprovalChoice choice, {
    required Principal by,
  }) async {
    if (!by.canApprove) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail: 'This client may not approve actions.',
      );
    }
    final waiting = _find(promptId);
    if (waiting == null) return AnswerStatus.alreadyResolved;
    final prompt = waiting.prompt;
    if (prompt is! ApprovalPrompt) {
      throw invalid('prompt_id', 'This prompt is a question.');
    }
    if (!prompt.choices.contains(choice)) {
      throw invalid('choice', 'This choice was not offered.');
    }
    // Also when the agent has given the screen back meanwhile: an answer it
    // prepared may still be on its way.
    final reach = prompt.isOnlyForApp ? ScreenReach.programs : _reach;
    if (choice != ApprovalChoice.deny &&
        reach == ScreenReach.programs &&
        _isWithin(reach, by)) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail:
            'An agent operates the screen of the phone, so this can only be '
            'allowed in the FlutterClaw app.',
      );
    }
    if (choice != ApprovalChoice.deny &&
        prompt.isDecidedOnPhone &&
        by.surface != Surface.app) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail:
            'This can only be allowed on the phone itself, in the FlutterClaw '
            'app or on the bar above the other apps.',
      );
    }
    if (choice != ApprovalChoice.deny &&
        prompt.goesOnInApp &&
        !_kernel.host.status.isForeground) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail:
            'It goes on in the FlutterClaw app on the phone, so it can only be '
            'allowed while the app is open there.',
      );
    }
    _settle(
      waiting,
      PromptOutcome(PromptSettledBy.answer, choice: choice),
      answeredBy: by,
    );
    return AnswerStatus.resolved;
  }

  @override
  Future<AnswerStatus> answer(
    String promptId,
    Map<String, String> answers, {
    required Principal by,
  }) async {
    final waiting = _question(promptId, answers, by);
    if (waiting == null) return AnswerStatus.alreadyResolved;
    _finish(
      waiting,
      answers.isEmpty ? answers : {...waiting.given, ...answers},
      by: by,
    );
    return AnswerStatus.resolved;
  }

  @override
  Future<AnswerStatus> keepAnswers(
    String promptId,
    Map<String, String> answers, {
    required Principal by,
  }) async {
    final waiting = _question(promptId, answers, by);
    if (waiting == null) return AnswerStatus.alreadyResolved;
    waiting.given.addAll(answers);
    final questions = (waiting.prompt as ClarifyPrompt).questions;
    if (questions.every((one) => waiting.given.containsKey(one.id))) {
      _finish(waiting, waiting.given, by: by);
    } else {
      waiting.renew(_kernel.now, _patience);
    }
    return AnswerStatus.resolved;
  }

  /// The question [id] if it still waits and [by] may give these [answers].
  WaitingPrompt? _question(
    String id,
    Map<String, String> answers,
    Principal by,
  ) {
    final waiting = _find(id);
    if (waiting == null) return null;
    final prompt = waiting.prompt;
    if (prompt is! ClarifyPrompt) {
      throw invalid('prompt_id', 'This prompt is an approval.');
    }
    final mayAnswer =
        by.surface == Surface.app ||
        by.surface == Surface.client ||
        by.id == waiting.asker.id;
    if (!mayAnswer) {
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail: 'The question is for somebody else.',
      );
    }
    final ids = {for (final question in prompt.questions) question.id};
    if (!ids.containsAll(answers.keys)) {
      throw invalid('answers', 'An answer belongs to no question.');
    }
    return waiting;
  }

  void _finish(
    WaitingPrompt waiting,
    Map<String, String> answers, {
    required Principal by,
  }) => _settle(
    waiting,
    PromptOutcome(
      PromptSettledBy.answer,
      answers: Map.unmodifiable({
        for (final MapEntry(:key, :value) in answers.entries)
          if (_isAnswer(value)) key: value,
      }),
    ),
    answeredBy: by,
  );

  /// Whether the user said something, and did not skip the question.
  static bool _isAnswer(String answer) => answer.trim().isNotEmpty;

  /// Ends every wait, for the end of the runtime.
  void close() {
    for (final waiting in [..._open.values]) {
      _settle(waiting, const PromptOutcome(PromptSettledBy.stop));
    }
    unawaited(_status?.cancel());
    _status = null;
  }
}
