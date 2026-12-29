import 'package:timezone/timezone.dart' as tz;

import '../api/cron.dart';
import '../api/prompt.dart';
import '../services/cron/cron_expression.dart';
import '../services/cron/local_cron.dart';
import '../services/cron/schedule_times.dart';
import '../services/shared/names.dart';
import '../services/shared/text.dart';
import 'new_home.dart';

/// Stores routines of version 1 in the new home.
final class RoutineWriter {
  RoutineWriter(this._home, this._now);

  static const int maxPrompt = 20000;

  final NewHome _home;
  final DateTime _now;
  final Set<String> _ids = {};

  int get count => _ids.length;

  /// Whether version 2 would not take another one.
  bool get isFull => _ids.length >= LocalCron.maxJobs;

  static String promptOf(String prompt) => prompt.isEmpty
      ? '(empty)'
      : prompt.length <= maxPrompt
      ? prompt
      : shorten(prompt, maxPrompt);

  /// The new id of a routine is made from [legacyId], so that notices and chats
  /// can find it.
  CronJob save({
    required String legacyId,
    required String agentId,
    required String name,
    required String prompt,
    required CronSchedule schedule,
    required bool isActive,
    DeliveryTarget? deliver,
    DateTime? createdAt,
    int runCount = 0,
    DateTime? lastRunAt,
    String? lastStatus,
    String? lastSessionId,
  }) {
    final id = uniqueId(
      idFromName(legacyId, fallback: 'routine', maxLength: 48),
      _ids.contains,
    );
    _ids.add(id);
    final created = createdAt == null || createdAt.isAfter(_now)
        ? _now
        : createdAt;
    return _home.cron.save(
      CronJob(
        id: id,
        agentId: agentId,
        name: shorten(oneLine(name), 60),
        prompt: prompt,
        schedule: schedule,
        createdAt: created,
        state: isActive ? CronJobState.active : CronJobState.paused,
        runCount: runCount,
        deliver: deliver,
        nextRunAt: isActive ? _next(schedule, created) : null,
        lastRunAt: lastRunAt,
        lastStatus: lastStatus,
        lastSessionId: lastSessionId,
      ),
    );
  }

  /// The next time after now, in the zone the phone is in. A single date stays
  /// what it was, so that the runtime catches up on one that is over.
  DateTime? _next(CronSchedule schedule, DateTime createdAt) {
    if (schedule case RunOnce(:final at)) return at;
    if (schedule is! RunOnCron) {
      return const ScheduleTimes(phoneZone: null)
          .next(schedule, after: _now, anchor: createdAt);
    }
    // Version 1 did not store the name of the zone, and only its rules are
    // known here. So the clock on the wall is taken for UTC and back.
    final wall = _now.toLocal();
    final next = CronExpression.parse(schedule.expression).nextAfter(
      DateTime.utc(
        wall.year,
        wall.month,
        wall.day,
        wall.hour,
        wall.minute,
        wall.second,
      ),
      tz.UTC,
    );
    return next == null
        ? null
        : DateTime(
            next.year,
            next.month,
            next.day,
            next.hour,
            next.minute,
          ).toUtc();
  }
}
