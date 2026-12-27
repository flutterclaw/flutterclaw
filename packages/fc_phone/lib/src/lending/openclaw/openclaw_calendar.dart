import 'package:fc_openclaw/fc_openclaw.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_rules.dart';
import '../../phone/personal.dart' as phone;
import '../lending_failure.dart';
import 'openclaw_desk.dart';

/// `calendar.*`.
final class OpenClawCalendar {
  const OpenClawCalendar(this._desk);

  static const Duration _longest = Duration(days: 366);

  final OpenClawDesk _desk;

  void offer(Offer offer) {
    offer(NodeOperations.calendarEvents, LentAction.readEvents, _events);
    offer(NodeOperations.calendarAdd, LentAction.createEvent, _add);
  }

  Future<List<CalendarEvent>> _events(
    CalendarQuery query,
    NodeInvocation invocation,
  ) {
    final start = _desk.local(query.start ?? _desk.clock.now());
    final end = _desk.local(query.end ?? start.add(const Duration(days: 7)));
    if (!end.isAfter(start) || end.difference(start) > _longest) {
      throw const NodeCommandException(
        'CALENDAR_INVALID',
        'endISO must be after startISO, and at most a year after it',
      );
    }
    return _desk.pass(
      NodeArea.calendar,
      invocation,
      LentAction.readEvents,
      (rules, _) async {
        final allowed = rules.scope.calendarIds;
        final events = await _desk.phone.calendars.events(
          from: start,
          to: end,
          calendarIds: allowed,
        );
        return [
          for (final event
              in events
                  .where((e) => allowed?.contains(e.calendarId) ?? true)
                  .take(query.limit))
            _shape(event),
        ];
      },
      from: start,
      to: end,
    );
  }

  Future<CalendarEvent> _add(
    NewCalendarEvent event,
    NodeInvocation invocation,
  ) {
    if (event.title.length > 1000 ||
        (event.location?.length ?? 0) > 1000 ||
        (event.notes?.length ?? 0) > 8000) {
      throw const NodeCommandException(
        'CALENDAR_INVALID',
        'title, location or notes are too long',
      );
    }
    final (start, end) = event.isAllDay
        ? _wholeDays(event.start, event.end)
        : (_desk.local(event.start), _desk.local(event.end));
    Future<phone.PhoneCalendar> target(LendingRules rules) async => _target(
      await _desk.phone.calendars.list(),
      rules.scope.calendarIds,
      event,
    );
    String? words(String? calendar) => cardLines([
      event.title,
      if (calendar != null) '→ $calendar',
      event.location,
      event.notes,
    ]);
    String? shown;
    return _desk.pass(
      NodeArea.calendar,
      invocation,
      LentAction.createEvent,
      (rules, cancel) async {
        final calendar = await target(rules);
        checkShown(shown, calendar.id);
        cancel.throwIfCancelled();
        return _shape(
          await _desk.phone.calendars.create(
            phone.EventDraft(
              title: event.title,
              start: start,
              end: end,
              isAllDay: event.isAllDay,
              calendarId: calendar.id,
              location: event.location,
              notes: event.notes,
            ),
          ),
        );
      },
      detail: words(event.calendarId ?? event.calendarTitle),
      describe: (rules) async {
        final calendar = await target(rules);
        shown = calendar.id;
        return words(calendar.title);
      },
      from: start,
      to: end,
    );
  }

  /// The local days that the time between [start] and [end] touches.
  (DateTime, DateTime) _wholeDays(DateTime start, DateTime end) {
    final zone = _desk.zone;
    final last = zone.startOfDay(end);
    return (
      zone.startOfDay(start),
      last.isAtSameMomentAs(end) ? last : zone.startOfDay(end, 1),
    );
  }

  phone.PhoneCalendar _target(
    List<phone.PhoneCalendar> all,
    Set<String>? allowed,
    NewCalendarEvent event,
  ) {
    final writable = [
      for (final calendar in all)
        if (calendar.isWritable && (allowed?.contains(calendar.id) ?? true))
          calendar,
    ];
    final NewCalendarEvent(:calendarId, :calendarTitle) = event;
    if (calendarId != null || calendarTitle != null) {
      final title = calendarTitle?.trim().toLowerCase();
      return writable
              .where(
                (calendar) => calendarId == null
                    ? calendar.title.trim().toLowerCase() == title
                    : calendar.id == calendarId,
              )
              .firstOrNull ??
          (throw const NodeCommandException(
            'CALENDAR_NOT_FOUND',
            'there is no such calendar that you may change',
          ));
    }
    return writable.where((calendar) => calendar.isDefault).firstOrNull ??
        writable.firstOrNull ??
        (throw const NodeCommandException(
          'CALENDAR_NOT_FOUND',
          'there is no calendar that you may change',
        ));
  }

  static CalendarEvent _shape(phone.CalendarEvent event) => CalendarEvent(
    identifier: event.id,
    title: shortened(event.title, 1000),
    start: event.start,
    end: event.end,
    isAllDay: event.isAllDay,
    location: _some(event.location, 1000),
    calendarTitle: _some(event.calendarTitle, 300),
  );

  static String? _some(String? text, int most) =>
      text == null || text.isEmpty ? null : shortened(text, most);
}
