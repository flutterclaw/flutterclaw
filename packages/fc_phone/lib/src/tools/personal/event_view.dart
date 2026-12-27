import 'package:fc_core/fc_core.dart';

import '../../phone/personal.dart';
import '../phone_tool.dart';
import '../support/output.dart';

/// An event as a model reads it. Whole days are dates, the last one included.
Map<String, Object?> eventJson(CalendarEvent event, LocalZone zone) {
  final String start;
  final String end;
  if (event.isAllDay) {
    start = zone.day(event.start);
    // Some calendars give a single day as one without length.
    final last = event.end.subtract(const Duration(hours: 1));
    end = last.isAfter(event.start) ? zone.day(last) : start;
  } else {
    start = zone.text(event.start);
    end = zone.text(event.end);
  }
  return withoutNulls({
    'id': event.id,
    'title': cut(event.title, 500),
    'start': start,
    'end': end,
    if (event.isAllDay) 'all_day': true,
    'calendar': event.calendarTitle,
    'location': present(cut(event.location, 300)),
    'notes': present(cut(event.notes, 500)),
    'link': present(cut(event.link, 500)),
    if (event.attendees.isNotEmpty)
      'attendees': [
        for (final attendee in event.attendees.take(20)) cut(attendee, 100),
      ],
    if (event.isRepeated) 'repeats': true,
    if (!event.isWritable) 'read_only': true,
  });
}
