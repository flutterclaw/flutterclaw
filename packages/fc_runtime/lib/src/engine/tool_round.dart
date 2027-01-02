import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/host.dart' show screenToolset;
import '../api/session.dart';
import '../api/tool.dart';
import '../kernel/ports.dart';
import '../store/message_store.dart';
import 'call_line.dart';
import 'history.dart' show omitOldScreens;
import 'progress_watch.dart';
import 'skill_news.dart';
import 'system_prompt.dart';
import 'texts.dart';
import 'turn.dart';

final Logger _log = Logger('fc.engine.tools');

/// Runs the calls of one answer and stores each result as it arrives.
final class ToolRound {
  ToolRound(this._turn);

  /// Tools whose media are made for the user rather than for the model.
  static const Set<String> _makers = {'image_generate', 'text_to_speech'};

  final Turn _turn;
  final ProgressWatch _progress = ProgressWatch();
  int _lostResults = 0;
  int _roundsWithUnknownTools = 0;

  /// Runs [calls], which are stored in the latest assistant message. Throws a
  /// [CancelledException] when the turn was stopped, after storing what became
  /// of every call.
  Future<void> run(List<ToolCallPart> calls) async {
    final turn = _turn;
    final plans = [for (final call in calls) _plan(call)];
    final waiting = [...plans];
    final running = <_Plan, Future<void>>{};
    final token = turn.toolRound = turn.cancel.child();
    if (turn.isOutOfTime) turn.endTime();
    try {
      while (waiting.isNotEmpty || running.isNotEmpty) {
        while (waiting.isNotEmpty &&
            !token.isCancelled &&
            _canStart(waiting.first, running.keys)) {
          final plan = waiting.removeAt(0);
          running[plan] = _run(plan, token).whenComplete(() {
            // Not as an arrow: the future would wait for itself.
            running.remove(plan);
          });
        }
        if (running.isEmpty) break;
        await Future.any(running.values);
      }
    } on Object {
      // A result could not be stored. The turn ends, and nothing of it may
      // still run or be announced after that.
      token.cancel('The app could not store a result.');
      await Future.wait([
        for (final other in [...running.values])
          other.then<void>((_) {}, onError: _logLateFailure),
      ]);
      rethrow;
    } finally {
      turn.toolRound = null;
      token.dispose();
    }
    if (waiting.isNotEmpty) _skip(waiting, token.reason ?? '');
    turn.cancel.throwIfCancelled();

    if (turn.lostResults != _lostResults) {
      _lostResults = turn.lostResults;
      _progress.forgetResults();
    }
    _progress.round([
      for (final plan in plans)
        if (plan.result case final result?)
          (
            tool: plan.toolName,
            arguments: plan.match?.arguments ?? const {},
            result: result,
          ),
    ]);
    turn.isStuck = _progress.isStuck;
    final isLost = plans.any((plan) => plan.miss == ToolMiss.unknownTool);
    _roundsWithUnknownTools = isLost ? _roundsWithUnknownTools + 1 : 0;
    if (_roundsWithUnknownTools > 3) {
      throw const TurnFailure(
        LlmException(
          LlmFailure.incompleteResponse,
          'The model kept calling tools that do not exist.',
        ),
      );
    }
  }

  static void _logLateFailure(Object error, StackTrace stack) =>
      _log.warning('Another result could not be stored', error, stack);

  /// Reports the calls that did not get their turn because of Stop, or because
  /// the time was over.
  void _skip(List<_Plan> plans, String why) {
    final turn = _turn;
    final skipped = <(_Plan, ToolResult, int)>[];
    turn.kernel.store.transaction(() {
      for (final plan in plans) {
        final result = ToolResult.error(
          ToolNote.skipped(plan.toolName, why),
          wasExecuted: false,
        );
        skipped.add((plan, result, _store(plan, result)));
      }
    });
    for (final (plan, result, messageId) in skipped) {
      turn.feed.toolSkipped(
        callId: plan.call.id,
        toolName: plan.toolName,
        summary: _summaryOf(plan, turn.kernel.say),
        result: result,
        messageId: messageId,
      );
    }
  }

  _Plan _plan(ToolCallPart call) {
    final turn = _turn;
    final toolBox = turn.kernel.toolBox;
    for (final by in [turn.by, ?turn.parentPrincipal]) {
      final found = toolBox.match(call, agent: turn.agent, by: by);
      if (found.match == null) {
        return _Plan(call, miss: found.miss, message: found.message);
      }
    }
    return _Plan(
      call,
      match: toolBox.match(call, agent: turn.agent, by: turn.by).match,
    );
  }

  bool _canStart(_Plan next, Iterable<_Plan> running) {
    if (running.isEmpty) return true;
    final limits = _turn.kernel.energy.state.limits;
    if (running.length >= limits.parallelTools) return false;
    final match = next.match;
    if (match == null) return true;
    return _turn.kernel.toolBox.canJoin(match, [
      for (final plan in running) ?plan.match,
    ], _workspace);
  }

  String get _workspace =>
      _turn.kernel.store.sessions.require(_turn.sessionId).workspace ??
      _turn.agent.workspace;

  Future<void> _run(_Plan plan, CancelToken round) async {
    final turn = _turn;
    final match = plan.match;
    final arguments = match?.arguments ?? const <String, Object?>{};
    turn.feed.toolStarted(
      callId: plan.call.id,
      toolName: plan.toolName,
      arguments: arguments,
      summary: _summaryOf(plan, turn.kernel.say),
    );
    final start = turn.kernel.clock.elapsed();
    final result = match == null
        ? ToolResult.error(plan.message, wasExecuted: false)
        : await _execute(plan, match, round);
    plan.result = result;
    late final int messageId;
    turn.kernel.store.transaction(() => messageId = _store(plan, result));
    final toolset = match?.tool.descriptor.toolset;
    if (toolset == screenToolset && result.media.isNotEmpty) {
      turn.isCountStale |= omitOldScreens(
        turn.kernel.store,
        turn.sessionId,
        plan.toolName,
      );
    }
    if (match != null &&
        !result.isError &&
        (result.isForUser || _makers.contains(plan.toolName))) {
      turn.deliverables.addAll(result.media);
    }
    turn.feed.toolCompleted(
      callId: plan.call.id,
      toolName: plan.toolName,
      arguments: arguments,
      result: result,
      duration: turn.kernel.clock.elapsed() - start,
      messageId: messageId,
    );
    if (toolset == 'planning') {
      _announceTodos(messageId);
    }
  }

  Future<ToolResult> _execute(
    _Plan plan,
    ToolMatch match,
    CancelToken round,
  ) async {
    final turn = _turn;
    final hasEffects = _hasEffects(match);
    final token = round.child();
    var isStarted = false;
    try {
      // The race ends the wait even if the tool does not notice the
      // cancellation. The tool gets the same token.
      return await token.race(
        turn.kernel.toolBox.execute(
          match,
          ToolContext(
            agentId: turn.agent.id,
            sessionId: turn.sessionId,
            turnId: turn.turnId,
            callId: plan.call.id,
            principal: turn.by,
            workspace: _workspace,
            cancel: token,
            say: turn.kernel.say,
            onProgress: (progress) {
              if (token.isCancelled || plan.isOver) return;
              turn.feed.toolProgressed(
                callId: plan.call.id,
                toolName: match.tool.name,
                progress: progress,
              );
            },
          ),
          onStart: () {
            try {
              final store = turn.kernel.store;
              void mark() => store.admissions.markToolStarted(
                turn.admissionId,
                callId: plan.call.id,
                toolName: match.tool.name,
                hasEffects: hasEffects,
                now: turn.kernel.now,
              );
              hasEffects ? store.durable(mark) : mark();
            } on Object {
              // After a crash nobody would know that it had run, and it would
              // run again. So neither it nor the rest of a batch may begin.
              token.cancel('The app could not store that it starts.');
              rethrow;
            }
            isStarted = true;
            if (_changesSkills(plan)) plan.skills = _skillNews()?.now();
          },
        ),
      );
    } on CancelledException catch (error) {
      final why = error.reason ?? 'It was cancelled.';
      plan.wasInterrupted = isStarted;
      return ToolResult.error(
        isStarted
            ? ToolNote.interrupted(match.tool.name, why)
            : ToolNote.skipped(match.tool.name, why),
        wasExecuted: isStarted,
      );
    } on Object catch (error, stack) {
      // The tool box turns failures into results, so this is a bug in it. The
      // turn can still go on.
      _log.severe('Running ${match.tool.name} failed', error, stack);
      return ToolResult.error(
        'The tool failed because of an error in the app.',
        wasExecuted: isStarted,
      );
    } finally {
      plan.isOver = true;
      token.dispose();
    }
  }

  int _store(_Plan plan, ToolResult result) {
    final turn = _turn;
    final id = turn.append(
      MessageDraft(
        role: 'tool',
        at: turn.kernel.now,
        text: result.text,
        media: result.media,
        toolCallId: plan.call.id,
        toolName: plan.toolName,
        isError: result.isError,
        effect: plan.wasInterrupted || result.isUnknown
            ? ToolEffect.unknown
            : result.wasExecuted
            ? ToolEffect.executed
            : ToolEffect.notExecuted,
        displayText: result.summary,
        displayData: {
          ..._detailsOf(result),
          // The model knows what it did itself, as with the memory.
          if (plan.skills case final before? when !result.isError)
            ...?_skillNews()?.learned(before: before),
        },
        turnId: turn.turnId,
      ),
    );
    turn.kernel.store.admissions.markToolFinished(
      turn.admissionId,
      plan.call.id,
    );
    if (plan.toolName == 'memory' && !result.isError) _rememberMemory();
    return id;
  }

  static bool _changesSkills(_Plan plan) =>
      const {'skill_manage', 'skill_hub'}.contains(plan.toolName);

  SkillNews? _skillNews() => SkillNews.of(
    _turn.kernel,
    session: _turn.session,
    agent: _turn.agent,
    by: _turn.by,
  );

  /// Details for the UI, unless they only repeat the text or are huge.
  static JsonMap _detailsOf(ToolResult result) {
    if (result.data.isEmpty) return const {};
    final encoded = canonicalJson(result.data);
    return encoded == result.text || encoded.length > 32000
        ? const {}
        : result.data;
  }

  /// The model knows what it wrote itself, so the next message need not
  /// announce it.
  void _rememberMemory() {
    final turn = _turn;
    final sessions = turn.kernel.store.sessions;
    if (sessions.frame(turn.sessionId).memoryDigest == null) return;
    sessions.setMemoryDigest(
      turn.sessionId,
      digestOf(
        turn.kernel.promptSources.memoryOf(
          turn.agent,
          audienceOf(turn.session, turn.by),
        ),
      ),
    );
  }

  List<TodoItem>? _knownTodos;

  void _announceTodos(int messageId) {
    final todos = _turn.kernel.store.sessions.frame(_turn.sessionId).todos;
    final known = _knownTodos ?? _turn.todosAtStart;
    if (_isSame(known, todos)) return;
    _knownTodos = todos;
    // Row ids grow within a session, across turns and restarts.
    _turn.feed.todos(todos, revision: messageId);
  }

  static bool _isSame(List<TodoItem> a, List<TodoItem> b) =>
      a.length == b.length &&
      a.indexed.every(
        (entry) =>
            entry.$2.id == b[entry.$1].id &&
            entry.$2.text == b[entry.$1].text &&
            entry.$2.status == b[entry.$1].status,
      );

  static bool _hasEffects(ToolMatch match) {
    try {
      return match.tool.riskOf(match.arguments).hasEffects;
    } on Object catch (error, stack) {
      _log.warning('No risk for ${match.tool.name}', error, stack);
      return true;
    }
  }

  static String _summaryOf(_Plan plan, Phrases say) => switch (plan.match) {
    final match? => callLine(match, say),
    null => plan.toolName,
  };
}

final class _Plan {
  _Plan(this.call, {this.match, this.miss, this.message = ''});

  final ToolCallPart call;
  final ToolMatch? match;
  final ToolMiss? miss;
  final String message;
  ToolResult? result;
  bool isOver = false;
  bool wasInterrupted = false;

  /// Those of the agent just before a tool that changes them.
  SkillLines? skills;

  /// The tool that runs, which `tool_call` only names.
  String get toolName => match?.tool.name ?? call.name;
}
