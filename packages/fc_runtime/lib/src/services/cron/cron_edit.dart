import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../../api/principal.dart';
import '../../api/refusal.dart';
import '../../kernel/refuse.dart';
import '../shared/text.dart';
import 'schedule_times.dart';

/// The job somebody asked for. Refuses what could never run.
CronJob jobOfDraft(
  CronDraft draft, {
  required String id,
  required String agentId,
  required DateTime now,
  required ScheduleTimes times,
  required Principal by,
}) {
  final prompt = _checkedPrompt(draft.prompt);
  _checkLimit(draft.repeatLimit);
  times.check(draft.schedule, now: now);
  final name = draft.name?.trim() ?? '';
  return CronJob(
    id: id,
    agentId: agentId,
    name: _nameOf(name.isEmpty ? prompt : name),
    prompt: prompt,
    schedule: draft.schedule,
    createdAt: now,
    deliver: draft.deliver,
    model: draft.model,
    effort: draft.effort,
    toolsets: draft.toolsets,
    skills: draft.skills,
    repeatLimit: draft.repeatLimit,
    nextRunAt: times.next(draft.schedule, after: now, anchor: now),
    originSessionId: draft.originSessionId,
    lastChange: _changeBy(by, now),
  );
}

/// The settings of [edited] on top of [current], whose counters stay.
/// `startsOver` is true when earlier failures no longer say anything.
({CronJob job, bool startsOver}) editJob(
  CronJob current,
  CronJob edited, {
  required DateTime now,
  required ScheduleTimes times,
  required Principal by,
}) {
  if (edited.revision != current.revision) {
    throw RuntimeRefusal(
      RefusalReason.revisionConflict,
      revision: current.revision,
      detail: 'The job was changed by somebody else.',
    );
  }
  final prompt = _checkedPrompt(edited.prompt);
  _checkLimit(edited.repeatLimit);
  final isActive = edited.state == CronJobState.active;
  final startsOver =
      isActive && current.state != CronJobState.active ||
      canonicalJson(edited.schedule.toJson()) !=
          canonicalJson(current.schedule.toJson());
  if (startsOver) times.check(edited.schedule, now: now);
  final limit = edited.repeatLimit;
  final job = current.copyWith(
    name: edited.name.trim().isEmpty ? current.name : _nameOf(edited.name),
    prompt: prompt,
    schedule: edited.schedule,
    state: edited.state,
    deliver: edited.deliver,
    model: edited.model,
    effort: edited.effort,
    toolsets: edited.toolsets,
    skills: edited.skills,
    repeatLimit: limit,
    // A job that ran as often as it should starts to count again.
    runCount: isActive && limit != null && current.runCount >= limit ? 0 : null,
    nextRunAt: !isActive
        ? null
        : startsOver
        ? times.next(edited.schedule, after: now, anchor: current.createdAt)
        : current.nextRunAt,
    lastChange: _changeBy(by, now),
    revision: current.revision + 1,
  );
  return (job: job, startsOver: startsOver);
}

CronChange _changeBy(Principal by, DateTime at) =>
    CronChange(by: by.id, label: by.label, at: at);

String _nameOf(String text) => shorten(oneLine(text), 60);

String _checkedPrompt(String prompt) {
  final text = prompt.trim();
  if (text.isEmpty || text.length > 20000) {
    throw invalid('prompt', 'A job needs a task of up to 20,000 characters.');
  }
  return text;
}

void _checkLimit(int? limit) {
  if (limit != null && limit < 1) {
    throw invalid('repeat', 'The number of runs must be at least 1.');
  }
}

/// Jobs run with the rights of the owner and without anybody watching. A job
/// must not plant further jobs either.
void checkMayManageJobs(Principal by) {
  switch (by.rulesOf) {
    case Surface.app || Surface.client || Surface.directMessage:
      return;
    case Surface.peer || Surface.group || Surface.scheduled || Surface.subagent:
      throw const RuntimeRefusal(
        RefusalReason.permissionDenied,
        detail: 'Jobs cannot be created or started from here.',
      );
  }
}
