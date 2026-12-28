import 'dart:math';

import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_request.dart';
import '../../consent/lending_rules.dart';
import '../../phone/personal.dart';
import '../lending_failure.dart';
import 'hermes_capabilities.dart';
import 'hermes_sharing.dart';

final class HermesCalendar {
  const HermesCalendar(this._desk);

  static const Duration _maxRange = Duration(days: 31);

  final HermesDesk _desk;

  Future<DeviceData> read(ReadEvents operation, HermesCall call) {
    final ReadEvents(:start, :end, :calendarIds) = operation;
    if (!end.isAfter(start)) {
      throw const LendingFailure('"end" must be after "start".');
    }
    // An hour more, because a month with a change to winter time has it.
    if (end.difference(start) > _maxRange + const Duration(hours: 1)) {
      throw const LendingFailure('At most 31 days can be read at once.');
    }
    Set<String>? allowedIn(LendingRules rules) {
      final allowed = calendarsFor(rules, call.sharing, calendarIds);
      if (allowed == null || allowed.isNotEmpty) return allowed;
      throw const LendingFailure('None of these calendars is shared with you.');
    }

    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.readEvents,
        from: start,
        to: end,
      ),
      // No question about what the answer would be empty for.
      describe: (rules) async {
        allowedIn(rules);
        return null;
      },
      (rules, _) async {
        final allowed = allowedIn(rules);
        final events = await _desk.phone.calendars.events(
          from: _local(start),
          to: _local(end),
          calendarIds: allowed,
        );
        final shared = [
          for (final event in events)
            if (allowed?.contains(event.calendarId) ?? true) event,
        ];
        return fittingPage(
          min(shared.length, CalendarEventsData.maxEvents),
          (count, notes) => CalendarEventsData([
            for (final event in shared.take(count)) _item(event, notes),
          ], isTruncated: shared.length > count),
        );
      },
      cancel: call.cancel,
      begin: call.begin,
    );
  }

  Future<DeviceData> create(CreateEvent operation, HermesCall call) {
    final title = limitedText(operation.title.trim(), 'title', 1000);
    if (title.isEmpty) throw const LendingFailure('"title" is empty.');
    final notes = limitedText(operation.notes ?? '', 'notes', 8000);
    if (!operation.end.isAfter(operation.start)) {
      throw const LendingFailure('"end" must be after "start".');
    }
    Future<PhoneCalendar> target(LendingRules rules) async => _target(
      await _desk.phone.calendars.list(),
      calendarsFor(rules, call.sharing),
      operation.calendarId,
    );
    String? shown;
    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.createEvent,
        detail: cardLines([title, operation.calendarId, notes]),
        from: operation.start,
        to: operation.end,
      ),
      describe: (rules) async {
        final calendar = await target(rules);
        shown = calendar.id;
        return cardLines([title, '→ ${calendar.title}', notes]);
      },
      (rules, cancel) async {
        final calendar = await target(rules);
        checkShown(shown, calendar.id);
        cancel.throwIfCancelled();
        final event = await _desk.phone.calendars.create(
          EventDraft(
            title: title,
            start: _local(operation.start),
            end: _local(operation.end),
            calendarId: calendar.id,
            notes: notes.isEmpty ? null : notes,
          ),
        );
        return CreatedData(event.id);
      },
      cancel: call.cancel,
      begin: call.begin,
    );
  }

  /// The calendar asked for, or else the default one, or else the only one.
  PhoneCalendar _target(
    List<PhoneCalendar> all,
    Set<String>? allowed,
    String? id,
  ) {
    final writable = [
      for (final calendar in all)
        if (calendar.isWritable && (allowed?.contains(calendar.id) ?? true))
          calendar,
    ];
    if (writable.isEmpty) {
      throw const LendingFailure(
        'No calendar that can be changed is shared with you.',
      );
    }
    if (id != null && id != allCalendars) {
      return writable.where((calendar) => calendar.id == id).firstOrNull ??
          (throw LendingFailure(
            'You cannot add to this calendar. Use one of ${_names(writable)}.',
          ));
    }
    return writable.where((calendar) => calendar.isDefault).firstOrNull ??
        (writable.length == 1
            ? writable.single
            : throw LendingFailure(
                'Say which calendar: "calendar_id" is one of '
                '${_names(writable)}.',
              ));
  }

  static String _names(List<PhoneCalendar> calendars) => [
    for (final calendar in calendars.take(20))
      '${calendar.id} (${shortened(calendar.title, 60)})',
  ].join(', ');

  CalendarEventItem _item(CalendarEvent event, int notes) => CalendarEventItem(
    id: event.id,
    title: shortened(event.title, 300),
    start: _local(event.start),
    end: _local(event.end),
    isAllDay: event.isAllDay,
    calendarId: event.calendarId,
    calendarTitle: switch (event.calendarTitle) {
      null => null,
      final title => shortened(title, 100),
    },
    location: notesOf(event.location, 300),
    notes: notesOf(event.notes, notes),
  );

  DateTime _local(DateTime instant) => _desk.zone.dateTime(instant);
}
