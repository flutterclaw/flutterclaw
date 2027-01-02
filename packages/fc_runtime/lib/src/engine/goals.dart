import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/channel.dart';
import '../api/energy.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/session.dart';
import '../kernel/kernel.dart';
import '../store/message_store.dart';
import '../tools/agent/clarify_tool.dart';
import '../tools/pipeline/approver.dart' show wasNotAllowed;
import '../tools/pipeline/untrusted.dart';
import '../tools/policy/session_state.dart' show hasReadStrangers;
import '../tools/terminal/background_jobs.dart';
import 'asks_user.dart';
import 'goal.dart';
import 'goal_words.dart';
import 'parts.dart';
import 'system_prompt.dart' show digestOf;
import 'texts.dart';
import 'turn.dart';

/// Goes on by itself with the goal of a conversation.
///
/// Whether something is left to do is read from the steps the agent has written
/// down, and not judged by a model: that would cost a call after each turn and
/// can be wrong. Everything happens in the transaction that ends a turn, so the
/// next one exists once, also after a crash, and nothing has to wait or to look.
final class Goals {
  const Goals(this._kernel);

  /// Turns in a row that may leave the steps as they were.
  static const int _maxIdle = 2;

  /// What the submissions of the turns begin with that nobody asked for.
  static const String _prefix = 'goal:';
  static const String _option = 'goal';
  static const int _maxSteps = 30;

  final Kernel _kernel;

  /// Whether the agent has sent itself [prompt] to go on.
  static bool isOwn(PromptSubmission prompt) =>
      prompt.submissionId.startsWith(_prefix);

  /// How every message begins that is about [goal], and that it is known by.
  static String _headOf(String goal) => 'Goal: $goal';

  /// What the agent reads when [goal] is set.
  static String taskOf(String goal) =>
      '${_headOf(goal)}\n\n'
      'Work on this until it is achieved. First write down as todos how you will '
      'know that it is done. Then work through them, check each result with '
      'your tools, and mark each todo as soon as it is done. Stop before that '
      'only when you need a decision from me or cannot go on, and say exactly '
      'what is missing.';

  /// The goal of a conversation. Null when it has none, and when the message
  /// with it was taken back or stands in another conversation, such as the one
  /// this is a copy of.
  Goal? of(String sessionId) {
    final goal = _storedIn(sessionId);
    final messageId = goal?.messageId;
    if (messageId == null) return goal;
    final message = _kernel.store.messages.find(sessionId, messageId);
    return message != null && message.isActive ? goal : null;
  }

  Goal? _storedIn(String sessionId) =>
      Goal.fromJson(_kernel.store.sessions.frame(sessionId).options[_option]);

  List<TodoItem> openSteps(String sessionId) => [
    for (final todo in _kernel.store.sessions.frame(sessionId).todos)
      if (todo.status == 'pending' || todo.status == 'in_progress') todo,
  ];

  void set(String sessionId, String text) =>
      _save(sessionId, Goal(text: text, todos: _digest(sessionId)));

  /// Lets the agent have all of its turns again.
  void resume(String sessionId, Goal goal) => _save(
    sessionId,
    Goal(text: goal.text, todos: _digest(sessionId), messageId: goal.messageId),
  );

  void clear(String sessionId) => _save(sessionId, null);

  /// Takes back the turn that would go on with the goal and has not started.
  Future<void> dropNext(String sessionId) async {
    for (final admission in _kernel.store.admissions.open(sessionId)) {
      if (admission.status != AdmissionStatus.queued ||
          !admission.submissionId.startsWith(_prefix)) {
        continue;
      }
      try {
        await _kernel.prompts.cancel(admission.id);
      } on RuntimeRefusal {
        // It has started, and is the last one.
      }
    }
  }

  /// Keeps the agent from going on. The turn that runs goes to its end. Returns
  /// whether it would have gone on.
  Future<bool> pause(String sessionId) async {
    final goal = of(sessionId);
    if (goal == null || goal.pause != null) return false;
    _save(sessionId, goal.pausedFor(GoalPause.user));
    await dropNext(sessionId);
    return true;
  }

  /// After Stop while no turn runs: between two of them, or while helpers work.
  /// The conversation can be deleted by now.
  Future<void> stop(String sessionId) async {
    final isGone = _kernel.store.sessions.find(sessionId) == null;
    if (isGone || !await pause(sessionId)) return;
    // Whoever stopped it knows.
    _append(
      sessionId,
      describePause(GoalPause.user, _kernel.say),
      isNews: false,
    );
  }

  /// What the agent reads to go on with [goal], after [opening].
  String nextTaskOf(String sessionId, Goal goal, {required String opening}) {
    final steps = openSteps(sessionId);
    return [
      opening,
      _headOf(goal.text),
      if (steps.isNotEmpty)
        [
          'Open todos:',
          for (final step in steps.take(_maxSteps))
            '- ${defangMarkers(step.text.replaceAll(RegExp(r'\s+'), ' ')).trim()}',
        ].join('\n'),
      'Do the next ones with your tools. Mark each todo as soon as it is done, '
          'and cancel what is no longer needed. Look at what has been done '
          'before you do anything a second time. If the user has told you to '
          'stop or to do something else instead, cancel the todos. If you need '
          'a decision from the user or cannot go on, end your answer with the '
          'question.',
    ].join('\n\n');
  }

  /// At the end of a [turn] with an [answer], in its transaction. Returns
  /// whether the agent goes on by itself.
  bool completed(Turn turn, String answer) {
    final sessionId = turn.sessionId;
    final found = _goalOf(turn);
    if (found == null || !turn.by.canAdminister) return false;
    final isFirst = found.messageId == null;
    final isStep = isFirst || isOwn(turn.prompt);
    if (!_isAwake(found, isStep: isStep, isHidden: turn.prompt.isHidden)) {
      return false;
    }
    final todos = _digest(sessionId);
    final goal = Goal(
      text: found.text,
      todos: todos,
      messageId: found.messageId ?? turn.userMessageId,
      turns: found.turns,
      idle: todos != found.todos || found.pause != null
          ? 0
          : isStep
          ? found.idle + 1
          : found.idle,
    );
    // What people have written comes first, and so does what was handed out. The
    // end of that is the next chance.
    if (_waitsForMore(sessionId)) {
      _save(sessionId, goal);
      return false;
    }
    if (openSteps(sessionId).isEmpty) {
      clear(sessionId);
      // After a single turn its answer has said it all.
      if (goal.turns > 1) _tell(turn, describeEnd(_kernel.say));
      return false;
    }
    final pause = _reasonToPause(turn, goal, answer);
    if (pause != null) {
      _pause(turn, goal, pause);
      return false;
    }
    _save(
      sessionId,
      Goal(
        text: goal.text,
        todos: goal.todos,
        messageId: goal.messageId,
        turns: goal.turns + 1,
        idle: goal.idle,
      ),
    );
    _goOn(turn, goal);
    return true;
  }

  /// At the end of a [turn] without an answer, in its transaction.
  void cutShort(Turn turn, GoalPause pause) {
    final goal = _goalOf(turn);
    if (goal == null || goal.pause != null) return;
    _pause(
      turn,
      Goal(
        text: goal.text,
        todos: goal.todos,
        messageId: goal.messageId ?? turn.userMessageId,
        turns: goal.turns,
        idle: goal.idle,
      ),
      pause,
    );
  }

  /// When the turn of [admission] ended with the process, in the transaction
  /// that decides about it.
  void lost(Admission admission, {required bool isTold}) {
    final goal = of(admission.sessionId);
    final prompt = _kernel.store.admissions.promptOf(admission.id);
    if (goal == null || goal.pause != null || !_isAbout(goal, prompt)) return;
    _save(admission.sessionId, goal.pausedFor(GoalPause.closed));
    if (!isTold) return;
    _say(
      describePause(GoalPause.closed, _kernel.say),
      prompt,
      admissionId: admission.id,
    );
  }

  /// The goal [turn] is about, or that waits behind it. One that was just set
  /// begins with its own message, and so does one whose message was sent again.
  Goal? _goalOf(Turn turn) => switch (of(turn.sessionId)) {
    final goal? => _isAbout(goal, turn.prompt) ? goal : null,
    null => switch (_storedIn(turn.sessionId)) {
      final goal? when turn.prompt.text.contains(_headOf(goal.text)) => Goal(
        text: goal.text,
        todos: goal.todos,
      ),
      _ => null,
    },
  };

  static bool _isAbout(Goal goal, PromptSubmission prompt) =>
      goal.messageId != null || prompt.text.contains(_headOf(goal.text));

  /// Whether the agent may go on, or what it waited for has just come.
  static bool _isAwake(
    Goal goal, {
    required bool isStep,
    required bool isHidden,
  }) => switch (goal.pause) {
    null => true,
    GoalPause.asked || GoalPause.refused => !isHidden,
    // The user has let the turn go on that was cut off.
    GoalPause.closed => isStep,
    _ => false,
  };

  bool _waitsForMore(String sessionId) =>
      _kernel.store.admissions
          .open(sessionId)
          .any((next) => next.status != AdmissionStatus.unknown) ||
      _kernel.subagents.isAwaited(sessionId) ||
      BackgroundJobs(_kernel).unheard.any((job) => job.sessionId == sessionId);

  GoalPause? _reasonToPause(Turn turn, Goal goal, String answer) {
    final results = [
      for (final row in _kernel.store.messages.ofTurn(
        turn.sessionId,
        turn.turnId,
      ))
        if (row.message.role == 'tool') row.message,
    ];
    if (results.any((result) => result.isError && wasNotAllowed(result.text))) {
      return GoalPause.refused;
    }
    if (asksUser(answer) || results.any(_isUnanswered)) return GoalPause.asked;
    if (_isPhoneWeak) return GoalPause.energy;
    if (turn.isStuck || goal.idle >= _maxIdle) return GoalPause.stuck;
    return goal.turns >= maxGoalTurns ? GoalPause.limit : null;
  }

  /// Whether nobody has answered the questions of a tool. The agent would ask the
  /// same again.
  static bool _isUnanswered(MessageRecord result) =>
      result.toolName == ClarifyTool.toolName &&
      const {
        ClarifyTool.timedOut,
        ClarifyTool.cancelled,
      }.contains(tryDecodeJsonObject(result.text)?.str('outcome'));

  bool get _isPhoneWeak => switch (_kernel.energy.state.reason) {
    EnergyReason.lowBattery ||
    EnergyReason.emptyBattery ||
    EnergyReason.overheated => true,
    _ => false,
  };

  void _goOn(Turn turn, Goal goal) {
    final sessionId = turn.sessionId;
    _kernel.store.admissions.admit(
      PromptSubmission(
        sessionId: sessionId,
        submissionId: '$_prefix${turn.turnId}',
        text: nextTaskOf(
          sessionId,
          goal,
          opening:
              '[System note: The user has written nothing new. You go on by '
              'yourself, because todos of the goal they gave you are open.]',
        ),
        // A new turn begins without the mark that something of a stranger can be
        // behind what the agent does, and here no person came in between.
        context: hasReadStrangers(_kernel, sessionId)
            ? wrapUntrusted(
                'Texts of strangers were read earlier in this work.',
                source: 'earlier steps',
              )
            : null,
        isHidden: true,
        deliver: turn.prompt.deliver,
        isDeliveryApproved: turn.prompt.isDeliveryApproved,
      ),
      id: _kernel.randomId(),
      agentId: turn.agent.id,
      by: turn.by,
      epoch: _kernel.identity.authorityEpoch,
      now: _kernel.now,
      // What a person writes goes first.
      priority: PromptPriority.ownWork,
    );
  }

  void _pause(Turn turn, Goal goal, GoalPause pause) {
    _save(turn.sessionId, goal.pausedFor(pause));
    _tell(turn, describePause(pause, _kernel.say));
  }

  void _tell(Turn turn, String text) =>
      _say(text, turn.prompt, admissionId: turn.admissionId);

  void _say(
    String text,
    PromptSubmission prompt, {
    required String admissionId,
  }) {
    _append(
      prompt.sessionId,
      text,
      isNews: !isAnsweredInMessenger(
        prompt,
        by: _kernel.store.admissions.principalOf(admissionId),
      ),
    );
    if (prompt.deliver case final target?) {
      _kernel.deliveries.enqueueNow(
        OutgoingMessage(
          target: target,
          text: text,
          isApproved: prompt.isDeliveryApproved,
        ),
        sessionId: prompt.sessionId,
        admissionId: admissionId,
      );
    }
  }

  /// It counts as a turn of its own, or it would stand where the answer belongs.
  void _append(String sessionId, String text, {required bool isNews}) =>
      _kernel.store.messages.append(
        sessionId,
        MessageDraft(
          role: 'assistant',
          at: _kernel.now,
          text: text,
          displayKind: DisplayKind.aside,
          turnId: _kernel.randomId(),
        ),
        isNews: isNews,
      );

  String _digest(String sessionId) => digestOf(
    jsonEncode([
      for (final todo in _kernel.store.sessions.frame(sessionId).todos)
        [todo.id, todo.text, todo.status],
    ]),
  );

  void _save(String sessionId, Goal? goal) {
    final options = {..._kernel.store.sessions.frame(sessionId).options};
    goal == null ? options.remove(_option) : options[_option] = goal.toJson();
    // Nothing that others see of the conversation has changed.
    _kernel.store.sessions.update(sessionId, {
      'options': jsonEncode(options),
    }, bump: false);
  }
}
