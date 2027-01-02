import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../kernel/kernel.dart';
import 'accounting.dart';
import 'lease_keeper.dart';
import 'parts.dart';
import 'read_summary.dart';
import 'side_call.dart';
import 'small_window.dart';
import 'summary_text.dart';
import 'tokens.dart';

final Logger _log = Logger('fc.engine.compaction');

/// Why a model is left alone, and until when.
typedef _Rest = ({Duration until, int failures, LlmException reason});

/// Lets models write the summaries of a [Compactor].
final class SummaryWriter {
  SummaryWriter(this._kernel);

  final Kernel _kernel;

  final Map<ModelRef, _Rest> _rests = {};

  /// Why none of [models] can be asked now; null when one can. With
  /// [hasAnswered] a provider has just been reached, so those that could not be
  /// reached count as awake.
  LlmException? restingFor(List<ModelRef> models, {bool hasAnswered = false}) {
    final all = sideModels(_kernel, models);
    if (_awake(all, hasAnswered: hasAnswered).isNotEmpty) return null;
    final reasons = [for (final model in all) ?_rests[model]?.reason];
    return reasons.where((reason) => !isOutOfReach(reason)).firstOrNull ??
        reasons.firstOrNull ??
        _noModel;
  }

  /// Whether nobody was reached. Then there is no answer to make room for
  /// either.
  static bool isOutOfReach(LlmException error) =>
      error.failure == LlmFailure.network || error.failure == LlmFailure.tls;

  static const LlmException _noModel = LlmException(
    LlmFailure.notConfigured,
    'No model is set up.',
  );

  List<ModelRef> _awake(List<ModelRef> all, {required bool hasAnswered}) {
    final now = _kernel.clock.elapsed();
    bool rests(ModelRef model) => switch (_rests[model]) {
      final rest? =>
        rest.until > now && !(hasAnswered && isOutOfReach(rest.reason)),
      null => false,
    };
    return [
      for (final model in all)
        if (!rests(model)) model,
    ];
  }

  /// Throws the [LlmException] of the last model that was asked, or why none
  /// could be. [skipsRest] is for a user who asks for it now.
  Future<String> write({
    required String sessionId,
    required SummarySource source,
    required List<ModelRef> models,
    required int window,
    required LeaseKeeper lease,
    required CancelToken cancel,
    bool hasAnswered = false,
    bool skipsRest = false,
  }) async {
    final isSmall = isSmallWindow(window);
    final budget = min(
      (estimateRows(source.rows) * 0.2).round().clamp(2000, 10000),
      max(500, window ~/ 10),
    );
    final request = summaryRequest(
      source,
      budget: budget,
      maxChars: min(160000, isSmall ? window : window * 2),
      isSmall: isSmall,
    );
    final all = sideModels(_kernel, models);
    final failed = <ModelRef>{};
    var thinks = mayThink(_kernel, all);
    while (true) {
      final awake = [
        for (final model
            in skipsRest ? all : _awake(all, hasAnswered: hasAnswered))
          if (!failed.contains(model)) model,
      ];
      if (awake.isEmpty) {
        throw failed.isEmpty
            ? restingFor(models) ?? _noModel
            : _rests[failed.last]!.reason;
      }
      final token = lease.guard(cancel);
      try {
        final answer = await sideCall(
          _kernel,
          (token) => sideRequest(
            _kernel,
            models: awake,
            system: request.system,
            message: LlmMessage.user(request.source),
            cancel: token,
            answer: budget * 2,
            thinks: thinks,
            purpose: LlmPurpose.compaction,
          ),
          cancel: token,
          total: _kernel.turns.timings.summaryTotal,
          silence: _kernel.turns.timings.summarySilence,
        );
        _kernel.store.transaction(
          () => bookUsage(
            _kernel,
            sessionId: sessionId,
            model: answer.model,
            usage: answer.usage,
          ),
        );
        final model = awake.contains(answer.model) ? answer.model : awake.first;
        if (readSummary(answer) case final summary?) {
          _rests.remove(model);
          return redactForReading(summary);
        }
        if (!thinks &&
            answer.finish == LlmFinish.length &&
            answer.message.text.trim().isEmpty) {
          // Nobody knew that it thinks, and that took all the room.
          thinks = true;
          continue;
        }
        _log.warning('The summary was not usable (${answer.finish.name})');
        failed.add(model);
        _rest(
          model,
          const LlmException(
            LlmFailure.incompleteResponse,
            'The model did not write a summary.',
          ),
        );
      } on LlmException catch (error) {
        cancel.throwIfCancelled();
        _log.warning('A summary failed: ${error.failure.name}');
        final reason = _kernel.host.status.isOnline
            ? error
            : LlmException(LlmFailure.network, error.message);
        failed.addAll(awake);
        for (final model in awake) {
          _rest(model, reason);
        }
      } on CancelledException {
        cancel.throwIfCancelled();
        await lease.take(cancel); // The system put us to sleep. Start again.
      } finally {
        lease.unguard(token);
      }
    }
  }

  /// A model that cannot summarise is left alone for a while, or every message
  /// would wait for it again.
  void _rest(ModelRef model, LlmException reason) {
    // A lost connection says nothing about the model, so it does not make the
    // pauses longer.
    final failures =
        (_rests[model]?.failures ?? 0) + (isOutOfReach(reason) ? 0 : 1);
    final pause = switch (reason.failure) {
      LlmFailure.network || LlmFailure.tls => const Duration(minutes: 1),
      LlmFailure.timeout ||
      LlmFailure.overloaded ||
      LlmFailure.serverError ||
      LlmFailure.rateLimit ||
      LlmFailure.upstreamRateLimit => switch (failures) {
        1 => const Duration(minutes: 1),
        2 => const Duration(minutes: 5),
        _ => const Duration(minutes: 15),
      },
      _ => const Duration(minutes: 10),
    };
    _rests[model] = (
      until: _kernel.clock.elapsed() + pause,
      failures: failures,
      reason: reason,
    );
  }
}
