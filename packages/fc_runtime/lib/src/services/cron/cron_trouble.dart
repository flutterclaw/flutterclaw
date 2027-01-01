import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../../api/cron.dart';
import '../../kernel/kernel.dart';

/// What is remembered of a job that fails, until it works again: how often the
/// same work was tried, where the next try goes on, and what the user has heard
/// of it. How many regular runs have failed in a row is in the row of the job.
@immutable
final class CronTrouble {
  const CronTrouble({
    required this.since,
    required this.workSince,
    this.tries = 1,
    this.isWaiting = false,
    this.regularAt,
    this.heldUntil,
    this.sessionId,
    this.told,
    this.isOutageTold = false,
  });

  factory CronTrouble._fromJson(JsonMap json) => CronTrouble(
    since: dateTimeFromEpochSeconds(json.number('since') ?? 0),
    workSince: dateTimeFromEpochSeconds(json.number('work_since') ?? 0),
    tries: json.integer('tries') ?? 1,
    isWaiting: json.flag('waiting'),
    regularAt: _timeIn(json, 'regular_at'),
    heldUntil: _timeIn(json, 'held_until'),
    sessionId: json.str('session_id'),
    told: json.str('told'),
    isOutageTold: json.flag('outage_told'),
  );

  /// When the first failure since the last success was.
  final DateTime since;

  /// The same for what is being tried again now.
  final DateTime workSince;

  /// How often that has failed.
  final int tries;

  /// Whether it is going to be tried again.
  final bool isWaiting;

  /// The next regular time when it was. From then on the job does the work of
  /// that time and not this.
  final DateTime? regularAt;

  /// Until when the provider wants to be left alone.
  final DateTime? heldUntil;

  /// The chat in which the next try goes on, because something in it is done
  /// already. Null when it can begin anew.
  final String? sessionId;

  /// The last failure of the job itself that the user has read in a chat.
  final String? told;

  /// Whether the user knows that the provider cannot be reached or is too busy.
  final bool isOutageTold;

  static String keyOf(String jobId) => 'cron.trouble.$jobId';

  static CronTrouble? of(Kernel kernel, String jobId) =>
      switch (tryDecodeJsonObject(kernel.store.meta.read(keyOf(jobId)))) {
        final json? => CronTrouble._fromJson(json),
        null => null,
      };

  static void write(Kernel kernel, String jobId, CronTrouble? trouble) => kernel
      .store
      .meta
      .write(keyOf(jobId), trouble == null ? null : jsonEncode(trouble._json));

  /// Whether [run] does again what has failed before. It may come later than it
  /// was planned, when the phone was off or another run was going.
  bool isTriedAgainBy(CronRun run, CronSchedule schedule) {
    if (!isWaiting || run.isManual) return false;
    final regular = regularAt;
    return schedule is RunWhen ||
        regular == null ||
        run.scheduledFor.isBefore(regular);
  }

  CronTrouble copyWith({String? told, bool? isOutageTold}) => CronTrouble(
    since: since,
    workSince: workSince,
    tries: tries,
    isWaiting: isWaiting,
    regularAt: regularAt,
    heldUntil: heldUntil,
    sessionId: sessionId,
    told: told ?? this.told,
    isOutageTold: isOutageTold ?? this.isOutageTold,
  );

  /// The same for a job that has another task now, or other tools: what was begun
  /// cannot go on.
  CronTrouble forAnotherTask() => CronTrouble(
    since: since,
    workSince: workSince,
    tries: tries,
    isWaiting: isWaiting,
    regularAt: regularAt,
    heldUntil: heldUntil,
  );

  JsonMap get _json => {
    'since': since.epochSeconds,
    'work_since': workSince.epochSeconds,
    'tries': tries,
    'waiting': isWaiting,
    'regular_at': ?regularAt?.epochSeconds,
    'held_until': ?heldUntil?.epochSeconds,
    'session_id': ?sessionId,
    'told': ?told,
    'outage_told': isOutageTold,
  };

  static DateTime? _timeIn(JsonMap json, String key) =>
      switch (json.number(key)) {
        final seconds? => dateTimeFromEpochSeconds(seconds),
        null => null,
      };
}
