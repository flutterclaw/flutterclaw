import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show LlmFailure;
import 'package:meta/meta.dart';

import '../../api/event.dart';
import '../../api/model_trouble.dart';
import '../../api/session.dart';
import '../../engine/texts.dart' show DisplayKind;
import '../../kernel/kernel.dart';

/// How a run ended.
@immutable
final class CronResult {
  const CronResult(
    this.status, {
    this.text = '',
    this.heldBack = '',
    this.error,
    this.canRetry = false,
    this.isConnection = false,
    this.isOutage = false,
    this.isCutOff = false,
    this.isTooLong = false,
    this.retryAfter,
  });

  CronResult.stopped(Phrases say)
    : this(interrupted, error: say('The run was stopped.'));

  /// Nobody has stopped it: the app was closed, or the phone had to cool down.
  CronResult.cutOff(Phrases say, {bool isTooHot = false})
    : this(
        interrupted,
        error: isTooHot
            ? say(
                'The phone was too hot, so the run was cut short. Part of it may '
                'be done.',
              )
            : say('The app was closed while it ran. Part of it may be done.'),
        isCutOff: true,
      );

  /// Reads the end of a turn. One that was interrupted says why only in its
  /// chat, see [CronResult.cutShort].
  factory CronResult.ofTurn(TurnCompleted turn, Phrases say, {String? zone}) =>
      switch (turn.status) {
        TurnStatus.complete when turn.isSilent => const CronResult(silent),
        TurnStatus.complete => CronResult.ofAnswer(turn.text),
        TurnStatus.interrupted => CronResult.stopped(say),
        TurnStatus.error => CronResult._failed(
          turn.failure?.failure,
          error: switch (turn.failure) {
            final failure? => modelTrouble(
              failure,
              say,
              time: (now: turn.at, zone: zone),
            ),
            null => say('The run failed.'),
          },
          hasAnswer: turn.usage.calls > 0,
          retryAfter: turn.failure?.retryAfter,
        ),
      };

  /// Reads how the turn [turnId] of [sessionId] failed while nobody listened.
  factory CronResult.ofFailedTurn(
    Kernel kernel,
    String sessionId,
    String? turnId,
  ) {
    final rows = _rowsOf(kernel, sessionId, turnId);
    final note = _noteIn(rows);
    return CronResult._failed(
      LlmFailure.values.asNameMap()[note?.displayData.str('failure')],
      error: note == null
          ? kernel.say('The run failed.')
          : storedTrouble(note, kernel.say, time: kernel.time),
      hasAnswer:
          note == null ||
          rows.any(
            (row) =>
                row.role == 'assistant' &&
                row.displayKind != DisplayKind.failedTurn,
          ),
    );
  }

  /// Reads why the turn [turnId] of [sessionId] was interrupted.
  factory CronResult.cutShort(
    Kernel kernel,
    String sessionId,
    String? turnId,
  ) => switch (_noteIn(_rowsOf(kernel, sessionId, turnId))?.displayData) {
    final data? when data.str('failure') == 'interrupted' => CronResult.cutOff(
      kernel.say,
      isTooHot: data.str('cause') == 'thermal',
    ),
    _ => CronResult.stopped(kernel.say),
  };

  CronResult._failed(
    LlmFailure? failure, {
    required String error,
    required bool hasAnswer,
    Duration? retryAfter,
  }) : this(
         failed,
         error: error,
         canRetry: !needsUser(failure),
         isConnection: !hasAnswer && _ofConnection.contains(failure),
         isOutage:
             !hasAnswer &&
             (_ofConnection.contains(failure) ||
                 _passing.contains(failure) ||
                 // What may be spent in a month comes back by itself.
                 failure == LlmFailure.billing && retryAfter != null),
         isTooLong: _ofSize.contains(failure),
         retryAfter: retryAfter,
       );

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

  /// What a silent run has said beside the sign for it. Nobody is sent it; the
  /// history of the routine shows it.
  final String heldBack;
  final String? error;
  final bool canRetry;

  /// Nothing was reached, which says something about the network and nothing
  /// about the job.
  final bool isConnection;

  /// The provider had no answer for anybody: it was not reached, was too busy,
  /// or its limit was used up. Not so when a model has answered before: the run
  /// may have done something, and a task that is too large would begin again for
  /// ever.
  final bool isOutage;

  /// It was interrupted, and not by the user.
  final bool isCutOff;

  /// The chat of the run is too long to go on in.
  final bool isTooLong;

  /// How long the provider wants to be left alone.
  final Duration? retryAfter;

  static const Set<LlmFailure?> _ofConnection = {
    LlmFailure.network,
    LlmFailure.tls,
  };
  static const Set<LlmFailure?> _passing = {
    LlmFailure.overloaded,
    LlmFailure.serverError,
    LlmFailure.timeout,
    LlmFailure.rateLimit,
    LlmFailure.upstreamRateLimit,
  };
  static const Set<LlmFailure?> _ofSize = {
    LlmFailure.contextOverflow,
    LlmFailure.payloadTooLarge,
    LlmFailure.imageTooLarge,
    LlmFailure.imageCorrupt,
  };

  /// The same failure, for a run that cannot go on where it was.
  CronResult get notAgain => CronResult(status, text: text, error: error);

  bool get isFailure => status == failed;
  bool get isSuccess => status == ok || status == silent;

  static List<MessageRecord> _rowsOf(
    Kernel kernel,
    String sessionId,
    String? turnId,
  ) => [
    if (turnId != null)
      for (final row in kernel.store.messages.ofTurn(sessionId, turnId))
        row.message,
  ];

  /// What says why a turn has no answer.
  static MessageRecord? _noteIn(List<MessageRecord> rows) =>
      rows.where((row) => row.displayKind == DisplayKind.failedTurn).lastOrNull;
}
