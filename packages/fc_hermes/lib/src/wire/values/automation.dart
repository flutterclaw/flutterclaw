import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';

/// A scheduled job.
final class HermesCronJob {
  const HermesCronJob({
    required this.id,
    required this.name,
    this.prompt,
    this.schedule,
    this.repeat,
    this.deliver,
    this.skills = const [],
    this.model,
    this.provider,
    this.isEnabled = true,
    this.state,
    this.nextRunAt,
    this.lastRunAt,
    this.lastStatus,
    this.lastError,
    this.profile,
    this.raw = const {},
  });

  factory HermesCronJob.fromJson(JsonMap json) {
    final schedule = json['schedule'];
    return HermesCronJob(
      id: json.text('job_id') ?? json.requireStr('id'),
      name: json.str('name') ?? '',
      prompt: json.text('prompt') ?? json.text('prompt_preview'),
      schedule:
          json.text('schedule_display') ??
          (schedule is String ? schedule : asJsonMap(schedule)?.text('expr')),
      repeat: switch (json['repeat']) {
        final String text => text,
        final num times => '$times',
        _ => null,
      },
      deliver: json.text('deliver'),
      skills: json.strings('skills'),
      model: json.text('model'),
      provider: json.text('provider'),
      isEnabled: json.flag('enabled', orElse: true),
      state: json.text('state'),
      nextRunAt: json.isoTime('next_run_at'),
      lastRunAt: json.isoTime('last_run_at'),
      lastStatus: json.text('last_status'),
      lastError:
          json.text('last_error') ??
          json.text('last_fire_error') ??
          json.text('last_delivery_error'),
      profile: json.text('profile'),
      raw: json,
    );
  }

  final String id;
  final String name;

  /// The gateway sends a shortened prompt, REST the complete one.
  final String? prompt;

  /// In words, for example `every 60m`.
  final String? schedule;
  final String? repeat;

  /// Where the answer goes, for example `local`.
  final String? deliver;
  final List<String> skills;
  final String? model;
  final String? provider;
  final bool isEnabled;

  /// `scheduled`, `paused`, `running`, …
  final String? state;
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;
  final String? lastStatus;
  final String? lastError;
  final String? profile;
  final JsonMap raw;
}

/// A result a job left for the user.
final class HermesInboxItem {
  const HermesInboxItem({
    required this.sessionId,
    required this.jobId,
    required this.jobName,
    this.deliveredAt,
    this.preview = '',
    this.isUnread = false,
    this.isRunning = false,
    this.isFailed = false,
  });

  factory HermesInboxItem.fromJson(JsonMap json) => HermesInboxItem(
    sessionId: json.requireStr('session_id'),
    jobId: json.str('job_id') ?? '',
    jobName: json.str('job_name') ?? '',
    deliveredAt: json.epoch('delivered_at'),
    preview: json.str('preview') ?? '',
    isUnread: json.flag('unread'),
    isRunning: json.flag('running'),
    isFailed: json.flag('failed'),
  );

  final String sessionId;
  final String jobId;
  final String jobName;
  final DateTime? deliveredAt;
  final String preview;
  final bool isUnread;
  final bool isRunning;

  /// Older servers do not say it.
  final bool isFailed;
}

/// The job results that wait for the user.
final class HermesInbox {
  const HermesInbox({required this.items, this.unreadCount = 0});

  factory HermesInbox.fromJson(JsonMap json) => HermesInbox(
    items: [
      for (final item in json.objects('items'))
        if (item.text('session_id') != null) HermesInboxItem.fromJson(item),
    ],
    unreadCount: json.integer('unread_count') ?? 0,
  );

  final List<HermesInboxItem> items;
  final int unreadCount;
}
