import 'dart:async';

import 'package:logging/logging.dart';

import '../../api/channel.dart';
import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../../tools/policy/session_state.dart' show hasReadStrangers;
import '../delivery/owners_chat.dart';

final Logger _log = Logger('fc.cron');

String cronNoticeId(String jobId) => 'cron-$jobId';

/// That something else has switched a job on or off, next to its last result.
String cronStateNoticeId(String jobId) => '${cronNoticeId(jobId)}#state';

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

/// Says that the run in [sessionId] has paused [job] or turned it on again, if
/// that run belongs to another job and has read what others wrote. A page can be
/// behind it then, and a reminder that stays away is noticed by nobody.
void tellSwitchedByRun(Kernel kernel, CronJob job, String sessionId) {
  final own = kernel.store.cron.jobOf(sessionId);
  if (own == null || own == job.id || !hasReadStrangers(kernel, sessionId)) {
    return;
  }
  final name = {'name': kernel.store.cron.find(own)?.name ?? ''};
  kernel.host.notifier.show(
    HostNotice(
      kind: NoticeKind.routine,
      id: cronStateNoticeId(job.id),
      agentId: job.agentId,
      title: job.name,
      body: job.state == CronJobState.paused
          ? kernel.say(
              'The routine “{name}” paused this one after reading what others '
              'wrote. If you did not want that, turn it on again.',
              name,
            )
          : kernel.say(
              'The routine “{name}” turned this one on after reading what '
              'others wrote. If you did not want that, pause it.',
              name,
            ),
    ),
  );
}

/// Whether the results of [job] go to a chat that the owner chose. Whoever may
/// write to an agent can make routines for their own chat, which is no word of
/// the owner.
bool goesWhereOwnerChose(Kernel kernel, CronJob job) {
  final target = job.deliver;
  if (target == null) return false;
  final origin = switch (job.originSessionId) {
    final id? => kernel.sessions.find(id),
    null => null,
  };
  return origin == null
      ? job.lastChange?.by != '${target.channel}:${target.chatId}'
      : origin.source != target.channel || origin.chatId != target.chatId;
}

/// That something is wrong with [job], for the chat that waits for its results:
/// nobody there would learn why nothing comes. Null when there is none. What the
/// [reason] is matters to nobody but the owner.
OutgoingMessage? failureMessage(Kernel kernel, CronJob job, String reason) {
  final target = job.deliver;
  if (target == null) return null;
  final name = {'name': job.name};
  return OutgoingMessage(
    target: target,
    text: isOwnersTarget(kernel, target)
        ? kernel.say('{name}: {text}', {...name, 'text': reason})
        : job.state == CronJobState.paused
        ? kernel.say('{name} does not work and is paused.', name)
        : kernel.say('{name} did not work this time.', name),
    isApproved: goesWhereOwnerChose(kernel, job),
  );
}

/// Says that a job was paused, also in the chat that gets its results.
void tellCronFailure(Kernel kernel, CronJob job, String reason) {
  _log.warning('The job ${job.id} was paused.');
  showCronNotice(kernel, NoticeKind.failure, job, reason);
  if (failureMessage(kernel, job, reason) case final message?) {
    unawaited(kernel.deliveries.enqueue(message, sessionId: job.lastSessionId));
  }
}
