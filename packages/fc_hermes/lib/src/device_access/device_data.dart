import 'package:fc_core/fc_core.dart';

import 'operations.dart';

/// What this phone answers, in the words the agent was told to expect. The
/// server passes it to the model without looking at it.
sealed class DeviceData {
  const DeviceData();

  JsonMap toJson();
}

/// A change that has nothing to show for it.
final class DoneData extends DeviceData {
  const DoneData();

  @override
  JsonMap toJson() => {'status': 'done'};
}

/// Something new, and how to refer to it later.
final class CreatedData extends DeviceData {
  const CreatedData(this.id, {this.fireAt});

  final String id;

  /// When an alarm or timer rings first.
  final DateTime? fireAt;

  @override
  JsonMap toJson() => {'id': id, 'fires_at': ?_text(fireAt)};
}

final class CalendarEventsData extends DeviceData {
  const CalendarEventsData(this.events, {this.isTruncated = false});

  static const int maxEvents = 50;

  final List<CalendarEventItem> events;

  /// There were more than fit.
  final bool isTruncated;

  @override
  JsonMap toJson() => {
    'events': [for (final event in events.take(maxEvents)) event._toJson()],
    if (isTruncated || events.length > maxEvents) 'truncated': true,
  };
}

final class CalendarEventItem {
  const CalendarEventItem({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    this.isAllDay = false,
    this.calendarId,
    this.calendarTitle,
    this.location,
    this.notes,
  });

  final String id;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool isAllDay;
  final String? calendarId;
  final String? calendarTitle;
  final String? location;
  final String? notes;

  JsonMap _toJson() => {
    'id': id,
    'title': title,
    'start': instantText(start),
    'end': instantText(end),
    if (isAllDay) 'all_day': true,
    'calendar_id': ?calendarId,
    'calendar': ?calendarTitle,
    'location': ?location,
    'notes': ?notes,
  };
}

final class ReminderItem {
  const ReminderItem({
    required this.id,
    required this.title,
    this.listId,
    this.listTitle,
    this.notes,
    this.priority = ReminderPriority.none,
    this.due,
    this.isCompleted = false,
    this.completedAt,
  });

  final String id;
  final String title;
  final String? listId;
  final String? listTitle;
  final String? notes;
  final ReminderPriority priority;
  final ReminderDue? due;
  final bool isCompleted;
  final DateTime? completedAt;

  JsonMap _toJson() => {
    'id': id,
    'title': title,
    'list_id': ?listId,
    'list': ?listTitle,
    'notes': ?notes,
    'priority': priority.name,
    if (due case ReminderDue(isAllDay: false, :final at))
      'due': instantText(at),
    if (due case ReminderDue(isAllDay: true, :final at)) ...{
      'due_date': _dayText(at),
      'all_day': true,
    },
    'completed': isCompleted,
    'completed_at': ?_text(completedAt),
  };
}

final class ReminderListItem {
  const ReminderListItem({
    required this.id,
    required this.title,
    this.isWritable = true,
    this.isDefault = false,
  });

  final String id;
  final String title;
  final bool isWritable;
  final bool isDefault;
}

/// One reminder as it is after a change.
final class ReminderData extends DeviceData {
  const ReminderData(this.reminder);

  final ReminderItem reminder;

  @override
  JsonMap toJson() => reminder._toJson();
}

final class RemindersData extends DeviceData {
  const RemindersData({
    required this.reminders,
    required this.lists,
    required this.total,
    this.nextOffset,
  });

  final List<ReminderItem> reminders;
  final List<ReminderListItem> lists;

  /// All matches, not only this page.
  final int total;

  /// Null on the last page.
  final int? nextOffset;

  @override
  JsonMap toJson() => {
    'reminders': [for (final reminder in reminders) reminder._toJson()],
    'lists': [
      for (final list in lists)
        {
          'id': list.id,
          'title': list.title,
          'writable': list.isWritable,
          'default': list.isDefault,
        },
    ],
    'total': total,
    'next_offset': nextOffset,
  };
}

/// Measurements over time.
///
/// [metrics] has one entry per category name. Summed categories have `unit`,
/// `total` and `series`; the others `unit`, `average`, `minimum`, `maximum`,
/// `latest` with `value` and `date`, and `series`. `blood_pressure` has two of
/// these, `systolic` and `diastolic`. `sleep` has the hours `asleep`,
/// `in_bed`, `awake`, `core`, `deep` and `rem` plus `nights`; `workouts` a
/// list with the newest 60. Null means that nothing was measured, never zero.
final class HealthSummaryData extends DeviceData {
  const HealthSummaryData({required this.buckets, required this.metrics});

  /// The periods the values of every `series` belong to.
  final List<({DateTime start, DateTime end})> buckets;
  final Map<String, Object?> metrics;

  @override
  JsonMap toJson() => {
    'buckets': [
      for (final (:start, :end) in buckets)
        {'start': instantText(start), 'end': instantText(end)},
    ],
    'metrics': metrics,
  };
}

final class LocationData extends DeviceData {
  const LocationData({
    required this.latitude,
    required this.longitude,
    required this.accuracyMetres,
    required this.measuredAt,
    this.altitudeMetres,
  });

  final double latitude;
  final double longitude;
  final double accuracyMetres;
  final DateTime measuredAt;
  final double? altitudeMetres;

  @override
  JsonMap toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'accuracy': accuracyMetres,
    'altitude': ?altitudeMetres,
    'timestamp': instantText(measuredAt),
  };
}

final class ContactItem {
  const ContactItem({
    required this.name,
    this.phones = const [],
    this.emails = const [],
    this.birthday,
    this.addresses = const [],
  });

  final String name;
  final List<String> phones;
  final List<String> emails;

  /// As `YYYY-MM-DD`, or `--MM-DD` without a year.
  final String? birthday;
  final List<String> addresses;
}

final class ContactsData extends DeviceData {
  const ContactsData(this.contacts);

  final List<ContactItem> contacts;

  @override
  JsonMap toJson() => {
    'contacts': [
      for (final contact in contacts)
        {
          'name': contact.name,
          if (contact.phones.isNotEmpty) 'phone': contact.phones,
          if (contact.emails.isNotEmpty) 'email': contact.emails,
          'birthday': ?contact.birthday,
          if (contact.addresses.isNotEmpty) 'address': contact.addresses,
        },
    ],
  };
}

final class AlarmItem {
  const AlarmItem({
    required this.id,
    required this.isTimer,
    this.label,
    this.state,
    this.fireAt,
    this.time,
    this.weekdays = const [],
  });

  final String id;
  final bool isTimer;
  final String? label;

  /// `scheduled`, `ringing` or `paused`.
  final String? state;
  final DateTime? fireAt;

  /// `HH:MM` of an alarm that repeats on [weekdays].
  final String? time;
  final List<String> weekdays;
}

final class AlarmsData extends DeviceData {
  const AlarmsData(this.alarms);

  final List<AlarmItem> alarms;

  @override
  JsonMap toJson() => {
    'alarms': [
      for (final alarm in alarms)
        {
          'id': alarm.id,
          'kind': alarm.isTimer ? 'timer' : 'alarm',
          'label': ?alarm.label,
          'state': ?alarm.state,
          'fires_at': ?_text(alarm.fireAt),
          'time': ?alarm.time,
          if (alarm.weekdays.isNotEmpty) 'weekdays': alarm.weekdays,
        },
    ],
  };
}

String? _text(DateTime? instant) =>
    instant == null ? null : instantText(instant);

/// ISO 8601 with the offset, which `toIso8601String` leaves out for local
/// times. The agent then speaks of the hours the user knows.
String instantText(DateTime instant) {
  final seconds = instant.toIso8601String().split('.').first;
  if (instant.isUtc) return seconds.endsWith('Z') ? seconds : '${seconds}Z';
  final offset = instant.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  return '$seconds$sign${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
}

String _dayText(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${_two(day.month)}-${_two(day.day)}';

String _two(int number) => number.toString().padLeft(2, '0');
