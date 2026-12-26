/// Calendar tools for FlutterClaw agents.
///
/// Read and create calendar events via device_calendar.
library;

import 'dart:convert';

import 'package:device_calendar_plus/device_calendar_plus.dart';
import 'registry.dart';

final _calPlugin = DeviceCalendar.instance;

/// List calendar events within a date range.
class CalendarListEventsTool extends Tool {
  @override
  String get name => 'calendar_list_events';

  @override
  String get description =>
      'List calendar events between two dates. '
      'If no calendar_id is given, events from all calendars are returned. '
      'Requires calendar permission (will prompt the user if needed).';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'start_date': {
            'type': 'string',
            'description': 'Start of the date range (ISO 8601), e.g. "2025-03-14".',
          },
          'end_date': {
            'type': 'string',
            'description': 'End of the date range (ISO 8601), e.g. "2025-03-21".',
          },
          'calendar_id': {
            'type': 'string',
            'description': 'Optional calendar ID to filter. Omit to query all calendars.',
          },
        },
        'required': ['start_date', 'end_date'],
      };

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final startStr = (args['start_date'] as String?)?.trim() ?? '';
    final endStr = (args['end_date'] as String?)?.trim() ?? '';
    final calendarId = (args['calendar_id'] as String?)?.trim();

    if (startStr.isEmpty) return ToolResult.error('start_date is required');
    if (endStr.isEmpty) return ToolResult.error('end_date is required');

    final startDate = DateTime.tryParse(startStr);
    final endDate = DateTime.tryParse(endStr);
    if (startDate == null) return ToolResult.error('Invalid start_date format');
    if (endDate == null) return ToolResult.error('Invalid end_date format');

    try {
      final permResult = await _calPlugin.requestPermissions();
      if (permResult != CalendarPermissionStatus.granted) {
        return ToolResult.error(
          'Calendar permission denied. Please grant access in Settings.',
        );
      }

      final calendars = {
        for (final c in await _calPlugin.listCalendars()) c.id: c.name,
      };
      final raw = await _calPlugin.listEvents(
        startDate,
        endDate.add(const Duration(days: 1)),
        calendarIds: calendarId == null ? null : [calendarId],
      );
      final events = <Map<String, dynamic>>[
        for (final e in raw)
          {
            'id': e.eventId,
            'calendar_id': e.calendarId,
            'calendar_name': calendars[e.calendarId],
            'title': e.title,
            'start': e.startDate.toIso8601String(),
            'end': e.endDate.toIso8601String(),
            'all_day': e.isAllDay,
            'location': e.location,
            'description': e.description,
          },
      ];

      events.sort((a, b) =>
          (a['start'] as String? ?? '').compareTo(b['start'] as String? ?? ''));

      if (events.isEmpty) {
        return ToolResult.success('No events found in the requested date range.');
      }
      return ToolResult.success(jsonEncode(events));
    } catch (e) {
      return ToolResult.error('Calendar error: $e');
    }
  }
}

/// Create a new calendar event.
class CalendarCreateEventTool extends Tool {
  @override
  String get name => 'calendar_create_event';

  @override
  String get description =>
      'Create a new event in the device calendar. '
      'If calendar_id is omitted, the default (first writable) calendar is used. '
      'Returns the ID of the created event.';

  @override
  Map<String, dynamic> get parameters => {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': 'Event title.'},
          'start_date': {
            'type': 'string',
            'description': 'Event start (ISO 8601), e.g. "2025-03-14T10:00:00".',
          },
          'end_date': {
            'type': 'string',
            'description': 'Event end (ISO 8601), e.g. "2025-03-14T11:00:00".',
          },
          'calendar_id': {
            'type': 'string',
            'description': 'Target calendar ID (omit for default calendar).',
          },
          'location': {
            'type': 'string',
            'description': 'Optional event location.',
          },
          'description': {
            'type': 'string',
            'description': 'Optional event description/notes.',
          },
          'reminder_minutes': {
            'type': 'integer',
            'description': 'Minutes before event to trigger a reminder (e.g. 15).',
          },
        },
        'required': ['title', 'start_date', 'end_date'],
      };

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final title = (args['title'] as String?)?.trim() ?? '';
    final startStr = (args['start_date'] as String?)?.trim() ?? '';
    final endStr = (args['end_date'] as String?)?.trim() ?? '';

    if (title.isEmpty) return ToolResult.error('title is required');
    if (startStr.isEmpty) return ToolResult.error('start_date is required');
    if (endStr.isEmpty) return ToolResult.error('end_date is required');

    final startDate = DateTime.tryParse(startStr);
    final endDate = DateTime.tryParse(endStr);
    if (startDate == null) return ToolResult.error('Invalid start_date format');
    if (endDate == null) return ToolResult.error('Invalid end_date format');

    try {
      final permResult = await _calPlugin.requestPermissions();
      if (permResult != CalendarPermissionStatus.granted) {
        return ToolResult.error(
          'Calendar permission denied. Please grant access in Settings.',
        );
      }

      var calId = (args['calendar_id'] as String?)?.trim();
      if (calId != null && calId.isEmpty) calId = null; // null = default
      final reminderMin = (args['reminder_minutes'] as num?)?.toInt();

      final eventId = await _calPlugin.createEvent(
        calendarId: calId,
        title: title,
        startDate: startDate,
        endDate: endDate,
        location: (args['location'] as String?)?.trim(),
        description: (args['description'] as String?)?.trim(),
        reminders: reminderMin == null
            ? null
            : [Duration(minutes: reminderMin)],
      );
      return ToolResult.success(
        'Event created. id=$eventId, title="$title", '
        'start=$startStr, end=$endStr',
      );
    } catch (e) {
      return ToolResult.error('Calendar error: $e');
    }
  }
}
