import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_phone/fc_phone.dart';

import '../permissions/guard.dart';
import 'event_dates.dart';

/// The reminders of iOS, over fc_native.
///
/// fc_native leaves undated reminders out of a range of dates, so the range is
/// looked at here.
final class DeviceReminders implements Reminders {
  const DeviceReminders({required this._device, required this._abilities});

  final native.NativeDevice _device;
  final Set<PhoneAbility> _abilities;

  /// More than anyone keeps: the system reads them all anyway.
  static const _all = 100000;

  @override
  Future<List<ReminderList>> lists() =>
      _run('read the reminder lists', () async {
        return [
          for (final list in await _device.reminderLists())
            ReminderList(
              id: list.id,
              title: list.name,
              isWritable: list.isWritable,
              isDefault: list.isDefault,
            ),
        ];
      });

  @override
  Future<List<Reminder>> find(ReminderSearch search) =>
      _run('read the reminders', () async {
        final ids = search.listIds;
        if (ids != null && ids.isEmpty) return [];
        final titles = await _titles();
        // An id of a list that is gone makes the system refuse the query.
        final known = ids?.where(titles.containsKey).toList();
        if (known != null && known.isEmpty) return [];
        final stored = await _query(
          listIds: known ?? const [],
          text: search.text,
          includeCompleted: search.state != ReminderState.open,
        );
        final open = <Reminder>[];
        final done = <Reminder>[];
        for (final item in stored) {
          if (search.state == ReminderState.completed && !item.isCompleted) {
            continue;
          }
          final reminder = _reminder(item, titles);
          if (!_isWithin(reminder, search)) continue;
          (item.isCompleted ? done : open).add(reminder);
        }
        open.sort(_soonestFirst);
        done.sort((a, b) => b.completedAt!.compareTo(a.completedAt!));
        return [...open, ...done];
      });

  @override
  Future<Reminder?> read(String id) => _run('read the reminder', () async {
    final found = await _stored(id);
    return found == null ? null : _reminder(found, await _titles());
  });

  @override
  Future<Reminder> create(ReminderDraft draft) =>
      _run('create the reminder', () async {
        final title = draft.title?.trim() ?? '';
        if (title.isEmpty) {
          throw const PhoneFailed('A reminder needs a title.');
        }
        final due = draft.removeDue ? null : draft.due;
        final isAllDay = due != null && !draft.hasTime;
        return _save(
          native.Reminder(
            id: '',
            listId: draft.listId,
            title: title,
            notes: _text(draft.notes),
            dueMillis: _dueMillis(due, isAllDay: isAllDay),
            isAllDay: isAllDay,
            isCompleted: draft.isCompleted ?? false,
            priority: _priority(draft.urgency ?? Urgency.none),
          ),
        );
      });

  @override
  Future<Reminder> update(String id, ReminderDraft changes) =>
      _run('change the reminder', () async {
        final old = await _stored(id);
        if (old == null) throw const PhoneFailed(_gone);
        final title = changes.title?.trim();
        if (title != null && title.isEmpty) {
          throw const PhoneFailed('A reminder needs a title.');
        }
        var dueMillis = old.dueMillis;
        var isAllDay = old.isAllDay;
        if (changes.removeDue) {
          dueMillis = null;
          isAllDay = false;
        } else if (changes.due case final due?) {
          isAllDay = !changes.hasTime;
          dueMillis = _dueMillis(due, isAllDay: isAllDay);
        }
        final isCompleted = changes.isCompleted ?? old.isCompleted;
        // The system writes every field, so what stays is sent back as it was.
        return _save(
          native.Reminder(
            id: old.id,
            listId: changes.listId ?? old.listId,
            title: title ?? old.title,
            notes: changes.notes == null ? old.notes : _text(changes.notes),
            dueMillis: dueMillis,
            isAllDay: isAllDay,
            isCompleted: isCompleted,
            completedMillis: isCompleted ? old.completedMillis : null,
            priority: changes.urgency == null
                ? old.priority
                : _priority(changes.urgency!),
            url: old.url,
          ),
        );
      });

  @override
  Future<void> delete(String id) => _run('delete the reminder', () async {
    if (id.isEmpty) throw const PhoneFailed(_gone);
    try {
      await _device.deleteReminder(id);
    } on native.NativeException catch (error) {
      if (error.code != native.NativeErrorCode.notFound) rethrow;
      throw const PhoneFailed(_gone);
    }
  });

  static const _gone = 'There is no such reminder.';

  Future<T> _run<T>(String what, Future<T> Function() call) => guard(what, () {
    requireAbility(_abilities, PhoneAbility.reminders);
    return call();
  });

  Future<Reminder> _save(native.Reminder reminder) async {
    final native.Reminder stored;
    try {
      stored = await _device.saveReminder(reminder);
    } on native.NativeException catch (error) {
      if (error.code != native.NativeErrorCode.notFound) rethrow;
      throw const PhoneFailed('That reminder or its list does not exist.');
    }
    try {
      return _reminder(stored, await _titles());
    } on native.NativeException {
      // It is saved. An error here would make an agent save it again.
      return _reminder(stored, const {});
    }
  }

  Future<List<native.Reminder>> _query({
    required List<String> listIds,
    required String? text,
    required bool includeCompleted,
  }) => _device.reminders(
    native.ReminderQuery(
      listIds: listIds,
      text: text == null || text.trim().isEmpty ? null : text.trim(),
      includeCompleted: includeCompleted,
      limit: _all,
    ),
  );

  Future<native.Reminder?> _stored(String id) async =>
      id.isEmpty ? null : _device.reminder(id);

  Future<Map<String, String>> _titles() async => {
    for (final list in await _device.reminderLists()) list.id: list.name,
  };

  static bool _isWithin(Reminder reminder, ReminderSearch search) {
    final due = reminder.due;
    if (due == null) {
      if (!search.includeUndated) return false;
    } else {
      if (search.dueFrom != null && due.isBefore(search.dueFrom!)) {
        return false;
      }
      if (search.dueBefore != null && !due.isBefore(search.dueBefore!)) {
        return false;
      }
    }
    final done = reminder.completedAt;
    if (done != null) {
      if (search.completedFrom != null &&
          done.isBefore(search.completedFrom!)) {
        return false;
      }
      if (search.completedBefore != null &&
          !done.isBefore(search.completedBefore!)) {
        return false;
      }
    }
    return true;
  }

  static int _soonestFirst(Reminder a, Reminder b) {
    final first = a.due;
    final second = b.due;
    if (first != null && second != null) {
      final byDue = first.compareTo(second);
      if (byDue != 0) return byDue;
    } else if (first != null || second != null) {
      return first == null ? 1 : -1;
    }
    return a.title.compareTo(b.title);
  }

  static Reminder _reminder(native.Reminder item, Map<String, String> titles) {
    final due = item.dueMillis == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(item.dueMillis!);
    return Reminder(
      id: item.id,
      listId: item.listId ?? '',
      listTitle: titles[item.listId],
      title: item.title,
      notes: _text(item.notes),
      due: due,
      hasTime: due != null && !item.isAllDay,
      urgency: _urgency(item.priority),
      completedAt: item.isCompleted
          ? DateTime.fromMillisecondsSinceEpoch(
              item.completedMillis ?? item.dueMillis ?? 0,
            )
          : null,
    );
  }

  static int? _dueMillis(DateTime? due, {required bool isAllDay}) =>
      due == null ? null : (isAllDay ? dayOf(due) : due).millisecondsSinceEpoch;

  /// The numbers the Reminders app of Apple writes: 1 high, 5 medium, 9 low.
  static int _priority(Urgency urgency) => switch (urgency) {
    Urgency.none => 0,
    Urgency.low => 9,
    Urgency.medium => 5,
    Urgency.high => 1,
  };

  static Urgency _urgency(int priority) => switch (priority) {
    <= 0 => Urgency.none,
    < 5 => Urgency.high,
    5 => Urgency.medium,
    _ => Urgency.low,
  };

  static String? _text(String? value) =>
      value == null || value.trim().isEmpty ? null : value;
}
