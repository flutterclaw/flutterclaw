import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../kernel/kernel.dart';
import 'accounting.dart';
import 'lease_keeper.dart';
import 'parts.dart';
import 'side_call.dart';
import 'small_window.dart';
import 'summary_text.dart';
import 'tokens.dart';

final Logger _log = Logger('fc.engine.compaction');

/// Lets models write the summaries of a [Compactor].
final class SummaryWriter {
  SummaryWriter(this._kernel);

  final Kernel _kernel;

  /// Models that failed to summarise, and when they may try again.
  final Map<ModelRef, Duration> _restingUntil = {};
  final Map<ModelRef, int> _timeouts = {};

  /// Never fails for lack of a model: then the summary is made by rules.
  Future<String> write({
    required String sessionId,
    required SummarySource source,
    required List<ModelRef> models,
    required int window,
    required LeaseKeeper lease,
    required CancelToken cancel,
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
    while (true) {
      final awake = [
        for (final model in sideModels(_kernel, models))
          if ((_restingUntil[model] ?? Duration.zero) <=
              _kernel.clock.elapsed())
            model,
      ];
      if (awake.isEmpty) {
        return fallbackSummary(source, maxChars: min(8000, window ~/ 2));
      }
      final token = lease.guard(cancel);
      try {
        final answer = await sideCall(
          _kernel,
          (token) => LlmRequest(
            models: awake,
            system: request.system,
            messages: [LlmMessage.user(request.source)],
            cancel: token,
            maxOutputTokens: budget * 2,
            pacing: CachePacing.oneShot,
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
        if (isUsableSummary(answer)) {
          _timeouts.remove(model);
          return redactSecrets(answer.message.text.trim());
        }
        _log.warning('The summary was not usable (${answer.finish.name})');
        _rest(model, LlmFailure.incompleteResponse);
      } on LlmException catch (error) {
        cancel.throwIfCancelled();
        _log.warning('A summary failed: ${error.failure.name}');
        for (final model in awake) {
          _rest(model, error.failure);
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
  void _rest(ModelRef model, LlmFailure failure) {
    var pause = const Duration(minutes: 10);
    if (failure == LlmFailure.timeout) {
      final count = _timeouts[model] = (_timeouts[model] ?? 0) + 1;
      pause = switch (count) {
        1 => const Duration(minutes: 1),
        2 => const Duration(minutes: 5),
        _ => const Duration(minutes: 15),
      };
    }
    _restingUntil[model] = _kernel.clock.elapsed() + pause;
  }
}
