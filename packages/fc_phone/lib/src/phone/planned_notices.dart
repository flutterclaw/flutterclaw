import 'package:meta/meta.dart';

import 'clock_app.dart';
import 'everyday.dart';

/// Reminders: notifications for later, which the phone keeps and shows by
/// itself, without an agent and without a network.
abstract interface class PlannedNotices {
  /// Those that are still to come, the next one first.
  Future<List<PlannedNotice>> all();

  /// Exactly one of [NoticePlan.at] and [NoticePlan.time] is set.
  Future<PlannedNotice> add(NoticePlan plan);

  Future<void> cancel(String id);

  /// Whether they come to the minute. Otherwise the system may be late, until
  /// the user allows it in the settings of the phone.
  Future<bool> areExact();

  /// Opens the page of the system where they can.
  Future<void> openExactSetting();

  /// Emits when [all] changed here. Broadcast.
  Stream<void> get changes;
}

@immutable
final class NoticePlan {
  const NoticePlan({
    required this.askedBy,
    required this.title,
    required this.body,
    this.at,
    this.time,
    this.weekdays = const {},
    this.isSilent = false,
    this.about,
  });

  /// The name of the agent.
  final String askedBy;
  final String title;
  final String body;

  /// The moment of one that comes once.
  final DateTime? at;

  /// The time on the clock of the phone, wherever it is then, on each of
  /// [weekdays].
  final ClockTime? time;

  /// 1 is Monday. All seven are every day.
  final Set<int> weekdays;
  final bool isSilent;

  /// The conversation a tap opens. Null for the app.
  final NoticeSubject? about;
}

@immutable
final class PlannedNotice {
  const PlannedNotice({
    required this.id,
    required this.title,
    required this.body,
    required this.next,
    this.askedBy,
    this.time,
    this.weekdays = const {},
    this.about,
  });

  final String id;
  final String title;
  final String body;
  final DateTime next;

  /// Null for one from version 1 of the app, which did not note it.
  final String? askedBy;

  /// Null for one that comes once.
  final ClockTime? time;

  final Set<int> weekdays;
  final NoticeSubject? about;
}
