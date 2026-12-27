import 'package:fc_core/fc_core.dart';

import '../node_error.dart';
import '../node_operation.dart';

/// Reads a required text; [area] is the first word of the error code.
String _required(JsonMap json, String key, String area) =>
    json.text(key)?.trim() ??
    (throw NodeCommandException('${area}_INVALID', '$key required'));

/// Parameters of `contacts.search`.
final class ContactsQuery {
  const ContactsQuery({this.query, this.limit = 25});

  factory ContactsQuery.fromJson(JsonMap json) => ContactsQuery(
    query: json.text('query')?.trim(),
    limit: clampedInt(json, 'limit', orElse: 25, min: 1, max: 200),
  );

  /// Part of a name. Null returns the first contacts.
  final String? query;
  final int limit;
}

/// A contact on the phone.
final class Contact {
  const Contact({
    required this.identifier,
    required this.displayName,
    this.givenName = '',
    this.familyName = '',
    this.organizationName = '',
    this.phoneNumbers = const [],
    this.emails = const [],
  });

  final String identifier;
  final String displayName;
  final String givenName;
  final String familyName;
  final String organizationName;
  final List<String> phoneNumbers;
  final List<String> emails;

  JsonMap toJson() => {
    'identifier': identifier,
    'displayName': displayName,
    'givenName': givenName,
    'familyName': familyName,
    'organizationName': organizationName,
    'phoneNumbers': phoneNumbers,
    'emails': emails,
  };
}

JsonMap contactsToJson(List<Contact> contacts) => {
  'contacts': [for (final c in contacts) c.toJson()],
};

/// Parameters of `contacts.add`. If a phone number or address is known
/// already, return that contact instead of adding a second one.
final class NewContact {
  const NewContact({
    this.givenName,
    this.familyName,
    this.organizationName,
    this.displayName,
    this.phoneNumbers = const [],
    this.emails = const [],
  });

  factory NewContact.fromJson(JsonMap json) {
    List<String> texts(String key) => [
      for (final value in json.strings(key))
        if (value.trim().isNotEmpty) value.trim(),
    ];
    final contact = NewContact(
      givenName: json.text('givenName')?.trim(),
      familyName: json.text('familyName')?.trim(),
      organizationName: json.text('organizationName')?.trim(),
      displayName: json.text('displayName')?.trim(),
      phoneNumbers: texts('phoneNumbers'),
      emails: texts('emails'),
    );
    final names = [
      contact.givenName,
      contact.familyName,
      contact.organizationName,
      contact.displayName,
    ];
    if (names.every((n) => n == null) &&
        contact.phoneNumbers.isEmpty &&
        contact.emails.isEmpty) {
      throw const NodeCommandException(
        'CONTACTS_INVALID',
        'include a name, organization, phone, or email',
      );
    }
    return contact;
  }

  final String? givenName;
  final String? familyName;
  final String? organizationName;
  final String? displayName;
  final List<String> phoneNumbers;
  final List<String> emails;
}

/// Parameters of `calendar.events`.
final class CalendarQuery {
  const CalendarQuery({this.start, this.end, this.limit = 50});

  factory CalendarQuery.fromJson(JsonMap json) => CalendarQuery(
    start: isoTime(json, 'startISO'),
    end: isoTime(json, 'endISO'),
    limit: clampedInt(json, 'limit', orElse: 50, min: 1, max: 500),
  );

  /// Null means now.
  final DateTime? start;

  /// Null means seven days after [start].
  final DateTime? end;
  final int limit;
}

/// An event of the phone's calendar.
final class CalendarEvent {
  const CalendarEvent({
    required this.identifier,
    required this.title,
    required this.start,
    required this.end,
    this.isAllDay = false,
    this.location,
    this.calendarTitle,
  });

  final String identifier;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool isAllDay;
  final String? location;
  final String? calendarTitle;

  JsonMap toJson() => {
    'identifier': identifier,
    'title': title,
    'startISO': isoText(start),
    'endISO': isoText(end),
    'isAllDay': isAllDay,
    'location': ?location,
    'calendarTitle': ?calendarTitle,
  };
}

JsonMap eventsToJson(List<CalendarEvent> events) => {
  'events': [for (final e in events) e.toJson()],
};

/// Parameters of `calendar.add`.
final class NewCalendarEvent {
  const NewCalendarEvent({
    required this.title,
    required this.start,
    required this.end,
    this.isAllDay = false,
    this.location,
    this.notes,
    this.calendarId,
    this.calendarTitle,
  });

  factory NewCalendarEvent.fromJson(JsonMap json) {
    const area = 'CALENDAR';
    final title = _required(json, 'title', area);
    DateTime time(String key) =>
        isoTime(json, key) ??
        (throw NodeCommandException('${area}_INVALID', '$key required'));
    final start = time('startISO');
    final end = time('endISO');
    if (!end.isAfter(start)) {
      throw const NodeCommandException(
        'CALENDAR_INVALID',
        'endISO must be after startISO',
      );
    }
    return NewCalendarEvent(
      title: title,
      start: start,
      end: end,
      isAllDay: json.flag('isAllDay'),
      location: json.text('location'),
      notes: json.text('notes'),
      calendarId: json.text('calendarId'),
      calendarTitle: json.text('calendarTitle'),
    );
  }

  final String title;
  final DateTime start;
  final DateTime end;
  final bool isAllDay;
  final String? location;
  final String? notes;

  /// If given, this calendar and no other; answer `CALENDAR_NOT_FOUND` if it
  /// does not exist.
  final String? calendarId;
  final String? calendarTitle;
}

enum ReminderFilter { incomplete, completed, all }

/// Parameters of `reminders.list`.
final class RemindersQuery {
  const RemindersQuery({
    this.filter = ReminderFilter.incomplete,
    this.limit = 50,
  });

  factory RemindersQuery.fromJson(JsonMap json) => RemindersQuery(
    filter:
        ReminderFilter.values.asNameMap()[json.str('status')] ??
        ReminderFilter.incomplete,
    limit: clampedInt(json, 'limit', orElse: 50, min: 1, max: 500),
  );

  final ReminderFilter filter;
  final int limit;
}

/// A reminder on the phone.
final class Reminder {
  const Reminder({
    required this.identifier,
    required this.title,
    required this.isCompleted,
    this.due,
    this.listName,
    this.notes,
  });

  final String identifier;
  final String title;
  final bool isCompleted;
  final DateTime? due;
  final String? listName;
  final String? notes;

  JsonMap toJson() => {
    'identifier': identifier,
    'title': title,
    'completed': isCompleted,
    'dueISO': ?isoText(due),
    'listName': ?listName,
    'notes': ?notes,
  };
}

JsonMap remindersToJson(List<Reminder> reminders) => {
  'reminders': [for (final r in reminders) r.toJson()],
};

/// Parameters of `reminders.add`.
final class NewReminder {
  const NewReminder({
    required this.title,
    this.due,
    this.notes,
    this.listId,
    this.listName,
  });

  factory NewReminder.fromJson(JsonMap json) {
    const area = 'REMINDERS';
    final due = isoTime(json, 'dueISO');
    if (due == null && json.text('dueISO') != null) {
      throw const NodeCommandException(
        '${area}_INVALID',
        'dueISO must be ISO-8601',
      );
    }
    return NewReminder(
      title: _required(json, 'title', area),
      due: due,
      notes: json.text('notes'),
      listId: json.text('listId'),
      listName: json.text('listName'),
    );
  }

  final String title;
  final DateTime? due;
  final String? notes;

  /// If given, this list and no other; answer `REMINDERS_LIST_NOT_FOUND` if it
  /// does not exist.
  final String? listId;
  final String? listName;
}
