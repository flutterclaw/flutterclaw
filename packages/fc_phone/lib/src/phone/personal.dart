import 'package:meta/meta.dart';

/// The calendars of the phone, of every account.
abstract interface class Calendars {
  Future<List<PhoneCalendar>> list();

  /// Events that touch the time between [from] and [to], sorted by their start,
  /// with those that begin at [from] and have no length. A repeated event is
  /// there once for every time it takes place.
  Future<List<CalendarEvent>> events({
    required DateTime from,
    required DateTime to,

    /// Null for all that are visible in the calendar app.
    Set<String>? calendarIds,
  });

  /// Null when it does not exist any more.
  Future<CalendarEvent?> read(String id);

  Future<CalendarEvent> create(EventDraft draft);

  /// Changes what is not null in [changes], and of a repeated event only the
  /// occurrence with that [id].
  Future<CalendarEvent> update(String id, EventDraft changes);

  /// Deletes this event, and of a repeated one only this occurrence.
  Future<void> delete(String id);
}

@immutable
final class PhoneCalendar {
  const PhoneCalendar({
    required this.id,
    required this.title,
    this.account,
    this.isWritable = true,
    this.isDefault = false,
  });

  final String id;
  final String title;

  /// For example `vera@example.org`, to tell calendars of the same name apart.
  final String? account;
  final bool isWritable;

  /// New events go here unless told otherwise.
  final bool isDefault;
}

@immutable
final class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.calendarId,
    required this.title,
    required this.start,
    required this.end,
    this.calendarTitle,
    this.isAllDay = false,
    this.isRepeated = false,
    this.isWritable = true,
    this.location,
    this.notes,
    this.link,
    this.attendees = const [],
  });

  /// Of this occurrence. Good for [Calendars.read], update and delete.
  final String id;
  final String calendarId;
  final String? calendarTitle;
  final String title;

  /// Local time. Midnight of the first day for an event of whole days.
  final DateTime start;

  /// The first moment after it: midnight after the last day for an event of
  /// whole days.
  final DateTime end;
  final bool isAllDay;
  final bool isRepeated;
  final bool isWritable;
  final String? location;
  final String? notes;
  final String? link;

  /// Names, or addresses where there is no name.
  final List<String> attendees;
}

/// A new event, or the changes to one. What is null is left as it is.
@immutable
final class EventDraft {
  const EventDraft({
    this.title,
    this.start,
    this.end,
    this.isAllDay,
    this.calendarId,
    this.location,
    this.notes,
    this.link,
    this.alert,
  });

  /// A new event needs it.
  final String? title;
  final DateTime? start;

  /// Of a new event an hour, or a day, after [start] if null.
  final DateTime? end;
  final bool? isAllDay;

  /// Of a new event the default calendar if null.
  final String? calendarId;

  /// Empty removes it, like [notes] and [link].
  final String? location;
  final String? notes;
  final String? link;

  /// How long before the start the phone reminds the user.
  final Duration? alert;
}

/// Reminders of the system, which only Apple has.
abstract interface class Reminders {
  Future<List<ReminderList>> lists();

  /// Incomplete ones come soonest due first with undated ones last, completed
  /// ones latest first.
  Future<List<Reminder>> find(ReminderSearch search);

  /// Null when it does not exist any more.
  Future<Reminder?> read(String id);

  Future<Reminder> create(ReminderDraft draft);

  /// Changes what is not null in [changes].
  Future<Reminder> update(String id, ReminderDraft changes);

  Future<void> delete(String id);
}

@immutable
final class ReminderList {
  const ReminderList({
    required this.id,
    required this.title,
    this.isWritable = true,
    this.isDefault = false,
  });

  final String id;
  final String title;
  final bool isWritable;
  final bool isDefault;
}

enum ReminderState { open, completed, all }

@immutable
final class ReminderSearch {
  const ReminderSearch({
    this.state = ReminderState.open,
    this.text,
    this.listIds,
    this.dueFrom,
    this.dueBefore,
    this.completedFrom,
    this.completedBefore,
    this.includeUndated = true,
  });

  final ReminderState state;

  /// In the title or the notes, whatever the case.
  final String? text;

  /// Null for all.
  final Set<String>? listIds;
  final DateTime? dueFrom;
  final DateTime? dueBefore;
  final DateTime? completedFrom;
  final DateTime? completedBefore;
  final bool includeUndated;
}

enum Urgency { none, low, medium, high }

@immutable
final class Reminder {
  const Reminder({
    required this.id,
    required this.listId,
    required this.title,
    this.listTitle,
    this.notes,
    this.due,
    this.hasTime = false,
    this.urgency = Urgency.none,
    this.completedAt,
  });

  final String id;
  final String listId;
  final String? listTitle;
  final String title;
  final String? notes;

  /// Local time.
  final DateTime? due;

  /// Whether the phone rings at [due]. False for one that is due on a day.
  final bool hasTime;
  final Urgency urgency;

  /// Null while it is open.
  final DateTime? completedAt;
}

/// A new reminder, or the changes to one. What is null is left as it is.
@immutable
final class ReminderDraft {
  const ReminderDraft({
    this.title,
    this.notes,
    this.due,
    this.hasTime = true,
    this.removeDue = false,
    this.listId,
    this.urgency,
    this.isCompleted,
  });

  /// A new reminder needs it.
  final String? title;

  /// Empty removes them.
  final String? notes;
  final DateTime? due;

  /// Belongs to [due]. False for a reminder that is due on a day.
  final bool hasTime;
  final bool removeDue;
  final String? listId;
  final Urgency? urgency;
  final bool? isCompleted;
}

abstract interface class AddressBook {
  /// Contacts with [text] in a name, a company, an address or a number; the
  /// best matches first. Numbers match however they are written. An empty text
  /// gives the first ones by name.
  Future<List<PhoneContact>> search(String text, {int limit = 10});

  /// Null when it does not exist any more.
  Future<PhoneContact?> read(String id);

  Future<PhoneContact> create(ContactDraft draft);

  /// Changes what is not null in [changes]. A list replaces the present one.
  Future<PhoneContact> update(String id, ContactDraft changes);
}

@immutable
final class PhoneContact {
  const PhoneContact({
    required this.id,
    required this.name,
    this.givenName = '',
    this.familyName = '',
    this.company,
    this.jobTitle,
    this.phones = const [],
    this.emails = const [],
    this.addresses = const [],
    this.birthday,
    this.notes,
  });

  final String id;
  final String name;
  final String givenName;
  final String familyName;
  final String? company;
  final String? jobTitle;
  final List<Labeled> phones;
  final List<Labeled> emails;
  final List<Labeled> addresses;

  /// As `YYYY-MM-DD`, or `--MM-DD` without a year.
  final String? birthday;
  final String? notes;
}

/// A number or an address with what it is for, such as `mobile` or `work`.
@immutable
final class Labeled {
  const Labeled(this.value, [this.label]);

  final String value;
  final String? label;
}

/// A new contact, or the changes to one. What is null is left as it is.
@immutable
final class ContactDraft {
  const ContactDraft({
    this.givenName,
    this.familyName,
    this.company,
    this.jobTitle,
    this.phones,
    this.emails,
    this.addresses,
    this.birthday,
    this.notes,
  });

  final String? givenName;
  final String? familyName;
  final String? company;
  final String? jobTitle;
  final List<Labeled>? phones;
  final List<Labeled>? emails;
  final List<Labeled>? addresses;
  final String? birthday;
  final String? notes;
}
