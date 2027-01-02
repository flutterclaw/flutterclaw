import 'package:fc_core/fc_core.dart';

import '../../api/channel.dart';
import '../../api/cron.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import 'cron_result.dart';

/// The answers of runs that their messenger does not have: what is wrong, and
/// sending them again. What became of an answer stands at it in its chat, where
/// `AnswerFate` writes it. Whatever else a run has sent is not its result.
final class UnsentAnswers {
  const UnsentAnswers(this._kernel);

  final Kernel _kernel;

  UnsentAnswer? of(CronRun run) {
    final CronRun(:status, :sessionId, :startedAt) = run;
    if (status != CronResult.ok || sessionId == null) return null;
    return read(_kernel, sessionId, since: startedAt ?? run.scheduledFor);
  }

  /// The same while the end of the run is not stored yet.
  static UnsentAnswer? read(
    Kernel kernel,
    String sessionId, {
    required DateTime since,
  }) {
    final fate = kernel.store.messages.undelivered(sessionId, since: since);
    return switch (fate) {
      {'channel': final String channel, 'status': final String status} =>
        UnsentAnswer(
          channel: channel,
          status:
              DeliveryStatus.values.asNameMap()[status] ??
              DeliveryStatus.pending,
          reason: fate.str('reason'),
        ),
      _ => null,
    };
  }

  /// The last good run of [job], unless another one came after it.
  CronRun? _lastOf(CronJob job) => switch (job.lastSessionId) {
    final id? when job.lastStatus == CronResult.ok => _kernel.store.cron.runIn(
      id,
    ),
    _ => null,
  };

  UnsentAnswer? lastOf(CronJob job) => switch (_lastOf(job)) {
    final run? => of(run),
    null => null,
  };

  Future<void> sendAgain(CronJob job) async {
    final sessionId = _lastOf(job)?.sessionId;
    final unsent = [
      if (sessionId != null)
        for (final delivery in _kernel.deliveries.open)
          if (delivery.sessionId == sessionId && delivery.admissionId != null)
            delivery,
    ];
    if (unsent.isEmpty) throw notFound('id', 'There is nothing to send.');
    for (final delivery in unsent) {
      await _kernel.deliveries.retry(delivery.id);
    }
  }
}
