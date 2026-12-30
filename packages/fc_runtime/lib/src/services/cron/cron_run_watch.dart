import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show LlmFailure;
import 'package:meta/meta.dart';

import '../../api/event.dart';
import '../../api/model_trouble.dart';
import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../../engine/subagent_tasks.dart';
import '../../kernel/kernel.dart';

/// How a run ended.
@immutable
final class CronResult {
  const CronResult(
    this.status, {
    this.text = '',
    this.error,
    this.canRetry = false,
    this.isConnection = false,
  });

  CronResult.stopped(Phrases say)
    : this(interrupted, error: say('The run was stopped.'));

  /// Reads the end of a turn.
  factory CronResult.ofTurn(TurnCompleted turn, Phrases say) =>
      switch (turn.status) {
        TurnStatus.complete when turn.isSilent => const CronResult(silent),
        TurnStatus.complete => CronResult.ofAnswer(turn.text),
        TurnStatus.interrupted => CronResult.stopped(say),
        TurnStatus.error => CronResult(
          failed,
          error: switch (turn.failure) {
            final failure? => modelTrouble(failure, say),
            null => say('The run failed.'),
          },
          canRetry: !needsUser(turn.failure?.failure),
          isConnection:
              turn.usage.calls == 0 &&
              _ofConnection.contains(turn.failure?.failure),
        ),
      };

  /// Reads what a finished run has answered.
  factory CronResult.ofAnswer(String text) {
    final start = text.trimLeft();
    return start.startsWith(failureToken)
        ? CronResult(failed, error: start.substring(failureToken.length).trim())
        : CronResult(ok, text: text);
  }

  static const String ok = 'ok';
  static const String silent = 'silent';
  static const String failed = 'error';
  static const String interrupted = 'interrupted';
  static const String missed = 'missed';

  /// Hermes' sign that a run which produced an answer still failed.
  static const String failureToken = '[CRON_FAILURE]';

  /// `ok`, `silent`, `error`, `interrupted` or `missed`.
  final String status;
  final String text;
  final String? error;
  final bool canRetry;

  /// Nothing was reached, which says something about the network and nothing
  /// about the job. Not so when a model has answered before the connection was
  /// lost: the run may have done something, which must not repeat without end.
  final bool isConnection;

  static const Set<LlmFailure?> _ofConnection = {
    LlmFailure.network,
    LlmFailure.tls,
  };

  bool get isFailure => status == failed;
  bool get isSuccess => status == ok || status == silent;
}

/// Waits for the end of one run: of its turn or, when that gave work to helpers,
/// of the turn that reads the last of their results.
///
/// Listening starts with the constructor, before the prompt is submitted: a
/// short turn may be over before `submit` returns.
final class CronRunWatch {
  CronRunWatch(this._kernel, {required this.sessionId, required this.runId}) {
    _subscription = _kernel.events.stream.listen(_onEvent);
  }

  final Kernel _kernel;
  final String sessionId;

  /// Also the submission id of the prompt.
  final String runId;

  final Completer<CronResult> _result = Completer();
  late final StreamSubscription<RuntimeEvent> _subscription;
  bool _isAdmitted = false;

  /// Whether a turn has ended whose helpers still work.
  bool _isWaiting = false;

  /// Never completes when [close] is called first.
  Future<CronResult> get result => _result.future;

  /// Call when the prompt was admitted. Ends the wait if it is already over.
  void admitted() {
    _isAdmitted = true;
    _check();
  }

  void _onEvent(RuntimeEvent event) {
    if (event.sessionId != sessionId) return;
    switch (event) {
      case TurnCompleted(:final submissionId)
          when submissionId == runId ||
              submissionId.startsWith(SubagentTasks.reportPrefix):
        final result = CronResult.ofTurn(event, _kernel.say);
        _isWaiting = result.isSuccess && _kernel.subagents.isAwaited(sessionId);
        if (!_isWaiting) _complete(result);
      case SessionMutated(session: null):
        _complete(
          CronResult(
            CronResult.interrupted,
            error: _kernel.say('The chat was deleted.'),
          ),
        );
      case SessionStateChanged() || SubagentChanged() when _isAdmitted:
        _check();
      default:
        break;
    }
  }

  /// Notices prompts that ended without a turn, because somebody took them out
  /// of the queue, and helpers that were stopped, which report nothing.
  void _check() {
    if (_result.isCompleted) return;
    if (_isWaiting) {
      if (!_kernel.subagents.isAwaited(sessionId)) stopped();
      return;
    }
    final settled = settledResult(_kernel, sessionId: sessionId, runId: runId);
    if (settled != null) _complete(settled);
  }

  /// Ends the wait for a run that somebody stopped.
  void stopped() => _complete(CronResult.stopped(_kernel.say));

  void _complete(CronResult result) {
    if (_result.isCompleted) return;
    _result.complete(result);
    close();
  }

  void close() => unawaited(_subscription.cancel());

  /// What the store says about the prompt of a run; null while it is waiting
  /// or running.
  static CronResult? settledResult(
    Kernel kernel, {
    required String sessionId,
    required String runId,
  }) {
    final admission = kernel.prompts.findSubmission(
      sessionId: sessionId,
      submissionId: runId,
      by: Principal.system,
    );
    return switch (admission) {
      null => CronResult.stopped(kernel.say),
      Admission(status: AdmissionStatus.queued || AdmissionStatus.started) =>
        null,
      Admission(status: AdmissionStatus.unknown) => CronResult(
        CronResult.interrupted,
        error: kernel.say('The app was closed while a tool was working.'),
      ),
      Admission(outcome: AdmissionOutcome.completed)
          when kernel.subagents.isAwaited(sessionId) =>
        null,
      // The last turn may be a later one, about what a helper reported.
      Admission(outcome: AdmissionOutcome.completed) => _ended(
        kernel,
        sessionId,
        kernel.store.admissions.lastOutcomeOf(sessionId),
      ),
      Admission(:final outcome) => _ended(kernel, sessionId, outcome),
    };
  }

  static CronResult _ended(
    Kernel kernel,
    String sessionId,
    AdmissionOutcome? outcome,
  ) => switch (outcome) {
    AdmissionOutcome.completed => _stored(kernel, sessionId),
    AdmissionOutcome.failed => CronResult(
      CronResult.failed,
      error: kernel.say('The run failed.'),
      canRetry: true,
    ),
    _ => CronResult.stopped(kernel.say),
  };

  static CronResult _stored(Kernel kernel, String sessionId) {
    final messages = kernel.sessions
        .messages(kernel.sessions.resolve(sessionId), const MessageQuery())
        .messages;
    final reply = messages
        .where((message) => message.role == 'assistant')
        .lastOrNull;
    final text = reply?.text ?? '';
    return const {'', '[SILENT]'}.contains(text.trim())
        ? const CronResult(CronResult.silent)
        : CronResult.ofAnswer(text);
  }
}
