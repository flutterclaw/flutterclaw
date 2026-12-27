import 'package:fc_core/fc_core.dart';

import 'device_data.dart';
import 'sharing.dart';

/// Something an agent asks this phone to do. One class per operation of the
/// mobile connector, with its arguments; the doc comment names the
/// [DeviceData] that answers it.
sealed class DeviceOperation {
  const DeviceOperation(this.name, this.grant);

  /// Reads a claimed request.
  ///
  /// Returns null for an operation of a newer server, and throws
  /// [JsonShapeError] if the arguments make no sense.
  static DeviceOperation? decode(String name, JsonMap a) => switch (name) {
    'calendar.events' => ReadEvents(
      start: _instant(a, 'start'),
      end: _instant(a, 'end'),
      calendarIds: a['calendar_ids'] == null ? null : a.strings('calendar_ids'),
    ),
    'calendar.create' => CreateEvent(
      title: a.requireStr('title'),
      start: _instant(a, 'start'),
      end: _instant(a, 'end'),
      notes: a.str('notes'),
      calendarId: a.text('calendar_id'),
    ),
    'reminders.list' => ReadReminders(
      status: switch (a.str('status')) {
        'completed' => ReminderStatus.completed,
        'all' => ReminderStatus.all,
        _ => ReminderStatus.incomplete,
      },
      dueStart: _instantOrNull(a, 'due_start'),
      dueEnd: _instantOrNull(a, 'due_end'),
      completedStart: _instantOrNull(a, 'completed_start'),
      completedEnd: _instantOrNull(a, 'completed_end'),
      includeUndated:
          a.boolean('include_undated') ??
          (a['due_start'] == null && a['due_end'] == null),
      listIds: a['list_ids'] == null ? null : a.strings('list_ids'),
      query: a.text('query'),
      limit: a.integer('limit') ?? 50,
      offset: a.integer('offset') ?? 0,
    ),
    'reminders.create' => CreateReminder(
      title: a.requireStr('title'),
      due: _due(a),
      notes: a.str('notes'),
      listId: a.text('list_id'),
      listTitle: a.text('list'),
      priority: _priority(a) ?? ReminderPriority.none,
    ),
    'reminders.update' => UpdateReminder(
      id: a.requireStr('id'),
      title: a.str('title'),
      notes: a.str('notes'),
      due: _due(a),
      clearDue: a.flag('clear_due'),
      listId: a.text('list_id'),
      listTitle: a.text('list'),
      priority: _priority(a),
      isCompleted: a.boolean('completed'),
    ),
    'reminders.complete' => CompleteReminder(a.requireStr('id')),
    'health.summary' => ReadHealth(
      start: _instant(a, 'start'),
      end: _instant(a, 'end'),
      metrics: a['metrics'] == null
          ? null
          : {
              for (final name in a.strings('metrics'))
                ?HealthMetric.byName(name),
            },
      interval: HealthInterval.values.asNameMap()[a.str('interval')],
    ),
    'health.log' => LogHealth(
      entries: [
        for (final entry in a.objects('entries'))
          HealthEntry(
            metric:
                HealthMetric.byName(entry.requireStr('metric')) ??
                (throw JsonShapeError('metric', 'a known category')),
            value:
                entry.number('value')?.toDouble() ??
                (throw JsonShapeError('value', 'a number')),
          ),
      ],
      date: _instantOrNull(a, 'date'),
      food: a.text('food'),
    ),
    'location.current' => const ReadLocation(),
    'contacts.search' => SearchContacts(
      query: a.requireStr('query'),
      limit: a.integer('limit') ?? 5,
      fields: a['fields'] == null
          ? null
          : {
              for (final name in a.strings('fields'))
                ?ContactField.values.asNameMap()[name],
            },
    ),
    'alarms.list' => const ReadAlarms(),
    'alarms.create' => CreateAlarm(
      at: _instantOrNull(a, 'at'),
      time: a.text('time'),
      weekdays: a.strings('weekdays'),
      label: a.text('label'),
    ),
    'timers.start' => StartTimer(
      duration: Duration(
        milliseconds:
            ((a.number('duration_seconds') ??
                        (throw JsonShapeError(
                          'duration_seconds',
                          'a number',
                        ))) *
                    1000)
                .round(),
      ),
      label: a.text('label'),
    ),
    'alarms.cancel' => CancelAlarm(a.requireStr('id')),
    _ => null,
  };

  /// The name on the wire.
  final String name;

  /// What the user must have shared. Check it again before acting: the user
  /// may have changed it a moment ago.
  final DeviceGrant grant;

  /// Whether it changes something, and must thus never happen twice.
  bool get isWrite => switch (this) {
    ReadEvents() ||
    ReadReminders() ||
    ReadHealth() ||
    ReadLocation() ||
    SearchContacts() ||
    ReadAlarms() => false,
    _ => true,
  };

  static DateTime? _instantOrNull(JsonMap json, String key) =>
      json[key] == null ? null : _instant(json, key);

  static DateTime _instant(JsonMap json, String key) =>
      DateTime.tryParse(json.requireStr(key)) ??
      (throw JsonShapeError(key, 'an ISO 8601 date and time'));

  static ReminderPriority? _priority(JsonMap json) =>
      ReminderPriority.values.asNameMap()[json.str('priority')];

  static ReminderDue? _due(JsonMap json) {
    if (_instantOrNull(json, 'due') case final DateTime at) {
      return ReminderDue(at);
    }
    final day = json.text('due_date');
    if (day == null) return null;
    return ReminderDue.allDay(
      DateTime.tryParse(day) ?? (throw JsonShapeError('due_date', 'a date')),
    );
  }
}

/// Answered with [CalendarEventsData], at most 50 events.
final class ReadEvents extends DeviceOperation {
  const ReadEvents({required this.start, required this.end, this.calendarIds})
    : super('calendar.events', DeviceGrant.readCalendar);

  final DateTime start;

  /// At most 31 days after [start].
  final DateTime end;

  /// Null means all shared ones.
  final List<String>? calendarIds;
}

/// Answered with [CreatedData].
final class CreateEvent extends DeviceOperation {
  const CreateEvent({
    required this.title,
    required this.start,
    required this.end,
    this.notes,
    this.calendarId,
  }) : super('calendar.create', DeviceGrant.writeCalendar);

  final String title;
  final DateTime start;
  final DateTime end;
  final String? notes;

  /// Null means the standard calendar if it is shared and writable, or else
  /// the only one that is.
  final String? calendarId;
}

enum ReminderStatus { incomplete, completed, all }

enum ReminderPriority { none, low, medium, high }

/// When a reminder is due.
final class ReminderDue {
  const ReminderDue(this.at) : isAllDay = false;

  /// Only the date of [at] counts, and nothing rings.
  const ReminderDue.allDay(this.at) : isAllDay = true;

  final DateTime at;
  final bool isAllDay;
}

/// Answered with [RemindersData]. Incomplete ones come soonest due first with
/// undated ones last, completed ones latest first.
final class ReadReminders extends DeviceOperation {
  const ReadReminders({
    this.status = ReminderStatus.incomplete,
    this.dueStart,
    this.dueEnd,
    this.completedStart,
    this.completedEnd,
    this.includeUndated = true,
    this.listIds,
    this.query,
    this.limit = 50,
    this.offset = 0,
  }) : super('reminders.list', DeviceGrant.readReminders);

  final ReminderStatus status;
  final DateTime? dueStart;

  /// Exclusive, like [completedEnd].
  final DateTime? dueEnd;

  /// If null, one year ago.
  final DateTime? completedStart;
  final DateTime? completedEnd;
  final bool includeUndated;
  final List<String>? listIds;

  /// Text in the title or the notes, whatever the case.
  final String? query;
  final int limit;
  final int offset;
}

/// Answered with [ReminderData].
final class CreateReminder extends DeviceOperation {
  const CreateReminder({
    required this.title,
    this.due,
    this.notes,
    this.listId,
    this.listTitle,
    this.priority = ReminderPriority.none,
  }) : super('reminders.create', DeviceGrant.writeReminders);

  final String title;
  final ReminderDue? due;
  final String? notes;
  final String? listId;

  /// Matches whatever the case. Never given together with [listId].
  final String? listTitle;
  final ReminderPriority priority;
}

/// Changes what is not null. Answered with [ReminderData].
final class UpdateReminder extends DeviceOperation {
  const UpdateReminder({
    required this.id,
    this.title,
    this.notes,
    this.due,
    this.clearDue = false,
    this.listId,
    this.listTitle,
    this.priority,
    this.isCompleted,
  }) : super('reminders.update', DeviceGrant.writeReminders);

  final String id;
  final String? title;

  /// Empty removes the notes.
  final String? notes;
  final ReminderDue? due;
  final bool clearDue;
  final String? listId;
  final String? listTitle;
  final ReminderPriority? priority;
  final bool? isCompleted;
}

/// Answered with [ReminderData].
final class CompleteReminder extends DeviceOperation {
  const CompleteReminder(this.id)
    : super('reminders.complete', DeviceGrant.writeReminders);

  final String id;
}

enum HealthInterval { hour, day, week, month }

/// Answered with [HealthSummaryData].
final class ReadHealth extends DeviceOperation {
  const ReadHealth({
    required this.start,
    required this.end,
    this.metrics,
    this.interval,
  }) : super('health.summary', DeviceGrant.readHealth);

  final DateTime start;

  /// Exclusive, at most two years after [start].
  final DateTime end;

  /// Null means all shared ones.
  final Set<HealthMetric>? metrics;

  /// Null means days up to 92 days, else weeks.
  final HealthInterval? interval;
}

/// One value, in the unit of [HealthMetric.unit].
final class HealthEntry {
  const HealthEntry({required this.metric, required this.value});

  final HealthMetric metric;
  final double value;
}

/// Answered with [DoneData].
final class LogHealth extends DeviceOperation {
  const LogHealth({required this.entries, this.date, this.food})
    : super('health.log', DeviceGrant.writeHealth);

  final List<HealthEntry> entries;

  /// Null means now. A meditation ends at this time.
  final DateTime? date;
  final String? food;
}

/// Answered with [LocationData].
final class ReadLocation extends DeviceOperation {
  const ReadLocation() : super('location.current', DeviceGrant.readLocation);
}

/// Answered with [ContactsData].
final class SearchContacts extends DeviceOperation {
  const SearchContacts({required this.query, this.limit = 5, this.fields})
    : super('contacts.search', DeviceGrant.readContacts);

  /// A name, an email address or a phone number.
  final String query;
  final int limit;

  /// Null means all shared ones.
  final Set<ContactField>? fields;
}

/// Answered with [AlarmsData], only with what this app has set.
final class ReadAlarms extends DeviceOperation {
  const ReadAlarms() : super('alarms.list', DeviceGrant.manageAlarms);
}

/// Either [at] or [time] is set. Answered with [CreatedData].
final class CreateAlarm extends DeviceOperation {
  const CreateAlarm({this.at, this.time, this.weekdays = const [], this.label})
    : super('alarms.create', DeviceGrant.manageAlarms);

  final DateTime? at;

  /// `HH:MM` on the clock of this device, at its next occurrence.
  final String? time;

  /// `monday` to `sunday`: repeats with [time]. Empty means once.
  final List<String> weekdays;
  final String? label;
}

/// Answered with [CreatedData].
final class StartTimer extends DeviceOperation {
  const StartTimer({required this.duration, this.label})
    : super('timers.start', DeviceGrant.manageAlarms);

  final Duration duration;
  final String? label;
}

/// Cancels an alarm or a timer. Answered with [DoneData].
final class CancelAlarm extends DeviceOperation {
  const CancelAlarm(this.id) : super('alarms.cancel', DeviceGrant.manageAlarms);

  final String id;
}
