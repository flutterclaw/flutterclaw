import 'dart:convert';
import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/session.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../kernel/ports.dart';
import '../kernel/refuse.dart';
import '../store/subagent_store.dart';
import 'compaction_plan.dart' show cutBefore;
import 'parts.dart';
import 'silence.dart';
import 'subagent_end.dart';
import 'texts.dart';

/// The tasks of subagents in the store: how they get there, and what came out.
///
/// A subagent keeps its session when it gets another task. Which one it is at
/// and how long it may take is among the options of that session.
final class SubagentTasks {
  const SubagentTasks(this._kernel);

  static const String _round = 'subagent_round';
  static const String _limit = 'subagent_time_limit';
  static const String _pausedAt = 'subagent_time_paused_at';

  final Kernel _kernel;

  /// Gives [task] to a new session. Call it in a transaction, like [goOn].
  SubagentRow begin(
    SubagentTask task,
    ToolContext context,
    SessionRecord parent,
    DeliveryTarget? deliver,
  ) {
    final store = _kernel.store;
    final id = _kernel.randomId(12);
    final sessionId = _kernel.newSessionId();
    final agentId = task.agentId ?? parent.agentId;
    // Another agent works with its own files, model and projects.
    final isOwn = agentId == parent.agentId;
    final workspace = isOwn
        ? context.workspace
        : requireAgent(_kernel, agentId).workspace;
    store.sessions.create(
      NewSession(
        requestId: 'subagent:$id',
        agentId: agentId,
        source: SessionSource.subagent,
        title: _titleOf(task.goal),
        model: task.model ?? (isOwn ? parent.model : null),
        effort: isOwn ? parent.effort : null,
        workspace: workspace,
        projectId: isOwn ? parent.projectId : null,
        maxTurns: task.maxTurns,
        toolsets: task.toolsets?.toList(),
        parentId: parent.id,
      ),
      id: sessionId,
      agentId: agentId,
      workspace: workspace,
      principalId: Principal.system.id,
      now: _kernel.now,
    );
    final row = _rowOf(task, context, deliver, id: id, sessionId: sessionId);
    store.subagents.add(row);
    _setOptions(sessionId, {_limit: task.timeLimit?.inSeconds});
    _admit(row, task, agentId: agentId, round: 0);
    return row;
  }

  /// Gives [task] to the session of [known], which works for whoever asks now
  /// and with their rights.
  SubagentRow goOn(
    SubagentRow known,
    SubagentTask task,
    ToolContext context,
    SessionRecord parent,
    DeliveryTarget? deliver,
  ) {
    final store = _kernel.store;
    final session = store.sessions.require(known.sessionId);
    final row = _rowOf(
      task,
      context,
      deliver,
      id: known.id,
      sessionId: session.id,
    );
    store.subagents.restart(row);
    if (session.parentId != parent.id) {
      // It is deleted with the conversation that has its results.
      store.sessions.update(session.id, {
        'parent_session_id': parent.id,
        'root_session_id': parent.rootId ?? parent.id,
      });
    }
    if (task.model case final model?) {
      store.sessions.update(session.id, {'model': '$model'});
    }
    final round = _roundOf(session.id) + 1;
    _setOptions(session.id, {
      _round: round,
      _limit: task.timeLimit?.inSeconds,
      _pausedAt: null,
      'max_turns': task.maxTurns,
    });
    _admit(row, task, agentId: session.agentId, round: round);
    return row;
  }

  SubagentRow _rowOf(
    SubagentTask task,
    ToolContext context,
    DeliveryTarget? deliver, {
    required String id,
    required String sessionId,
  }) => SubagentRow(
    id: id,
    parentSessionId: context.sessionId!,
    parentTurnId: context.turnId,
    parentPrincipal: context.principal,
    deliver: deliver,
    sessionId: sessionId,
    goal: task.goal,
    status: 'queued',
    createdAt: _kernel.now,
  );

  void _admit(
    SubagentRow row,
    SubagentTask task, {
    required String agentId,
    required int round,
  }) => _kernel.store.admissions.admit(
    PromptSubmission(
      sessionId: row.sessionId,
      submissionId: _submissionOf(row.id, round),
      text: [
        task.goal.trim(),
        if (task.context.trim().isNotEmpty) 'Context:\n${task.context}',
      ].join('\n\n'),
      attachments: [
        for (final (index, image) in task.images.indexed)
          Attachment(
            id: 'task:${row.id}:$round:$index',
            name: image.name ?? 'image ${index + 1}',
            mimeType: image.mimeType,
            blob: image.blob,
          ),
      ],
    ),
    id: _kernel.randomId(),
    agentId: agentId,
    by: Principal.subagent(row.sessionId),
    epoch: _kernel.identity.authorityEpoch,
    now: _kernel.now,
    priority: PromptPriority.subagent,
  );

  static String _submissionOf(String id, int round) =>
      round == 0 ? 'task:$id' : 'task:$id:$round';

  static String _titleOf(String goal) {
    final line = goal.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.length <= 80 ? line : '${cutBefore(line, 79)}…';
  }

  int _roundOf(String sessionId) =>
      switch (_kernel.store.sessions.frame(sessionId).options[_round]) {
        final int round => round,
        _ => 0,
      };

  void _setOptions(String sessionId, Map<String, Object?> changes) {
    final options = {
      ..._kernel.store.sessions.frame(sessionId).options,
      ...changes,
    }..removeWhere((_, value) => value == null);
    _kernel.store.sessions.update(sessionId, {'options': jsonEncode(options)});
  }

  /// The submission that carries the result of the present task to the parent.
  /// Sending it again has no effect.
  String reportIdOf(SubagentRow row) => switch (_roundOf(row.sessionId)) {
    0 => '$reportPrefix${row.id}',
    final round => '$reportPrefix${row.id}:$round',
  };

  /// What the submissions of all reports begin with.
  static const String reportPrefix = 'subagent:';

  static bool isReport(String submissionId) =>
      submissionId.startsWith(reportPrefix);

  /// When its time is over. Null while it waits for its first step, and without
  /// a limit.
  DateTime? deadlineOf(SubagentRow row) {
    final options = _kernel.store.sessions.frame(row.sessionId).options;
    final seconds = options[_limit];
    if (seconds is! int) return null;
    return _firstOf(row)?.at
        .add(Duration(seconds: seconds + _pauseIn(options)));
  }

  /// The seconds of the present pause.
  int _pauseIn(Map<String, Object?> options) => switch (options[_pausedAt]) {
    final int since => max(0, _kernel.now.epochSeconds.floor() - since),
    _ => 0,
  };

  /// Stops the clock of a task, also for a process that comes later, until
  /// [resumeTime].
  void pauseTime(SubagentRow row) {
    final options = _kernel.store.sessions.frame(row.sessionId).options;
    if (options[_limit] is! int || options[_pausedAt] != null) return;
    _setOptions(row.sessionId, {_pausedAt: _kernel.now.epochSeconds.floor()});
  }

  void resumeTime(SubagentRow row) {
    final options = _kernel.store.sessions.frame(row.sessionId).options;
    final seconds = options[_limit];
    if (seconds is! int || options[_pausedAt] == null) return;
    _setOptions(row.sessionId, {
      _limit: seconds + _pauseIn(options),
      _pausedAt: null,
    });
  }

  /// The message with which the present task began.
  MessageRecord? _firstOf(SubagentRow row) {
    final store = _kernel.store;
    final admission = store.admissions.findSubmission(
      sessionId: row.sessionId,
      submissionId: _submissionOf(row.id, _roundOf(row.sessionId)),
      principalId: Principal.subagent(row.sessionId).id,
    );
    final turnId = admission == null
        ? null
        : store.admissions.turnIdOf(admission.id);
    return turnId == null
        ? null
        : store.messages.ofTurn(row.sessionId, turnId).firstOrNull?.message;
  }

  /// The messages of the present task.
  List<MessageRecord> _saidIn(SubagentRow row) {
    final first = _firstOf(row);
    return [
      if (first != null)
        for (final said in _kernel.store.messages.history(row.sessionId))
          if (said.message.id >= first.id) said.message,
    ];
  }

  /// Why [row] ended as it did, or null when it did its work. [isNews] tells
  /// whether this is the report to whoever gave it the task, and [isLast] that
  /// they must not try again.
  String? endingOf(
    SubagentRow row, {
    required bool isNews,
    bool isLast = false,
  }) => subagentEnding(
    row.status,
    _saidIn(row),
    isNews: isNews,
    isLast: isLast,
    wasOutOfTime: switch (deadlineOf(row)) {
      final deadline? => !_kernel.now.isBefore(deadline),
      null => false,
    },
  );

  /// The latest thing it said about its present task. Why a turn failed is not
  /// in it: [endingOf] tells it.
  String resultOf(SubagentRow row) {
    final last = _saidIn(row)
        .where(
          (message) =>
              message.role == 'assistant' &&
              message.text.trim().isNotEmpty &&
              !DisplayKind.notForModel.contains(message.displayKind),
        )
        .lastOrNull;
    if (last == null) return '';
    final heard = readSilence(last.text, SilenceRule.chat);
    return heard.isSilent ? '' : heard.text;
  }
}
