import '../phone/ability.dart';
import '../phone/personal.dart';
import '../phone/phone_error.dart';
import 'fake_control.dart';

/// Calendars in memory. A repeated event is one entry per occurrence.
final class FakeCalendars implements Calendars {
  FakeCalendars(this._control);

  final FakeControl _control;
  final List<PhoneCalendar> calendars = [
    const PhoneCalendar(id: 'cal-1', title: 'Personal', isDefault: true),
  ];
  final List<CalendarEvent> all = [];

  /// The alert asked for, by event id.
  final Map<String, Duration> alerts = {};

  CalendarEvent add(
    String title,
    DateTime start, {
    DateTime? end,
    String calendarId = 'cal-1',
    bool isAllDay = false,
    bool isRepeated = false,
    bool isWritable = true,
    String? location,
    String? notes,
    String? link,
    List<String> attendees = const [],
    String? id,
  }) {
    final event = CalendarEvent(
      id: id ?? _control.nextId('event'),
      calendarId: calendarId,
      calendarTitle: _calendar(calendarId)?.title,
      title: title,
      start: start,
      end: end ?? start.add(Duration(hours: isAllDay ? 24 : 1)),
      isAllDay: isAllDay,
      isRepeated: isRepeated,
      isWritable: isWritable,
      location: location,
      notes: notes,
      link: link,
      attendees: attendees,
    );
    all.add(event);
    return event;
  }

  @override
  Future<List<PhoneCalendar>> list() async {
    await _control.enter('calendars.list', of: PhoneAbility.calendar);
    return List.of(calendars);
  }

  @override
  Future<List<CalendarEvent>> events({
    required DateTime from,
    required DateTime to,
    Set<String>? calendarIds,
  }) async {
    await _control.enter(
      'calendars.events',
      arguments: {'from': from, 'to': to, 'calendarIds': calendarIds},
      of: PhoneAbility.calendar,
    );
    return [
      for (final event in all)
        if (event.start.isBefore(to) &&
            (event.end.isAfter(from) || event.start == from) &&
            (calendarIds == null || calendarIds.contains(event.calendarId)))
          event,
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  @override
  Future<CalendarEvent?> read(String id) async {
    await _control.enter(
      'calendars.read',
      arguments: {'id': id},
      of: PhoneAbility.calendar,
    );
    return all.where((event) => event.id == id).firstOrNull;
  }

  @override
  Future<CalendarEvent> create(EventDraft draft) async {
    await _control.enter(
      'calendars.create',
      arguments: {'title': draft.title, 'start': draft.start},
      of: PhoneAbility.calendar,
    );
    final title = draft.title;
    final start = draft.start;
    if (title == null || start == null) {
      throw const PhoneFailed('An event needs a title and a start.');
    }
    final calendar = draft.calendarId == null
        ? calendars.where((c) => c.isDefault && c.isWritable).firstOrNull ??
              calendars.where((c) => c.isWritable).firstOrNull
        : _calendar(draft.calendarId!);
    if (calendar == null) throw const PhoneFailed('No such calendar.');
    if (!calendar.isWritable) {
      throw PhoneFailed('The calendar ${calendar.title} cannot be changed.');
    }
    final event = add(
      title,
      start,
      end: draft.end,
      calendarId: calendar.id,
      isAllDay: draft.isAllDay ?? false,
      location: _kept(draft.location, null),
      notes: _kept(draft.notes, null),
      link: _kept(draft.link, null),
    );
    if (draft.alert case final alert?) alerts[event.id] = alert;
    return event;
  }

  @override
  Future<CalendarEvent> update(String id, EventDraft changes) async {
    await _control.enter(
      'calendars.update',
      arguments: {'id': id, 'changes': changes},
      of: PhoneAbility.calendar,
    );
    final index = _indexOf(id);
    final old = all[index];
    final calendarId = changes.calendarId ?? old.calendarId;
    final event = CalendarEvent(
      id: old.id,
      calendarId: calendarId,
      calendarTitle: _calendar(calendarId)?.title,
      title: changes.title ?? old.title,
      start: changes.start ?? old.start,
      end: changes.end ?? old.end,
      isAllDay: changes.isAllDay ?? old.isAllDay,
      isRepeated: old.isRepeated,
      isWritable: old.isWritable,
      location: _kept(changes.location, old.location),
      notes: _kept(changes.notes, old.notes),
      link: _kept(changes.link, old.link),
      attendees: old.attendees,
    );
    all[index] = event;
    if (changes.alert case final alert?) alerts[id] = alert;
    return event;
  }

  @override
  Future<void> delete(String id) async {
    await _control.enter(
      'calendars.delete',
      arguments: {'id': id},
      of: PhoneAbility.calendar,
    );
    all.removeAt(_indexOf(id));
  }

  int _indexOf(String id) {
    final index = all.indexWhere((event) => event.id == id);
    if (index < 0) throw const PhoneFailed('There is no such event.');
    if (!all[index].isWritable) {
      throw const PhoneFailed('This event cannot be changed.');
    }
    return index;
  }

  PhoneCalendar? _calendar(String id) =>
      calendars.where((calendar) => calendar.id == id).firstOrNull;

  static String? _kept(String? change, String? old) =>
      change == null ? old : (change.isEmpty ? null : change);
}
