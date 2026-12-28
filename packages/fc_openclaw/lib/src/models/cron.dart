import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'system.dart';

/// When a job runs.
@immutable
sealed class CronSchedule {
  const CronSchedule();

  static CronSchedule fromJson(JsonMap json) => switch (json.str('kind')) {
    'at' => switch (DateTime.tryParse(json.str('at') ?? '')) {
      final time? => CronAt(time.toUtc()),
      null => CronOther('at', json),
    },
    'every' => CronEvery(Duration(milliseconds: json.integer('everyMs') ?? 0)),
    'cron' => CronExpression(json.str('expr') ?? '', timeZone: json.text('tz')),
    final kind => CronOther(kind ?? '', json),
  };

  JsonMap toJson();
}

/// Once.
final class CronAt extends CronSchedule {
  const CronAt(this.time);

  final DateTime time;

  @override
  JsonMap toJson() => {'kind': 'at', 'at': time.toUtc().toIso8601String()};
}

/// Again and again.
final class CronEvery extends CronSchedule {
  const CronEvery(this.interval);

  final Duration interval;

  @override
  JsonMap toJson() => {'kind': 'every', 'everyMs': interval.inMilliseconds};
}

/// By a cron expression of five or six fields.
final class CronExpression extends CronSchedule {
  const CronExpression(this.expression, {this.timeZone});

  final String expression;

  /// IANA name; the gateway's own zone if null.
  final String? timeZone;

  @override
  JsonMap toJson() => {'kind': 'cron', 'expr': expression, 'tz': ?timeZone};
}

/// A kind this client cannot edit, such as `event` or `stream`, or a time it
/// cannot read.
final class CronOther extends CronSchedule {
  const CronOther(this.kind, this.raw);

  final String kind;
  final JsonMap raw;

  @override
  JsonMap toJson() => raw;
}

/// What a job does.
@immutable
sealed class CronPayload {
  const CronPayload();

  static CronPayload fromJson(JsonMap json) => switch (json.str('kind')) {
    'agentTurn' => CronAgentTurn(
      json.str('message') ?? '',
      model: json.text('model'),
      thinking: json.text('thinking'),
    ),
    'systemEvent' => CronSystemEvent(json.str('text') ?? ''),
    final kind => CronOtherPayload(kind ?? '', json),
  };

  JsonMap toJson();
}

/// Asks the agent.
final class CronAgentTurn extends CronPayload {
  const CronAgentTurn(this.message, {this.model, this.thinking});

  final String message;
  final String? model;
  final String? thinking;

  @override
  JsonMap toJson() => {
    'kind': 'agentTurn',
    'message': message,
    'model': ?model,
    'thinking': ?thinking,
  };
}

/// Puts a note into the main session.
final class CronSystemEvent extends CronPayload {
  const CronSystemEvent(this.text);

  final String text;

  @override
  JsonMap toJson() => {'kind': 'systemEvent', 'text': text};
}

/// A kind this client cannot edit, such as `command` or `script`.
final class CronOtherPayload extends CronPayload {
  const CronOtherPayload(this.kind, this.raw);

  final String kind;
  final JsonMap raw;

  @override
  JsonMap toJson() => raw;
}

/// Where the outcome of a job goes.
@immutable
final class CronDelivery {
  const CronDelivery({this.mode = 'none', this.channel, this.to});

  static CronDelivery? tryParse(JsonMap? json) => json == null
      ? null
      : CronDelivery(
          mode: json.text('mode') ?? 'none',
          channel: json.text('channel'),
          to: json.text('to'),
        );

  /// `none`, `announce` or `webhook`.
  final String mode;
  final String? channel;
  final String? to;

  JsonMap toJson() => {'mode': mode, 'channel': ?channel, 'to': ?to};
}

/// A job to create.
@immutable
final class CronDraft {
  const CronDraft({
    required this.name,
    required this.schedule,
    required this.payload,
    this.sessionTarget = 'isolated',
    this.wakeMode = 'now',
    this.delivery = const CronDelivery(),
    this.agentId,
    this.description,
    this.isEnabled = true,
    this.deleteAfterRun,
  });

  final String name;
  final CronSchedule schedule;
  final CronPayload payload;

  /// `main`, `isolated`, `current` or `session:<key>`. A [CronSystemEvent]
  /// needs `main`.
  final String sessionTarget;

  /// `now` or `next-heartbeat`.
  final String wakeMode;

  /// Announcing needs a chat channel on the gateway; without one a run counts
  /// as failed although the agent answered. The gateway refuses it for the
  /// `main` session.
  final CronDelivery? delivery;
  final String? agentId;
  final String? description;
  final bool isEnabled;
  final bool? deleteAfterRun;

  JsonMap toJson() => {
    'name': name,
    'agentId': ?agentId,
    'description': ?description,
    'enabled': isEnabled,
    'deleteAfterRun': ?deleteAfterRun,
    'schedule': schedule.toJson(),
    'sessionTarget': sessionTarget,
    'wakeMode': wakeMode,
    'payload': payload.toJson(),
    'delivery': ?delivery?.toJson(),
  };
}

/// A job of the gateway.
@immutable
final class CronJob {
  const CronJob({
    required this.id,
    required this.name,
    required this.schedule,
    required this.payload,
    this.isEnabled = true,
    this.description,
    this.agentId,
    this.sessionTarget,
    this.delivery,
    this.createdAt,
    this.nextRunAt,
    this.lastRunAt,
    this.lastStatus,
    this.lastError,
    this.isRunning = false,
    this.deferredReason,
  });

  factory CronJob.fromJson(JsonMap json) {
    final state = json.object('state') ?? const {};
    return CronJob(
      id: json.requireStr('id'),
      name: json.text('displayName') ?? json.text('name') ?? '',
      schedule: CronSchedule.fromJson(json.object('schedule') ?? const {}),
      payload: CronPayload.fromJson(json.object('payload') ?? const {}),
      isEnabled: json.flag('enabled', orElse: true),
      description: json.text('description'),
      agentId: json.text('agentId') ?? json.text('effectiveAgentId'),
      sessionTarget: json.text('sessionTarget'),
      delivery: CronDelivery.tryParse(json.object('delivery')),
      createdAt: readMs(json, 'createdAtMs'),
      nextRunAt: readMs(json, 'nextRunAtMs') ?? readMs(state, 'nextRunAtMs'),
      lastRunAt: readMs(state, 'lastRunAtMs'),
      lastStatus: state.text('lastStatus') ?? state.text('lastRunStatus'),
      lastError: state.text('lastError'),
      isRunning: state.integer('runningAtMs') != null,
      deferredReason: state.object('admissionDeferred')?.text('reason'),
    );
  }

  final String id;
  final String name;
  final CronSchedule schedule;
  final CronPayload payload;
  final bool isEnabled;
  final String? description;
  final String? agentId;
  final String? sessionTarget;
  final CronDelivery? delivery;
  final DateTime? createdAt;
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;

  /// `ok`, `error` or `skipped`.
  final String? lastStatus;
  final String? lastError;
  final bool isRunning;

  /// Why a job that is due has not started: `busy`, or `active-hours` outside
  /// the hours of its agent.
  final String? deferredReason;
}

/// One past run of a job.
@immutable
final class CronRun {
  const CronRun({
    required this.jobId,
    this.runId,
    this.at,
    this.status,
    this.completionStatus,
    this.error,
    this.summary,
    this.sessionKey,
    this.duration,
  });

  factory CronRun.fromJson(JsonMap json) {
    final durationMs = json.integer('durationMs');
    return CronRun(
      jobId: json.text('jobId') ?? '',
      runId: json.text('runId'),
      at: readMs(json, 'runAtMs') ?? readMs(json, 'ts'),
      status: json.text('status'),
      completionStatus: json.text('completionStatus'),
      error: json.text('error') ?? json.text('deliveryError'),
      summary: json.text('summary'),
      sessionKey: json.text('sessionKey'),
      duration: durationMs == null ? null : Duration(milliseconds: durationMs),
    );
  }

  final String jobId;
  final String? runId;
  final DateTime? at;

  /// Outcome of the agent's part.
  final String? status;

  /// Outcome including delivery; can be `failed` while [status] is `ok`.
  final String? completionStatus;
  final String? error;
  final String? summary;
  final String? sessionKey;
  final Duration? duration;

  bool get succeeded =>
      status == 'ok' &&
      (completionStatus == null || completionStatus != 'failed');
}

/// A job changed, started or ended.
@immutable
final class CronChange {
  const CronChange({required this.jobId, required this.action});

  static CronChange? tryParse(JsonMap json) {
    final jobId = json.text('jobId');
    if (jobId == null) return null;
    return CronChange(jobId: jobId, action: json.text('action') ?? 'updated');
  }

  final String jobId;

  /// `added`, `updated`, `removed`, `started` or `finished`.
  final String action;
}
