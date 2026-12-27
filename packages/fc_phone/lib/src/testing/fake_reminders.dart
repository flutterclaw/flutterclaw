import '../phone/ability.dart';
import '../phone/personal.dart';
import '../phone/phone_error.dart';
import 'fake_control.dart';

/// Reminders in memory.
final class FakeReminders implements Reminders {
  FakeReminders(this._control);

  final FakeControl _control;
  final List<ReminderList> all = [
    const ReminderList(id: 'list-1', title: 'Reminders', isDefault: true),
  ];
  final List<Reminder> items = [];

  Reminder add(
    String title, {
    String listId = 'list-1',
    String? notes,
    DateTime? due,
    bool hasTime = false,
    Urgency urgency = Urgency.none,
    DateTime? completedAt,
  }) {
    final reminder = Reminder(
      id: _control.nextId('reminder'),
      listId: listId,
      listTitle: _list(listId)?.title,
      title: title,
      notes: notes,
      due: due,
      hasTime: hasTime,
      urgency: urgency,
      completedAt: completedAt,
    );
    items.add(reminder);
    return reminder;
  }

  @override
  Future<List<ReminderList>> lists() async {
    await _control.enter('reminders.lists', of: PhoneAbility.reminders);
    return List.of(all);
  }

  @override
  Future<List<Reminder>> find(ReminderSearch search) async {
    await _control.enter(
      'reminders.find',
      arguments: {'search': search},
      of: PhoneAbility.reminders,
    );
    final text = search.text?.toLowerCase();
    bool matches(Reminder reminder) {
      final done = reminder.completedAt;
      switch (search.state) {
        case ReminderState.open:
          if (done != null) return false;
        case ReminderState.completed:
          if (done == null) return false;
        case ReminderState.all:
      }
      if (search.listIds case final ids? when !ids.contains(reminder.listId)) {
        return false;
      }
      if (text != null &&
          !reminder.title.toLowerCase().contains(text) &&
          !(reminder.notes?.toLowerCase().contains(text) ?? false)) {
        return false;
      }
      final due = reminder.due;
      if (due == null) {
        if (!search.includeUndated) return false;
      } else {
        if (search.dueFrom case final from? when due.isBefore(from)) {
          return false;
        }
        if (search.dueBefore case final to? when !due.isBefore(to)) {
          return false;
        }
      }
      if (done != null) {
        if (search.completedFrom case final from? when done.isBefore(from)) {
          return false;
        }
        if (search.completedBefore case final to? when !done.isBefore(to)) {
          return false;
        }
      }
      return true;
    }

    final found = items.where(matches).toList();
    final later = DateTime.utc(9999);
    found.sort((a, b) {
      if (a.completedAt != null && b.completedAt != null) {
        return b.completedAt!.compareTo(a.completedAt!);
      }
      return (a.due ?? later).compareTo(b.due ?? later);
    });
    return found;
  }

  @override
  Future<Reminder?> read(String id) async {
    await _control.enter(
      'reminders.read',
      arguments: {'id': id},
      of: PhoneAbility.reminders,
    );
    return items.where((reminder) => reminder.id == id).firstOrNull;
  }

  @override
  Future<Reminder> create(ReminderDraft draft) async {
    await _control.enter(
      'reminders.create',
      arguments: {'title': draft.title, 'due': draft.due},
      of: PhoneAbility.reminders,
    );
    final title = draft.title;
    if (title == null) throw const PhoneFailed('A reminder needs a title.');
    final listId = draft.listId ?? all.firstWhere((l) => l.isDefault).id;
    if (_list(listId) == null) throw const PhoneFailed('No such list.');
    final notes = draft.notes;
    return add(
      title,
      listId: listId,
      notes: notes == null || notes.isEmpty ? null : notes,
      due: draft.due,
      hasTime: draft.due != null && draft.hasTime,
      urgency: draft.urgency ?? Urgency.none,
      completedAt: draft.isCompleted ?? false ? _control.clock.now() : null,
    );
  }

  @override
  Future<Reminder> update(String id, ReminderDraft changes) async {
    await _control.enter(
      'reminders.update',
      arguments: {'id': id, 'changes': changes},
      of: PhoneAbility.reminders,
    );
    final index = _indexOf(id);
    final old = items[index];
    final listId = changes.listId ?? old.listId;
    if (_list(listId) == null) throw const PhoneFailed('No such list.');
    final notes = changes.notes;
    final reminder = Reminder(
      id: id,
      listId: listId,
      listTitle: _list(listId)?.title,
      title: changes.title ?? old.title,
      notes: notes == null ? old.notes : (notes.isEmpty ? null : notes),
      due: changes.removeDue ? null : changes.due ?? old.due,
      hasTime: changes.removeDue
          ? false
          : (changes.due == null ? old.hasTime : changes.hasTime),
      urgency: changes.urgency ?? old.urgency,
      completedAt: switch (changes.isCompleted) {
        true => old.completedAt ?? _control.clock.now(),
        false => null,
        null => old.completedAt,
      },
    );
    items[index] = reminder;
    return reminder;
  }

  @override
  Future<void> delete(String id) async {
    await _control.enter(
      'reminders.delete',
      arguments: {'id': id},
      of: PhoneAbility.reminders,
    );
    items.removeAt(_indexOf(id));
  }

  int _indexOf(String id) {
    final index = items.indexWhere((reminder) => reminder.id == id);
    if (index < 0) throw const PhoneFailed('There is no such reminder.');
    return index;
  }

  ReminderList? _list(String id) =>
      all.where((list) => list.id == id).firstOrNull;
}
