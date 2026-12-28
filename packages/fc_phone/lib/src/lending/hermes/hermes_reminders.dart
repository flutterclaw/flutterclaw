import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_request.dart';
import '../../phone/personal.dart';
import '../../tools/personal/reminder_words.dart';
import '../lending_failure.dart';
import 'hermes_capabilities.dart';

final class HermesReminders {
  const HermesReminders(this._desk);

  final HermesDesk _desk;

  Reminders get _reminders => _desk.phone.reminders;

  Future<DeviceData> read(ReadReminders operation, HermesCall call) =>
      _desk.gate.pass(
        LendingRequest(
          borrower: call.borrower,
          action: LentAction.readReminders,
          detail: operation.query,
          from: operation.dueStart ?? operation.completedStart,
          to: operation.dueEnd ?? operation.completedEnd,
        ),
        (_, _) async {
          final lists = await _reminders.lists();
          final found = await _reminders.find(_search(operation));
          final offset = operation.offset < 0 ? 0 : operation.offset;
          final limit = operation.limit.clamp(1, 100);
          final page = found.skip(offset).take(limit).toList();
          return fittingPage(
            page.length,
            (count, notes) => RemindersData(
              reminders: [
                for (final item in page.take(count)) _item(item, notes),
              ],
              lists: [
                for (final list in lists.take(100))
                  ReminderListItem(
                    id: list.id,
                    title: shortened(list.title, 100),
                    isWritable: list.isWritable,
                    isDefault: list.isDefault,
                  ),
              ],
              total: found.length,
              nextOffset: offset + count < found.length ? offset + count : null,
            ),
          );
        },
        cancel: call.cancel,
        begin: call.begin,
      );

  ReminderSearch _search(ReadReminders operation) {
    final isCompleted = operation.status == ReminderStatus.completed;
    final from =
        operation.completedStart ??
        (isCompleted
            ? _desk.clock.now().subtract(const Duration(days: 366))
            : null);
    return ReminderSearch(
      state: switch (operation.status) {
        ReminderStatus.incomplete => ReminderState.open,
        ReminderStatus.completed => ReminderState.completed,
        ReminderStatus.all => ReminderState.all,
      },
      text: operation.query,
      listIds: operation.listIds?.toSet(),
      dueFrom: _localOrNull(operation.dueStart),
      dueBefore: _localOrNull(operation.dueEnd),
      completedFrom: _localOrNull(from),
      completedBefore: _localOrNull(operation.completedEnd),
      includeUndated: operation.includeUndated,
    );
  }

  Future<DeviceData> create(CreateReminder operation, HermesCall call) {
    final title = limitedText(operation.title.trim(), 'title', 1000);
    if (title.isEmpty) throw const LendingFailure('"title" is empty.');
    final notes = limitedText(operation.notes ?? '', 'notes', 4000);
    final priority = operation.priority;
    String? words(String? list) => cardLines([
      title,
      if (list != null) '→ $list',
      if (priority != ReminderPriority.none) _priority(priority),
      notes,
    ]);
    String? shown;
    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.createReminder,
        detail: words(operation.listId ?? operation.listTitle),
        from: _dueOf(operation.due),
      ),
      describe: (_) async {
        final list = await _list(operation.listId, operation.listTitle);
        shown = list?.id;
        return words(list?.title);
      },
      (_, cancel) async {
        final list = await _list(operation.listId, operation.listTitle);
        if (list != null) checkShown(shown, list.id);
        cancel.throwIfCancelled();
        final reminder = await _reminders.create(
          ReminderDraft(
            title: title,
            notes: notes.isEmpty ? null : notes,
            due: _dueOf(operation.due),
            hasTime: !(operation.due?.isAllDay ?? false),
            listId: list?.id,
            urgency: _urgency(priority),
          ),
        );
        return ReminderData(_item(reminder, 2000));
      },
      cancel: call.cancel,
      begin: call.begin,
    );
  }

  String _priority(ReminderPriority priority) =>
      urgencyLine(_desk.say, Urgency.values.byName(priority.name));

  Future<DeviceData> update(UpdateReminder operation, HermesCall call) {
    final title = operation.title?.trim();
    if (title != null) {
      limitedText(title, 'title', 1000);
      if (title.isEmpty) throw const LendingFailure('"title" is empty.');
    }
    limitedText(operation.notes ?? '', 'notes', 4000);
    final UpdateReminder(:notes, :priority) = operation;
    String? words(String? list) => cardLines([
      title,
      if (list != null) '→ $list',
      if (operation.clearDue) _desk.say('The due date is removed'),
      if (priority != null) _priority(priority),
      if (notes != null && notes.trim().isEmpty)
        _desk.say('Notes: removed')
      else
        notes,
      switch (operation.isCompleted) {
        true => '✓',
        false => '○',
        null => null,
      },
    ]);
    String? shown;
    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.changeReminder,
        detail: cardLines([
          operation.id,
          words(operation.listId ?? operation.listTitle),
        ]),
        from: _dueOf(operation.due),
      ),
      describe: (_) async {
        final reminder = await _existing(operation.id);
        final list = await _list(operation.listId, operation.listTitle);
        shown = list?.id;
        return cardLines(['"${reminder.title}":', words(list?.title)]);
      },
      (_, cancel) async {
        await _existing(operation.id);
        final list = await _list(operation.listId, operation.listTitle);
        if (list != null) checkShown(shown, list.id);
        cancel.throwIfCancelled();
        final changed = await _reminders.update(
          operation.id,
          ReminderDraft(
            title: title,
            notes: notes,
            due: _dueOf(operation.due),
            hasTime: !(operation.due?.isAllDay ?? false),
            removeDue: operation.clearDue,
            listId: list?.id,
            urgency: priority == null ? null : _urgency(priority),
            isCompleted: operation.isCompleted,
          ),
        );
        return ReminderData(_item(changed, 2000));
      },
      cancel: call.cancel,
      begin: call.begin,
    );
  }

  Future<DeviceData> complete(CompleteReminder operation, HermesCall call) =>
      _desk.gate.pass(
        LendingRequest(
          borrower: call.borrower,
          action: LentAction.completeReminder,
          detail: operation.id,
        ),
        describe: (_) async => (await _existing(operation.id)).title,
        (_, cancel) async {
          await _existing(operation.id);
          cancel.throwIfCancelled();
          return ReminderData(
            _item(
              await _reminders.update(
                operation.id,
                const ReminderDraft(isCompleted: true),
              ),
              2000,
            ),
          );
        },
        cancel: call.cancel,
        begin: call.begin,
      );

  Future<Reminder> _existing(String id) async =>
      await _reminders.read(id) ??
      (throw const LendingFailure(
        'There is no such reminder any more. List them again.',
      ));

  /// Null for the default list.
  Future<ReminderList?> _list(String? id, String? title) async {
    if (id == null && title == null) return null;
    final lists = await _reminders.lists();
    final wanted = title?.trim().toLowerCase();
    final list = lists
        .where(
          (list) => id == null
              ? list.title.trim().toLowerCase() == wanted
              : list.id == id,
        )
        .firstOrNull;
    if (list != null && list.isWritable) return list;
    final names = [
      for (final list in lists.take(30))
        if (list.isWritable) '"${shortened(list.title, 60)}"',
    ].join(', ');
    throw LendingFailure(
      list == null
          ? 'There is no such list. There are $names.'
          : 'This list cannot be changed. Use one of $names.',
    );
  }

  ReminderItem _item(Reminder reminder, int notes) => ReminderItem(
    id: reminder.id,
    title: shortened(reminder.title, 1000),
    listId: reminder.listId,
    listTitle: reminder.listTitle,
    notes: notesOf(reminder.notes, notes),
    priority: switch (reminder.urgency) {
      Urgency.none => ReminderPriority.none,
      Urgency.low => ReminderPriority.low,
      Urgency.medium => ReminderPriority.medium,
      Urgency.high => ReminderPriority.high,
    },
    due: switch (reminder.due) {
      null => null,
      final due when reminder.hasTime => ReminderDue(_desk.zone.dateTime(due)),
      final due => ReminderDue.allDay(_desk.zone.wallAt(due)),
    },
    isCompleted: reminder.completedAt != null,
    completedAt: _localOrNull(reminder.completedAt),
  );

  static Urgency _urgency(ReminderPriority priority) => switch (priority) {
    ReminderPriority.none => Urgency.none,
    ReminderPriority.low => Urgency.low,
    ReminderPriority.medium => Urgency.medium,
    ReminderPriority.high => Urgency.high,
  };

  DateTime? _dueOf(ReminderDue? due) => switch (due) {
    null => null,
    ReminderDue(isAllDay: true, :final at) => _desk.zone.instant(
      at.year,
      at.month,
      at.day,
    ),
    ReminderDue(:final at) => _desk.zone.dateTime(at),
  };

  DateTime? _localOrNull(DateTime? instant) =>
      instant == null ? null : _desk.zone.dateTime(instant);
}
