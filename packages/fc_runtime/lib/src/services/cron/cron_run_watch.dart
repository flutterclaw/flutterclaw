import 'dart:async';

import '../../api/event.dart';
import '../../api/principal.dart';
import '../../api/prompt.dart';
import '../../api/session.dart';
import '../../engine/silence.dart';
import '../../engine/subagent_tasks.dart';
import '../../kernel/kernel.dart';
import 'cron_result.dart';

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
        final result = event.status == TurnStatus.interrupted
            ? CronResult.cutShort(_kernel, sessionId, event.turnId)
            : event.isSilent
            ? _silent(event)
            : CronResult.ofTurn(event, _kernel.say, zone: _kernel.time.zone);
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
      Admission(status: AdmissionStatus.unknown) => CronResult.cutOff(
        kernel.say,
      ),
      Admission(outcome: AdmissionOutcome.completed)
          when kernel.subagents.isAwaited(sessionId) =>
        null,
      // The last turn may be a later one, about what a helper reported.
      Admission(outcome: AdmissionOutcome.completed) => _ended(
        kernel,
        kernel.store.admissions.lastEndedIn(sessionId) ?? admission,
      ),
      _ => _ended(kernel, admission),
    };
  }

  static CronResult _ended(Kernel kernel, Admission admission) {
    final sessionId = admission.sessionId;
    String? turn() => kernel.store.admissions.turnIdOf(admission.id);
    return switch (admission.outcome) {
      AdmissionOutcome.completed => _stored(kernel, sessionId),
      AdmissionOutcome.failed => CronResult.ofFailedTurn(
        kernel,
        sessionId,
        turn(),
      ),
      AdmissionOutcome.interrupted => CronResult.cutShort(
        kernel,
        sessionId,
        turn(),
      ),
      _ => CronResult.stopped(kernel.say),
    };
  }

  static CronResult _stored(Kernel kernel, String sessionId) {
    final messages = kernel.sessions
        .messages(kernel.sessions.resolve(sessionId), const MessageQuery())
        .messages;
    final reply = messages
        .where((message) => message.role == 'assistant')
        .lastOrNull;
    return _heard(reply?.text ?? '');
  }

  CronResult _silent(TurnCompleted event) {
    final reply = switch (event.replyMessageId) {
      final id? => _kernel.store.messages.find(sessionId, id),
      null => null,
    };
    return _heard(reply?.text ?? '');
  }

  static CronResult _heard(String answer) {
    final heard = readSilence(answer, SilenceRule.unattended);
    return heard.isSilent || heard.text.trim().isEmpty
        ? CronResult(CronResult.silent, heldBack: heard.text)
        : CronResult.ofAnswer(heard.text);
  }
}
