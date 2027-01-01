import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../shared/text.dart';
import 'cron_notices.dart';
import 'cron_outcome.dart';
import 'cron_result.dart';
import 'cron_trouble.dart';

/// What the user has to hear about a run that has no answer: in the app, and in
/// the chat that waits for the answer.
///
/// What is going to be tried again in a moment is no news. Neither is a provider
/// that is still out of reach: that says nothing about the routine, and it goes
/// on by itself.
final class CronNews {
  const CronNews._(this._text, {this.isForChat = false, this.isOutage = false});

  factory CronNews.of(
    Kernel kernel,
    CronJob job,
    CronRun run,
    CronResult result,
    CronSettlement settled,
  ) {
    final say = kernel.say;
    final reason = switch (result.error?.trim()) {
      final error? when error.isNotEmpty => error,
      _ => say('The run failed.'),
    };
    if (settled.pauseReason case final pause?) {
      return CronNews._(joinSentences([pause, reason]), isForChat: true);
    }
    if (result.isCutOff) return CronNews._(reason, isForChat: true);
    if (!result.isFailure) return _none;
    final trouble = settled.trouble;
    if (run.isManual || trouble == null) {
      return CronNews._(reason, isForChat: true);
    }
    final next = settled.job.nextRunAt;
    if (settled.isRetry &&
        next != null &&
        next.difference(kernel.now) <= cronRetryDelays.last) {
      return _none;
    }
    if (!result.isOutage && !settled.isRetry) {
      final told = trouble.told;
      return CronNews._(
        reason,
        // What happens can happen often, and the chat knows by then.
        isForChat: told == null || told != reason && job.schedule is! RunWhen,
      );
    }
    // Nobody hears again of what had started this run.
    final isLost = job.schedule is RunWhen && !settled.isRetry;
    if (!isLost &&
        (trouble.isOutageTold ||
            next != null &&
                next.difference(trouble.since) < cronRetryDelays.last)) {
      return _none;
    }
    return CronNews._(
      joinSentences([
        reason,
        isLost
            ? say('What started the routine was not dealt with.')
            : say('The routine goes on by itself.'),
      ]),
      isForChat: true,
      isOutage: true,
    );
  }

  static const CronNews _none = CronNews._(null);

  final String? _text;
  final bool isForChat;

  /// Whether it is about a provider and not about the routine.
  final bool isOutage;

  /// [trouble] with what the user knows now.
  CronTrouble? noted(CronTrouble? trouble) => _text == null
      ? trouble
      : isOutage
      ? trouble?.copyWith(isOutageTold: true)
      : isForChat
      ? trouble?.copyWith(told: _text)
      : trouble;

  /// Puts the message for the chat of [job] with those that wait to be sent. In
  /// the transaction that ends the run, so that it is neither lost nor sent
  /// twice.
  void send(Kernel kernel, CronJob job) {
    if (_text case final text? when isForChat) {
      if (failureMessage(kernel, job, text) case final message?) {
        kernel.deliveries.enqueueNow(message, sessionId: job.lastSessionId);
      }
    }
  }

  /// Shows it on the phone and lets the message go.
  void show(Kernel kernel, CronJob job) {
    final text = _text;
    if (text == null) return;
    showCronNotice(kernel, NoticeKind.failure, job, shorten(text, 500));
    if (isForChat && job.deliver != null) kernel.deliveries.flush();
  }
}
