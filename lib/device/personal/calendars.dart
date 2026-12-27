import 'package:device_calendar_plus/device_calendar_plus.dart';
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';
import 'calendar_store.dart';
import 'event_dates.dart';

/// The calendars of the phone, over device_calendar_plus.
final class DeviceCalendars implements Calendars {
  const DeviceCalendars({
    required this._store,
    required this._isAndroid,
    required this._abilities,
  });

  final CalendarStore _store;
  final bool _isAndroid;
  final Set<PhoneAbility> _abilities;

  @override
  Future<List<PhoneCalendar>> list() => _run('read the calendars', () async {
    final calendars = await _visible();
    final fallback = _defaultId(calendars);
    return [
      for (final calendar in calendars)
        PhoneCalendar(
          id: calendar.id,
          title: calendar.name,
          account: _text(calendar.accountName),
          isWritable: !calendar.readOnly,
          isDefault: calendar.id == fallback,
        ),
    ];
  });

  @override
  Future<List<CalendarEvent>> events({
    required DateTime from,
    required DateTime to,
    Set<String>? calendarIds,
  }) => _run('read the calendar', () async {
    if (!to.isAfter(from) || (calendarIds?.isEmpty ?? false)) return [];
    final calendars = {
      for (final calendar in await _store.calendars()) calendar.id: calendar,
    };
    // Android would also read calendars that the calendar app hides.
    final ids =
        calendarIds?.toList() ??
        (_isAndroid
            ? [
                for (final calendar in calendars.values)
                  if (!calendar.hidden) calendar.id,
              ]
            : <String>[]);
    if (_isAndroid && ids.isEmpty) return [];
    // All-day events are stored as days of UTC on Android, so the system is
    // asked for a day more on each side and the answer is cut here.
    final found = await _store.events(
      dayBefore(dayOf(from)),
      dayAfter(dayAfter(dayOf(to))),
      ids,
    );
    final events =
        [
          for (final event in found) _event(event, calendars[event.calendarId]),
        ].where(
          // One without a length that begins at [from] touches the time too.
          (event) =>
              event.start.isBefore(to) &&
              (event.end.isAfter(from) || !event.start.isBefore(from)),
        );
    return events.toList()..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      return byStart != 0 ? byStart : a.title.compareTo(b.title);
    });
  });

  @override
  Future<CalendarEvent?> read(String id) => _run('read the event', () async {
    final event = await _find(id);
    if (event == null) return null;
    return _event(event, await _calendar(event.calendarId));
  });

  @override
  Future<CalendarEvent> create(EventDraft draft) =>
      _run('create the event', () async {
        final title = draft.title?.trim() ?? '';
        if (title.isEmpty) throw const PhoneFailed('An event needs a title.');
        final given = draft.start;
        if (given == null) throw const PhoneFailed('An event needs a start.');
        final isAllDay = draft.isAllDay ?? false;
        final start = isAllDay ? dayOf(given) : given.toLocal();
        final end = isAllDay
            ? allDayEnd(start, draft.end ?? start)
            : draft.end?.toLocal() ?? start.add(const Duration(hours: 1));
        _checkOrder(start, end);
        _checkAlert(draft.alert);

        final calendar = await _writableCalendar(draft.calendarId);
        final id = await _store.create(
          EventFields(
            title: title,
            start: start,
            // To create, iOS takes the last day itself and Android the day
            // after it.
            end: isAllDay && !_isAndroid ? dayBefore(end) : end,
            isAllDay: isAllDay,
            location: draft.location,
            notes: draft.notes,
            link: draft.link,
            alert: draft.alert,
          ),
          calendarId: calendar.id,
        );
        final created = CalendarEvent(
          id: id,
          calendarId: calendar.id,
          calendarTitle: calendar.name,
          title: title,
          start: start,
          end: end,
          isAllDay: isAllDay,
          location: _text(draft.location),
          notes: _text(draft.notes),
          link: _text(draft.link),
        );
        try {
          final stored = await _find(id);
          return stored == null ? created : _event(stored, calendar);
        } on Exception {
          // It exists. An error here would make an agent create it again.
          return created;
        }
      });

  @override
  Future<CalendarEvent> update(String id, EventDraft draft) =>
      _run('change the event', () async {
        final found = await _find(id);
        if (found == null) throw const PhoneFailed(_gone);
        final calendar = await _calendar(found.calendarId);
        final before = _event(found, calendar);
        if (!before.isWritable) throw const PhoneFailed(_readOnly);
        final target = draft.calendarId;
        if (target != null && target != before.calendarId) {
          throw const PhoneFailed(
            'An event cannot be moved to another calendar. Delete it and '
            'create it in the other one.',
          );
        }
        final title = draft.title?.trim();
        if (title != null && title.isEmpty) {
          throw const PhoneFailed('An event needs a title.');
        }
        _checkAlert(draft.alert);

        final moves =
            draft.start != null || draft.end != null || draft.isAllDay != null;
        final isAllDay = draft.isAllDay ?? before.isAllDay;
        var start = before.start;
        var end = before.end;
        if (moves) {
          final given = draft.start?.toLocal() ?? before.start;
          start = isAllDay ? dayOf(given) : given;
          final until = draft.end?.toLocal();
          if (isAllDay) {
            final days = before.isAllDay
                ? daysBetween(before.start, before.end)
                : 1;
            end = until != null
                ? allDayEnd(start, until)
                : before.isAllDay
                ? DateTime(start.year, start.month, start.day + days)
                : allDayEnd(start, before.end);
          } else {
            end =
                until ??
                start.add(
                  before.isAllDay
                      ? const Duration(hours: 1)
                      : before.end.difference(before.start),
                );
          }
          _checkOrder(start, end);
        }
        final fields = EventFields(
          title: title,
          // Both ends and the kind go together: the plugin cuts the times of an
          // all-day event only where it is told that it is one.
          start: moves ? start : null,
          end: moves ? end : null,
          isAllDay: moves ? isAllDay : null,
          location: draft.location,
          notes: draft.notes,
          link: draft.link,
          alert: draft.alert,
        );
        if (!moves &&
            title == null &&
            draft.location == null &&
            draft.notes == null &&
            draft.link == null &&
            draft.alert == null) {
          return before;
        }
        await _store.update(id, fields);

        final after = CalendarEvent(
          id: id,
          calendarId: before.calendarId,
          calendarTitle: before.calendarTitle,
          title: title ?? before.title,
          start: start,
          end: end,
          isAllDay: isAllDay,
          isRepeated: before.isRepeated,
          location: _changed(before.location, draft.location),
          notes: _changed(before.notes, draft.notes),
          link: _changed(before.link, draft.link),
          attendees: before.attendees,
        );
        return await _readBack(after, calendar) ?? after;
      });

  @override
  Future<void> delete(String id) => _run('delete the event', () async {
    final found = await _find(id);
    if (found == null) throw const PhoneFailed(_gone);
    final calendar = await _calendar(found.calendarId);
    if (calendar?.readOnly ?? false) throw const PhoneFailed(_readOnly);
    await _store.delete(id);
  });

  static const _gone = 'That event does not exist any more.';
  static const _readOnly = 'That calendar can only be read.';

  Future<T> _run<T>(String what, Future<T> Function() call) {
    return guard(what, () async {
      requireAbility(_abilities, PhoneAbility.calendar);
      try {
        return await call();
      } on DeviceCalendarException catch (error) {
        throw _calendarError(what, error.errorCode);
      }
    });
  }

  Exception _calendarError(String what, DeviceCalendarError code) =>
      switch (code) {
        DeviceCalendarError.permissionDenied => const PhoneUnavailable(
          Obstacle.notAllowed,
          'The user does not allow the app to use the calendar. They can '
          'change that in the settings of the phone, under FlutterClaw.',
        ),
        DeviceCalendarError.permissionsNotDeclared => const PhoneUnavailable(
          Obstacle.unsupported,
          'This edition of the app cannot use the calendar.',
        ),
        DeviceCalendarError.notFound => const PhoneFailed(_gone),
        DeviceCalendarError.readOnly => const PhoneFailed(_readOnly),
        DeviceCalendarError.invalidArguments => PhoneFailed(
          'The calendar refused these values, so it could not $what.',
        ),
        DeviceCalendarError.operationFailed ||
        DeviceCalendarError.calendarUnavailable ||
        DeviceCalendarError.unknown => PhoneFailed(
          'The phone could not $what.',
        ),
      };

  Future<List<Calendar>> _visible() async => [
    for (final calendar in await _store.calendars())
      if (!calendar.hidden) calendar,
  ];

  /// The default of the system on iOS. Android has one per account, so there
  /// it is the first of them that can be written to.
  String? _defaultId(List<Calendar> calendars) {
    String? first;
    for (final calendar in calendars) {
      if (calendar.readOnly) continue;
      if (calendar.isPrimary) return calendar.id;
      first ??= calendar.id;
    }
    return _isAndroid ? first : null;
  }

  Future<Calendar> _writableCalendar(String? id) async {
    final calendars = await _visible();
    final wanted = id ?? _defaultId(calendars);
    for (final calendar in calendars) {
      if (wanted != null && calendar.id != wanted) continue;
      if (!calendar.readOnly) return calendar;
      if (wanted != null) throw const PhoneFailed(_readOnly);
    }
    throw PhoneFailed(
      id == null
          ? 'There is no calendar on this phone that events can be written to.'
          : 'There is no calendar with that id.',
    );
  }

  Future<Calendar?> _calendar(String id) async {
    for (final calendar in await _store.calendars()) {
      if (calendar.id == id) return calendar;
    }
    return null;
  }

  Future<Event?> _find(String id) async {
    if (id.trim().isEmpty) return null;
    try {
      return await _store.event(id);
    } on DeviceCalendarException catch (error) {
      if (error.errorCode == DeviceCalendarError.notFound) return null;
      rethrow;
    }
  }

  /// A changed occurrence of a repeated event gets another id, so it is looked
  /// for by what it now says. The change is made already: nothing here fails it.
  Future<CalendarEvent?> _readBack(
    CalendarEvent after,
    Calendar? calendar,
  ) async {
    bool isIt(CalendarEvent event) =>
        event.title == after.title && event.start == after.start;
    try {
      final same = await _store.event(after.id);
      if (same != null) {
        final event = _event(same, calendar);
        if (isIt(event)) return event;
      }
      final near = await _store.events(
        dayBefore(dayOf(after.start)),
        dayAfter(dayAfter(dayOf(after.start))),
        [after.calendarId],
      );
      for (final candidate in near) {
        final event = _event(candidate, calendar);
        if (isIt(event)) return event;
      }
    } on Exception {
      return null;
    }
    return null;
  }

  CalendarEvent _event(Event event, Calendar? calendar) {
    final start = event.isAllDay
        ? dayOf(event.startDate)
        : event.startDate.toLocal();
    final end = event.isAllDay
        ? allDayEnd(start, event.endDate)
        : event.endDate.toLocal();
    return CalendarEvent(
      id: event.instanceId,
      calendarId: event.calendarId,
      calendarTitle: calendar?.name,
      title: event.title,
      start: start,
      end: end,
      isAllDay: event.isAllDay,
      isRepeated: event.isRecurring,
      isWritable: !(calendar?.readOnly ?? false),
      location: _text(event.location),
      notes: _text(event.description),
      link: _text(event.url),
      attendees: [
        for (final attendee in event.attendees ?? const <Attendee>[])
          ?_text(attendee.name) ?? _text(attendee.emailAddress),
      ],
    );
  }

  static void _checkOrder(DateTime start, DateTime end) {
    if (end.isBefore(start)) {
      throw const PhoneFailed('The event would end before it starts.');
    }
  }

  static void _checkAlert(Duration? alert) {
    if (alert != null && alert.isNegative) {
      throw const PhoneFailed('An alert comes before the event, not after it.');
    }
  }

  static String? _changed(String? before, String? given) =>
      given == null ? before : _text(given);

  static String? _text(String? value) =>
      value == null || value.trim().isEmpty ? null : value;
}
