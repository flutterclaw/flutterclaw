import 'dart:async';

import 'package:logging/logging.dart';

import '../../api/channel.dart';
import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../../tools/agent/routine_names.dart';
import '../../tools/policy/session_state.dart' show hasReadStrangers;
import '../delivery/owners_chat.dart';

final Logger _log = Logger('fc.cron');

String cronNoticeId(String jobId) => 'cron-$jobId';

/// That something else has switched a job on or off, next to its last result.
String cronStateNoticeId(String jobId) => '${cronNoticeId(jobId)}#state';

/// That a job may not use what it needs, next to its result.
String cronMissingNoticeId(String jobId) => '${cronNoticeId(jobId)}#missing';

/// That the result of a job did not reach its chat.
String cronUnsentNoticeId(String jobId) => '${cronNoticeId(jobId)}#unsent';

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

/// The message for the chat of the owner that [job] was refused [tools], or null
/// when its results go elsewhere.
OutgoingMessage? missingMessage(
  Kernel kernel,
  CronJob job,
  List<String> tools,
) {
  final target = job.deliver;
  if (target == null || !isOwnersTarget(kernel, target)) return null;
  return OutgoingMessage(
    target: target,
    text: kernel.say(
      '{name} needs your OK to use: {tools}. Allow it on the page of the routine '
      'in the app, or write to me that it may.',
      {'name': job.name, 'tools': _wordsFor(kernel, tools)},
    ),
    isApproved: goesWhereOwnerChose(kernel, job),
  );
}

/// The same as a notification, which opens the page of the routine.
void showMissing(Kernel kernel, CronJob job, List<String> tools) =>
    kernel.host.notifier.show(
      HostNotice(
        kind: NoticeKind.failure,
        id: cronMissingNoticeId(job.id),
        agentId: job.agentId,
        title: job.name,
        body: kernel.say(
          'It needs your OK to use: {tools}. Tap here to allow it.',
          {'tools': _wordsFor(kernel, tools)},
        ),
      ),
    );

String _wordsFor(Kernel kernel, List<String> tools) => kernel.say.list([
  for (final tool in tools) RoutineNames.wordFor(tool, kernel.say),
]);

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
/// nobody there would learn why nothing comes. Null when there is none. Only the
/// owner reads the [reason] and the name, which often is the beginning of the
/// task.
OutgoingMessage? failureMessage(Kernel kernel, CronJob job, String reason) {
  final target = job.deliver;
  if (target == null) return null;
  return OutgoingMessage(
    target: target,
    text: isOwnersTarget(kernel, target)
        ? kernel.say('{name}: {text}', {'name': job.name, 'text': reason})
        : job.state == CronJobState.paused
        ? kernel.say(
            'What was planned for this chat does not work and is paused.',
          )
        : kernel.say(
            'A message that was planned for this chat did not come this time.',
          ),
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
