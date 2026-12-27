import 'dart:async';

import 'package:logging/logging.dart';

import '../../api/channel.dart';
import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';

final Logger _log = Logger('fc.cron');

String cronNoticeId(String jobId) => 'cron-$jobId';

/// Shows a notification about [job]; it replaces the one before.
void showCronNotice(Kernel kernel, NoticeKind kind, CronJob job, String body) =>
    kernel.host.notifier.show(
      HostNotice(
        kind: kind,
        id: cronNoticeId(job.id),
        agentId: job.agentId,
        title: job.name,
        body: body,
        sessionId: job.lastSessionId,
      ),
    );

/// Says that a job was paused, also in the chat that gets its results: whoever
/// waits for them there would never learn why they stopped.
void tellCronFailure(Kernel kernel, CronJob job, String reason) {
  _log.warning('The job ${job.id} was paused.');
  showCronNotice(kernel, NoticeKind.failure, job, reason);
  if (job.deliver case final target?) {
    unawaited(
      kernel.deliveries.enqueue(
        OutgoingMessage(
          target: target,
          text: kernel.say('{name}: {text}', {
            'name': job.name,
            'text': reason,
          }),
        ),
        sessionId: job.lastSessionId,
      ),
    );
  }
}
