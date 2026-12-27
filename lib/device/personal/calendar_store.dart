import 'package:device_calendar_plus/device_calendar_plus.dart';

/// What is written to an event. Null fields stay as they are; on a new event
/// they stay empty.
final class EventFields {
  const EventFields({
    this.title,
    this.start,
    this.end,
    this.isAllDay,
    this.location,
    this.notes,
    this.link,
    this.alert,
  });

  final String? title;
  final DateTime? start;
  final DateTime? end;
  final bool? isAllDay;

  /// Empty removes the value, here and in [notes] and [link].
  final String? location;
  final String? notes;
  final String? link;
  final Duration? alert;
}

/// The calls of device_calendar_plus that the app makes.
abstract interface class CalendarStore {
  Future<List<Calendar>> calendars();

  /// An empty list of ids means every calendar.
  Future<List<Event>> events(DateTime start, DateTime end, List<String> ids);

  Future<Event?> event(String instanceId);

  /// Returns the id of the new event. [fields] has a title, a start and an end.
  Future<String> create(EventFields fields, {required String calendarId});

  Future<void> update(String instanceId, EventFields fields);

  Future<void> delete(String instanceId);
}

final class SystemCalendarStore implements CalendarStore {
  const SystemCalendarStore();

  static DeviceCalendar get _plugin => DeviceCalendar.instance;

  @override
  Future<List<Calendar>> calendars() => _plugin.listCalendars();

  @override
  Future<List<Event>> events(DateTime start, DateTime end, List<String> ids) =>
      _plugin.listEvents(start, end, calendarIds: ids.isEmpty ? null : ids);

  @override
  Future<Event?> event(String instanceId) => _plugin.getEvent(instanceId);

  @override
  Future<String> create(EventFields fields, {required String calendarId}) =>
      _plugin.createEvent(
        calendarId: calendarId,
        title: fields.title!,
        startDate: fields.start!,
        endDate: fields.end!,
        isAllDay: fields.isAllDay ?? false,
        location: _text(fields.location),
        description: _text(fields.notes),
        url: _text(fields.link),
        reminders: fields.alert == null ? null : [fields.alert!],
      );

  @override
  Future<void> update(String instanceId, EventFields fields) =>
      _plugin.updateEvent(
        instanceId: instanceId,
        title: fields.title,
        startDate: fields.start,
        endDate: fields.end,
        isAllDay: fields.isAllDay,
        location: _patch(fields.location),
        description: _patch(fields.notes),
        url: _patch(fields.link),
        reminders: fields.alert == null ? null : Patch.set([fields.alert!]),
      );

  @override
  Future<void> delete(String instanceId) =>
      _plugin.deleteEvent(instanceId: instanceId);

  static String? _text(String? value) =>
      value == null || value.isEmpty ? null : value;

  static Patch<String>? _patch(String? value) => switch (value) {
    null => null,
    '' => const Patch.clear(),
    _ => Patch.set(value),
  };
}
