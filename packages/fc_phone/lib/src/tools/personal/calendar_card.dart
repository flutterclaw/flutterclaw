import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolActionSummary;

import '../../phone/ability.dart';
import '../../phone/personal.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import 'contact_words.dart' show notesWords;
import 'event_times.dart';

/// What the user reads about a call of the tool `calendar`.
Future<ToolActionSummary> calendarCard(
  ToolRequest request,
  String action,
) async {
  final args = request.arguments;
  final say = request.say;
  final reading = (scope: 'read', label: say('looking at your calendar'));
  switch (action) {
    case 'calendars':
      return card(
        say,
        say('See the names of your calendars'),
        operation: action,
        explanation: say('It does not see what is in them.'),
        always: reading,
      );
    case 'events':
      final (:from, :to) = listedPeriod(request);
      return card(
        say,
        say('See the events in your calendar'),
        operation: action,
        explanation: say('It sees what is in your calendar in this time.'),
        lines: [
          shownPeriod(say, from, to, request.zone),
          detail(
            say,
            args.text('query', max: 200),
            (text) => say('Only with the text: {text}', {'text': text}),
          ),
        ],
        always: reading,
      );
    case 'create':
      final times = newEventTimes(args, request.zone);
      final calendar = await _calendarName(request);
      return card(
        say,
        say('Add an event to your calendar'),
        operation: action,
        explanation: say('It adds this event to your calendar.'),
        lines: [
          quoted(args.require('title', max: 500), max: 500),
          _span(say, times, request.zone),
          ?calendar,
          detail(
            say,
            args.text('location', max: 2000),
            (text) => say('Place: {text}', {'text': text}),
          ),
          detail(
            say,
            args.text('link', max: 2000),
            (text) => say('Link: {text}', {'text': text}),
          ),
          ?_reminds(say, args),
          detail(
            say,
            args.text('notes', max: 8000),
            (text) => say('Notes: {text}', {'text': text}),
            max: 4000,
          ),
        ],
        canBeUndone: true,
        always: (scope: 'create', label: say('adding events to your calendar')),
      );
    case 'update':
      return _describeUpdate(request);
    default:
      final title = args.require('title', max: 1000);
      final event = await _meant(request);
      return card(
        say,
        say('Delete an event from your calendar'),
        operation: action,
        explanation: event == null
            ? unknownToPhone(say)
            : say('It deletes this event from your calendar.'),
        lines: event == null
            ? [quoted(title, max: 500)]
            : [
                ..._shown(say, event, request.zone),
                detail(
                  say,
                  event.location,
                  (text) => say('Place: {text}', {'text': text}),
                  max: 300,
                ),
              ],
        canBeUndone: false,
      );
  }
}

Future<ToolActionSummary> _describeUpdate(ToolRequest request) async {
  final args = request.arguments;
  final say = request.say;
  final event = await _meant(request);
  final calendar = await _calendarName(request);
  final times = event == null
      ? null
      : changedEventTimes(args, event, request.zone);
  return card(
    say,
    say('Change an event in your calendar'),
    operation: 'update',
    explanation: event == null
        ? unknownToPhone(say)
        : say('It changes this event in your calendar.'),
    lines: [
      if (event == null)
        say('An event that was not found')
      else
        ..._shown(say, event, request.zone),
      if (args.text('title', max: 500) case final title?)
        say('New title: {title}', {'title': quoted(title, max: 500)}),
      if (times != null)
        say('New time: {time}', {'time': _span(say, times, request.zone)})
      else if (event == null) ...[
        detail(
          say,
          args.text('start', max: 40),
          (text) => say('New start: {text}', {'text': text}),
        ),
        detail(
          say,
          args.text('end', max: 40),
          (text) => say('New end: {text}', {'text': text}),
        ),
      ],
      if (calendar != null)
        say('New calendar: {calendar}', {'calendar': calendar}),
      ...changed(
        say,
        args.text('location', max: 2000, mayBeEmpty: true),
        event?.location,
        (
          isRemoved: say('Place: removed'),
          becomes: (text) => say('Place, new: {text}', {'text': text}),
          was: (text) => say('Place, until now: {text}', {'text': text}),
        ),
      ),
      ...changed(
        say,
        args.text('link', max: 2000, mayBeEmpty: true),
        event?.link,
        (
          isRemoved: say('Link: removed'),
          becomes: (text) => say('Link, new: {text}', {'text': text}),
          was: (text) => say('Link, until now: {text}', {'text': text}),
        ),
      ),
      ?_reminds(say, args),
      ...changed(
        say,
        args.text('notes', max: 8000, mayBeEmpty: true),
        event?.notes,
        notesWords(say),
      ),
    ],
    always: (scope: 'update', label: say('changing events in your calendar')),
  );
}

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
  final say = request.say;
  if (calendar == null) {
    return say('Calendar with the id {id}', {'id': quoted(id)});
  }
  final name = quoted(calendar.title);
  return switch (calendar.account) {
    null => say('Calendar {name}', {'name': name}),
    final account => say('Calendar {name} of {account}', {
      'name': name,
      'account': quoted(account),
    }),
  };
}

List<String?> _shown(Phrases say, CalendarEvent event, LocalZone zone) => [
  quoted(event.title, max: 500),
  shownSpan(say, event.start, event.end, zone, isAllDay: event.isAllDay),
  if (event.isRepeated) say('Only this occurrence of a repeated event'),
  if (event.calendarTitle case final title?)
    say('Calendar {name}', {'name': quoted(title)}),
  if (event.attendees.isNotEmpty) _with(say, event.attendees),
];

String _with(Phrases say, List<String> attendees) {
  final who = say.list(
    attendees.take(_mostNames).map((who) => quoted(who, max: 80)),
  );
  final more = attendees.length - _mostNames;
  return more > 0
      ? say('With: {who} and {count} more', {'who': who, 'count': more})
      : say('With: {who}', {'who': who});
}

const int _mostNames = 10;

String _span(Phrases say, EventTimes times, LocalZone zone) =>
    shownSpan(say, times.start, times.end, zone, isAllDay: times.isAllDay);

String? _reminds(Phrases say, Arguments args) => switch (alertOf(args)) {
  null => null,
  Duration.zero => say('The phone reminds you when it starts'),
  final before => say('The phone reminds you {time} before', {
    'time': say.length(before),
  }),
};
