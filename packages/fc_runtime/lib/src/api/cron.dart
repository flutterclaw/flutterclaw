import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'channel.dart';
import 'cron_trigger.dart';
import 'energy.dart';
import 'principal.dart';
import 'prompt.dart';

export 'cron_trigger.dart';
export 'cron_triggers.dart';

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
    'manual' => const RunByHand(),
    'when' => switch (CronTrigger.tryParse(json)) {
      final trigger? => RunWhen(trigger),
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

/// Never by itself, only when somebody starts it.
final class RunByHand extends CronSchedule {
  const RunByHand();

  @override
  JsonMap toJson() => const {'kind': 'manual'};
}

/// Whenever something happens.
final class RunWhen extends CronSchedule {
  const RunWhen(this.trigger);

  final CronTrigger trigger;

  @override
  JsonMap toJson() => {'kind': 'when', ...trigger.toJson()};
}

/// Who set up or changed a routine last.
@immutable
final class CronChange {
  const CronChange({required this.by, required this.at, this.label = ''});

  /// What the agent [agentId] did itself, in a conversation.
  static String agent(String agentId) => 'agent:$agentId';

  /// `Principal.id`: `owner` for the app on this phone, that of a client or of
  /// somebody in a chat, or that of [agent].
  final String by;

  /// Name to show, such as "Hermes Desktop on Studio" or that of the agent.
  final String label;
  final DateTime at;

  bool get isByAgent => by.startsWith('agent:');
}

enum CronJobState { active, paused, completed }

/// What keeps a job that is due from starting.
enum CronHold {
  emptyBattery,
  overheated,

  /// There is no network, and its model is not on this phone or in its network.
  offline;

  /// For people. No final period.
  String words(Phrases say) => switch (this) {
    emptyBattery => EnergyReason.emptyBattery.words(say),
    overheated => EnergyReason.overheated.words(say),
    offline => say('The phone has no network'),
  };

  /// In English, for programs that know it.
  String get text => words(const Phrases());

  /// The name on the wire.
  String get token => switch (this) {
    emptyBattery => EnergyReason.emptyBattery.token,
    overheated => EnergyReason.overheated.token,
    offline => 'offline',
  };
}

/// Work the agent does by itself, at certain times or when something happens.
/// The UI calls it a routine.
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
    this.lastChange,
    this.unreadCount = 0,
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

  /// Null when it is paused or over, and for [RunByHand]. For [RunWhen] it is
  /// when the phone looks again, or when it takes up what happened; null while
  /// it only waits.
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;

  /// `ok`, `silent`, `error`, `missed` or `interrupted`.
  final String? lastStatus;
  final String? lastError;
  final String? lastSessionId;

  /// The conversation the job was created in.
  final String? originSessionId;

  /// Null for a routine from before this was recorded.
  final CronChange? lastChange;

  /// Runs whose result nobody has read: an answer that stays in the app, or a
  /// failure that no later run made good. Reading the conversation of a run
  /// counts, and so does `CronService.markRead`.
  final int unreadCount;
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
    CronChange? lastChange,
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
    lastChange: lastChange ?? this.lastChange,
    unreadCount: unreadCount,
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
    this.isUnread = false,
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

  /// See `CronJob.unreadCount`.
  final bool isUnread;
}

/// The conversation that started a run and hears how it went, in the name of
/// whoever asked there and with the answer at the same place.
final class RunAsker {
  const RunAsker({required this.sessionId, required this.by, this.deliver});

  final String sessionId;
  final Principal by;
  final DeliveryTarget? deliver;
}

/// That the messenger for the answer of a run does not have it, or that nobody
/// knows. The work itself is done.
final class UnsentAnswer {
  const UnsentAnswer({
    required this.channel,
    required this.status,
    this.reason,
  });

  final String channel;

  /// `failed`, `unknown`, or `pending` while it waits for the messenger.
  final DeliveryStatus status;
  final String? reason;

  bool get hasFailed => status == DeliveryStatus.failed;
}
