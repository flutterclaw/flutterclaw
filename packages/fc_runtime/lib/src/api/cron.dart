import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'prompt.dart';

/// When a job runs.
@immutable
sealed class CronSchedule {
  const CronSchedule();

  /// Reads the JSON form that is stored and sent to clients.
  static CronSchedule? tryParse(JsonMap json) => switch (json.str('kind')) {
    'once' => switch (json.number('at')) {
      final at? => RunOnce(dateTimeFromEpochSeconds(at)),
      null => null,
    },
    'interval' => switch (json.integer('minutes')) {
      final minutes? when minutes > 0 => RunEvery(Duration(minutes: minutes)),
      _ => null,
    },
    'cron' => switch (json.str('expr')) {
      final expr? => RunOnCron(expr, timeZone: json.str('tz')),
      null => null,
    },
    _ => null,
  };

  JsonMap toJson();
}

final class RunOnce extends CronSchedule {
  const RunOnce(this.at);

  final DateTime at;

  @override
  JsonMap toJson() => {'kind': 'once', 'at': at.epochSeconds};
}

final class RunEvery extends CronSchedule {
  const RunEvery(this.interval);

  /// At least one minute. Anything below 15 minutes only runs on time while the
  /// app is open or the phone is charging.
  final Duration interval;

  @override
  JsonMap toJson() => {'kind': 'interval', 'minutes': interval.inMinutes};
}

final class RunOnCron extends CronSchedule {
  const RunOnCron(this.expression, {this.timeZone});

  /// Five fields: minute, hour, day of month, month, day of week.
  final String expression;

  /// IANA name. Null follows the phone, also when the user travels.
  final String? timeZone;

  @override
  JsonMap toJson() =>
      withoutNulls({'kind': 'cron', 'expr': expression, 'tz': timeZone});
}

enum CronJobState { active, paused, completed }

/// Work the agent does by itself at certain times. The UI calls it a routine.
@immutable
final class CronJob {
  const CronJob({
    required this.id,
    required this.agentId,
    required this.name,
    required this.prompt,
    required this.schedule,
    required this.createdAt,
    this.state = CronJobState.active,
    this.deliver,
    this.model,
    this.effort,
    this.toolsets,
    this.skills = const [],
    this.repeatLimit,
    this.runCount = 0,
    this.nextRunAt,
    this.lastRunAt,
    this.lastStatus,
    this.lastError,
    this.lastSessionId,
    this.originSessionId,
    this.revision = 1,
  });

  final String id;
  final String agentId;
  final String name;

  /// What to do. The run starts without the conversation it was created in, so
  /// it must be complete on its own.
  final String prompt;
  final CronSchedule schedule;
  final CronJobState state;

  /// Where to send the result. Null keeps it in the app, as a session of its own
  /// and a notification.
  final DeliveryTarget? deliver;
  final ModelRef? model;
  final ReasoningEffort? effort;

  /// Null means the agent's default for unattended work.
  final List<String>? toolsets;
  final List<String> skills;

  /// Stop after this many runs. Null means never.
  final int? repeatLimit;
  final int runCount;
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;

  /// `ok`, `silent`, `error`, `missed` or `interrupted`.
  final String? lastStatus;
  final String? lastError;
  final String? lastSessionId;

  /// The conversation the job was created in.
  final String? originSessionId;
  final DateTime createdAt;
  final int revision;

  static const Object _keep = Object();

  CronJob copyWith({
    String? name,
    String? prompt,
    CronSchedule? schedule,
    CronJobState? state,
    Object? deliver = _keep,
    Object? model = _keep,
    Object? effort = _keep,
    Object? toolsets = _keep,
    List<String>? skills,
    Object? repeatLimit = _keep,
    int? runCount,
    Object? nextRunAt = _keep,
    Object? lastRunAt = _keep,
    Object? lastStatus = _keep,
    Object? lastError = _keep,
    Object? lastSessionId = _keep,
    int? revision,
  }) => CronJob(
    id: id,
    agentId: agentId,
    name: name ?? this.name,
    prompt: prompt ?? this.prompt,
    schedule: schedule ?? this.schedule,
    createdAt: createdAt,
    state: state ?? this.state,
    deliver: identical(deliver, _keep)
        ? this.deliver
        : deliver as DeliveryTarget?,
    model: identical(model, _keep) ? this.model : model as ModelRef?,
    effort: identical(effort, _keep) ? this.effort : effort as ReasoningEffort?,
    toolsets: identical(toolsets, _keep)
        ? this.toolsets
        : toolsets as List<String>?,
    skills: skills ?? this.skills,
    repeatLimit: identical(repeatLimit, _keep)
        ? this.repeatLimit
        : repeatLimit as int?,
    runCount: runCount ?? this.runCount,
    nextRunAt: identical(nextRunAt, _keep)
        ? this.nextRunAt
        : nextRunAt as DateTime?,
    lastRunAt: identical(lastRunAt, _keep)
        ? this.lastRunAt
        : lastRunAt as DateTime?,
    lastStatus: identical(lastStatus, _keep)
        ? this.lastStatus
        : lastStatus as String?,
    lastError: identical(lastError, _keep)
        ? this.lastError
        : lastError as String?,
    lastSessionId: identical(lastSessionId, _keep)
        ? this.lastSessionId
        : lastSessionId as String?,
    originSessionId: originSessionId,
    revision: revision ?? this.revision,
  );
}

@immutable
final class CronDraft {
  const CronDraft({
    required this.agentId,
    required this.prompt,
    required this.schedule,
    this.name,
    this.deliver,
    this.model,
    this.effort,
    this.toolsets,
    this.skills = const [],
    this.repeatLimit,
    this.originSessionId,
  });

  final String agentId;
  final String prompt;
  final CronSchedule schedule;

  /// Null derives one from [prompt].
  final String? name;
  final DeliveryTarget? deliver;
  final ModelRef? model;
  final ReasoningEffort? effort;
  final List<String>? toolsets;
  final List<String> skills;
  final int? repeatLimit;
  final String? originSessionId;
}

/// One execution of a [CronJob].
@immutable
final class CronRun {
  const CronRun({
    required this.id,
    required this.jobId,
    required this.scheduledFor,
    required this.status,
    this.startedAt,
    this.endedAt,
    this.isManual = false,
    this.sessionId,
    this.summary,
    this.error,
  });

  final String id;
  final String jobId;
  final DateTime scheduledFor;

  /// `running`, `ok`, `silent`, `error`, `missed` or `interrupted`.
  final String status;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final bool isManual;
  final String? sessionId;
  final String? summary;
  final String? error;
}
