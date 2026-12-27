import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/personal.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'event_times.dart';
import 'event_view.dart';

/// The calendars of the phone.
final class CalendarTool extends PhoneTool {
  const CalendarTool();

  static const int _maxDays = 366;

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.calendar)) return null;
    final refusal = refusalOf(phone, PhoneAbility.calendar);
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      actionRisks: const {
        'calendars': ToolRisk.readPrivate,
        'events': ToolRisk.readPrivate,
        'create': ToolRisk.write,
        'update': ToolRisk.write,
        'delete': ToolRisk.control,
      },
      descriptor: ToolDescriptor(
        name: 'calendar',
        toolset: 'personal',
        risk: ToolRisk.control,
        isEager: true,
        hasUntrustedOutput: true,
        description:
            'The calendars of this phone. events lists from start to end, or '
            'the next days (7 if neither). create needs title and start; '
            'update and delete need the id from events and change only that '
            'occurrence of a repeated event. Times are local, ISO 8601.'
            '${phone.abilities.contains(PhoneAbility.reminders) ? '' : routinesRemind}',
        parameters: schema(
          {
            'action': action(const [
              'calendars',
              'events',
              'create',
              'update',
              'delete',
            ]),
            'start': string('Date or time'),
            'end': string('Date (inclusive) or time'),
            'days': integer('events: length from start'),
            'query': string('events: only those with this text'),
            'calendar_ids': array(string(), 'events: only these'),
            'limit': integer('events: default 30'),
            'id': string(),
            'title': string('delete: the title it has'),
            'all_day': boolean(),
            'calendar_id': string('Where to create or move it'),
            'location': string('update: empty removes'),
            'notes': string('update: empty removes'),
            'link': string(),
            'alert_minutes': integer('Remind this long before'),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', const [
      'calendars',
      'events',
      'create',
      'update',
      'delete',
    ]);
    await request.need(PhoneAbility.calendar);
    return switch (action) {
      'calendars' => _calendars(request),
      'events' => _events(request),
      'create' => _create(request),
      'update' => _update(request),
      _ => _delete(request),
    };
  }

  Future<ToolResult> _calendars(ToolRequest request) async {
    final calendars = await request.wait(request.phone.calendars.list());
    return answer({
      'calendars': [
        for (final calendar in calendars)
          withoutNulls({
            'id': calendar.id,
            'title': calendar.title,
            'account': calendar.account,
            'writable': calendar.isWritable,
            if (calendar.isDefault) 'default': true,
          }),
      ],
    }, summary: '${calendars.length} calendars');
  }

  Future<ToolResult> _events(ToolRequest request) async {
    final args = request.arguments;
    final zone = request.zone;
    final start = args.moment('start');
    final from = start?.instant ?? zone.dateTime(request.clock.now());
    final end = args.moment('end');
    final days = args.integer('days', min: 1, max: _maxDays) ?? 7;
    final to = end != null
        ? (end.isDate ? zone.startOfDay(end.instant, 1) : end.instant)
        : (start?.isDate ?? false)
        ? zone.startOfDay(from, days)
        : zone.dateTime(from.add(Duration(days: days)));
    if (!to.isAfter(from)) {
      throw const PhoneToolError('The end must be after the start.');
    }
    if (to.difference(from) > const Duration(days: _maxDays + 1)) {
      throw const PhoneToolError('At most one year can be listed at once.');
    }
    final ids = args.texts('calendar_ids');
    final query = args.text('query', max: 200)?.toLowerCase();
    final limit = args.integer('limit', min: 1, max: 100) ?? 30;
    var events = await request.wait(
      request.phone.calendars.events(
        from: from,
        to: to,
        calendarIds: ids?.toSet(),
      ),
    );
    if (query != null) {
      bool has(String? text) => text?.toLowerCase().contains(query) ?? false;
      events = [
        for (final event in events)
          if (has(event.title) || has(event.location) || has(event.notes))
            event,
      ];
    }
    return answer({
      'from': zone.text(from),
      'to': zone.text(to),
      'events': [
        for (final event in events.take(limit)) eventJson(event, zone),
      ],
      'more': events.length > limit ? events.length - limit : null,
    }, summary: '${events.length} events');
  }

  Future<ToolResult> _create(ToolRequest request) async {
    final args = request.arguments;
    final title = args.require('title', max: 500);
    final times = newEventTimes(args, request.zone);
    final event = await request.wait(
      request.phone.calendars.create(
        EventDraft(
          title: title,
          start: times.start,
          end: times.end,
          isAllDay: times.isAllDay,
          calendarId: args.text('calendar_id', max: 500),
          location: args.text('location', max: 2000),
          notes: args.text('notes', max: 8000),
          link: args.text('link', max: 2000),
          alert: _alert(args),
        ),
      ),
    );
    return answer({
      'created': eventJson(event, request.zone),
    }, summary: 'Event created');
  }

  Future<ToolResult> _update(ToolRequest request) async {
    final args = request.arguments;
    final event = await _existing(request);
    final times = changedEventTimes(args, event, request.zone);
    final changes = EventDraft(
      title: args.text('title', max: 500),
      start: times?.start,
      end: times?.end,
      isAllDay: times?.isAllDay,
      calendarId: args.text('calendar_id', max: 500),
      location: args.text('location', max: 2000, mayBeEmpty: true),
      notes: args.text('notes', max: 8000, mayBeEmpty: true),
      link: args.text('link', max: 2000, mayBeEmpty: true),
      alert: _alert(args),
    );
    if (times == null &&
        changes.title == null &&
        changes.calendarId == null &&
        changes.location == null &&
        changes.notes == null &&
        changes.link == null &&
        changes.alert == null) {
      throw const PhoneToolError('Say what to change.');
    }
    final changed = await request.wait(
      request.phone.calendars.update(event.id, changes),
    );
    return answer({
      'updated': eventJson(changed, request.zone),
      'note': event.isRepeated
          ? 'Only this occurrence of the repeated event was changed.'
          : null,
    }, summary: 'Event changed');
  }

  Future<ToolResult> _delete(ToolRequest request) async {
    final title = request.arguments.require('title', max: 1000);
    final event = await _existing(request);
    checkMeant(title, event.title);
    await request.wait(request.phone.calendars.delete(event.id));
    return answer({
      'deleted': {
        'title': event.title,
        'start': eventJson(event, request.zone)['start'],
      },
      'note': event.isRepeated
          ? 'Only this occurrence of the repeated event was deleted.'
          : null,
    }, summary: 'Event deleted');
  }

  Future<CalendarEvent> _existing(ToolRequest request) async {
    final id = request.arguments.require('id', max: 500);
    final event = await request.wait(request.phone.calendars.read(id));
    if (event == null) {
      throw const PhoneToolError(
        'There is no event with that id. List the events again.',
      );
    }
    if (!event.isWritable) {
      throw const PhoneToolError(
        'This event belongs to a calendar that cannot be changed.',
      );
    }
    return event;
  }

  static Duration? _alert(Arguments args) {
    final minutes = args.integer('alert_minutes', min: 0, max: 40320);
    return minutes == null ? null : Duration(minutes: minutes);
  }
}
