import 'package:fc_openclaw/fc_openclaw.dart';

import '../../consent/borrower.dart';
import '../../phone/personal.dart' as phone;
import '../lending_failure.dart';
import 'openclaw_desk.dart';

/// `reminders.*`.
final class OpenClawReminders {
  const OpenClawReminders(this._desk);

  final OpenClawDesk _desk;

  void offer(Offer offer) {
    offer(NodeOperations.remindersList, LentAction.readReminders, _list);
    offer(NodeOperations.remindersAdd, LentAction.createReminder, _add);
  }

  Future<List<Reminder>> _list(
    RemindersQuery query,
    NodeInvocation invocation,
  ) => _desk.pass(
    NodeArea.reminders,
    invocation,
    LentAction.readReminders,
    (_, _) async => [
      for (final reminder in (await _desk.phone.reminders.find(
        phone.ReminderSearch(
          state: switch (query.filter) {
            ReminderFilter.incomplete => phone.ReminderState.open,
            ReminderFilter.completed => phone.ReminderState.completed,
            ReminderFilter.all => phone.ReminderState.all,
          },
        ),
      )).take(query.limit))
        _shape(reminder),
    ],
  );

  Future<Reminder> _add(NewReminder reminder, NodeInvocation invocation) {
    if (reminder.title.length > 1000 || (reminder.notes?.length ?? 0) > 4000) {
      throw const NodeCommandException(
        'REMINDERS_INVALID',
        'title or notes are too long',
      );
    }
    final due = switch (reminder.due) {
      null => null,
      final due => _desk.local(due),
    };
    String? words(String? list) => cardLines([
      reminder.title,
      if (list != null) '→ $list',
      reminder.notes,
    ]);
    String? shown;
    return _desk.pass(
      NodeArea.reminders,
      invocation,
      LentAction.createReminder,
      (_, cancel) async {
        final list = await _listOf(reminder);
        if (list != null) checkShown(shown, list.id);
        cancel.throwIfCancelled();
        return _shape(
          await _desk.phone.reminders.create(
            phone.ReminderDraft(
              title: reminder.title,
              notes: reminder.notes,
              due: due,
              listId: list?.id,
            ),
          ),
        );
      },
      detail: words(reminder.listId ?? reminder.listName),
      describe: (_) async {
        final list = await _listOf(reminder);
        shown = list?.id;
        return words(list?.title);
      },
      from: due,
    );
  }

  /// Null for the default list.
  Future<phone.ReminderList?> _listOf(NewReminder reminder) async {
    final NewReminder(:listId, :listName) = reminder;
    if (listId == null && listName == null) return null;
    final name = listName?.trim().toLowerCase();
    for (final list in await _desk.phone.reminders.lists()) {
      final isMeant = listId == null
          ? list.title.trim().toLowerCase() == name
          : list.id == listId;
      if (isMeant && list.isWritable) return list;
    }
    throw const NodeCommandException(
      'REMINDERS_LIST_NOT_FOUND',
      'there is no such list that can be changed',
    );
  }

  static Reminder _shape(phone.Reminder reminder) => Reminder(
    identifier: reminder.id,
    title: shortened(reminder.title, 1000),
    isCompleted: reminder.completedAt != null,
    due: reminder.due,
    listName: reminder.listTitle,
    notes: switch (reminder.notes) {
      null || '' => null,
      final notes => shortened(notes, 4000),
    },
  );
}
