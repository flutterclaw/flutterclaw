import 'package:fc_runtime/fc_runtime.dart' show ToolActionSummary;

import '../../phone/ability.dart';
import '../../phone/personal.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import 'event_times.dart';

/// What the user reads about a call of the tool `calendar`.
Future<ToolActionSummary> calendarCard(
  ToolRequest request,
  String action,
) async {
  final args = request.arguments;
  switch (action) {
    case 'calendars':
      return card(
        'See the names of your calendars',
        operation: action,
        explanation: 'It does not see what is in them.',
        always: _reading,
      );
    case 'events':
      final (:from, :to) = listedPeriod(request);
      return card(
        'See the events in your calendar',
        operation: action,
        explanation: 'It sees what is in your calendar in this time.',
        lines: [
          '${shownTime(from, request.zone)} to ${shownTime(to, request.zone)}',
          detail('Only with the text', args.text('query', max: 200)),
        ],
        always: _reading,
      );
    case 'create':
      final times = newEventTimes(args, request.zone);
      final calendar = await _calendarName(request);
      return card(
        'Add an event to your calendar',
        operation: action,
        explanation: 'It adds this event to your calendar.',
        lines: [
          quoted(args.require('title', max: 500), max: 500),
          _span(times, request.zone),
          ?calendar,
          detail('Place', args.text('location', max: 2000)),
          detail('Link', args.text('link', max: 2000)),
          ?_reminds(args),
          detail('Notes', args.text('notes', max: 8000), max: 4000),
        ],
        canBeUndone: true,
        always: (scope: 'create', label: 'adding events to your calendar'),
      );
    case 'update':
      return _describeUpdate(request);
    default:
      final title = args.require('title', max: 1000);
      final event = await _meant(request);
      return card(
        'Delete an event from your calendar',
        operation: action,
        explanation: event == null
            ? unknownToPhone
            : 'It deletes this event from your calendar.',
        lines: event == null
            ? [quoted(title, max: 500)]
            : [
                ..._shown(event, request.zone),
                detail('Place', event.location, max: 300),
              ],
        canBeUndone: false,
      );
  }
}

Future<ToolActionSummary> _describeUpdate(ToolRequest request) async {
  final args = request.arguments;
  final event = await _meant(request);
  final calendar = await _calendarName(request);
  final times = event == null
      ? null
      : changedEventTimes(args, event, request.zone);
  return card(
    'Change an event in your calendar',
    operation: 'update',
    explanation: event == null
        ? unknownToPhone
        : 'It changes this event in your calendar.',
    lines: [
      if (event == null)
        'An event that was not found'
      else
        ..._shown(event, request.zone),
      if (args.text('title', max: 500) case final title?)
        'New title: ${quoted(title, max: 500)}',
      if (times != null)
        'New time: ${_span(times, request.zone)}'
      else if (event == null) ...[
        detail('New start', args.text('start', max: 40)),
        detail('New end', args.text('end', max: 40)),
      ],
      if (calendar != null) 'New calendar: $calendar',
      ...changed(
        'Place',
        args.text('location', max: 2000, mayBeEmpty: true),
        event?.location,
      ),
      ...changed(
        'Link',
        args.text('link', max: 2000, mayBeEmpty: true),
        event?.link,
      ),
      ?_reminds(args),
      ...changed(
        'Notes',
        args.text('notes', max: 8000, mayBeEmpty: true),
        event?.notes,
      ),
    ],
    always: (scope: 'update', label: 'changing events in your calendar'),
  );
}

const Always _reading = (scope: 'read', label: 'looking at your calendar');

Future<CalendarEvent?> _meant(ToolRequest request) {
  final id = request.arguments.require('id', max: 500);
  return request.find(
    PhoneAbility.calendar,
    () => request.phone.calendars.read(id),
  );
}

/// The calendar the arguments name, or null when they name none.
Future<String?> _calendarName(ToolRequest request) async {
  final id = request.arguments.text('calendar_id', max: 500);
  if (id == null) return null;
  final all = await request.find(
    PhoneAbility.calendar,
    request.phone.calendars.list,
  );
  final calendar = all?.where((calendar) => calendar.id == id).firstOrNull;
  if (calendar == null) return 'Calendar with the id ${quoted(id)}';
  final account = calendar.account;
  return 'Calendar ${quoted(calendar.title)}'
      '${account == null ? '' : ' of ${quoted(account)}'}';
}

List<String?> _shown(CalendarEvent event, LocalZone zone) => [
  quoted(event.title, max: 500),
  shownSpan(event.start, event.end, zone, isAllDay: event.isAllDay),
  if (event.isRepeated) 'Only this occurrence of a repeated event',
  if (event.calendarTitle case final title?) 'Calendar ${quoted(title)}',
  if (event.attendees.isNotEmpty)
    'With: ${event.attendees.take(10).map((who) => quoted(who, max: 80)).join(', ')}'
        '${event.attendees.length > 10 ? ' and ${event.attendees.length - 10} more' : ''}',
];

String _span(EventTimes times, LocalZone zone) =>
    shownSpan(times.start, times.end, zone, isAllDay: times.isAllDay);

String? _reminds(Arguments args) => switch (alertOf(args)) {
  null => null,
  Duration.zero => 'The phone reminds you when it starts',
  final before => 'The phone reminds you ${shownLength(before)} before',
};
