import 'package:fc_native/fc_native.dart' as native;
import 'package:fc_native/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/personal/reminders.dart';

void main() {
  late FakeDevice device;
  late DeviceReminders reminders;

  setUp(() {
    device = FakeDevice();
    reminders = DeviceReminders(
      device: device,
      abilities: {PhoneAbility.reminders},
    );
  });

  test('a day and a time of day are told apart', () async {
    final day = await reminders.create(
      ReminderDraft(
        title: 'Water',
        due: DateTime(2027, 3, 2, 17),
        hasTime: false,
      ),
    );
    expect(day.due, DateTime(2027, 3, 2));
    expect(day.hasTime, isFalse);
    expect(day.listTitle, 'Reminders');
    final time = await reminders.create(
      ReminderDraft(title: 'Call', due: DateTime(2027, 3, 2, 17)),
    );
    expect(time.hasTime, isTrue);
  });

  test('a saved one is no failure when the access goes right after', () async {
    final losing = DeviceReminders(
      device: _LosesAccess(device),
      abilities: {PhoneAbility.reminders},
    );
    final saved = await losing.create(const ReminderDraft(title: 'Water'));
    expect(saved.title, 'Water');
    expect(saved.listTitle, isNull);
    expect(device.stored, hasLength(1));
  });

  test('a change keeps what it does not name', () async {
    device.stored['9'] = native.Reminder(
      id: '9',
      listId: 'inbox',
      title: 'Old',
      notes: 'keep',
      dueMillis: DateTime(2027).millisecondsSinceEpoch,
      isAllDay: true,
      isCompleted: false,
      priority: 3,
      url: 'https://example.org',
    );
    final changed = await reminders.update(
      '9',
      const ReminderDraft(title: 'New'),
    );
    expect(changed.notes, 'keep');
    expect(changed.urgency, Urgency.high);
    expect(changed.due, DateTime(2027));
    expect(device.stored['9']!.url, 'https://example.org');
    final cleared = await reminders.update(
      '9',
      const ReminderDraft(notes: '', removeDue: true),
    );
    expect(cleared.notes, isNull);
    expect(cleared.due, isNull);
  });

  test('open ones soonest first, undated last, done ones after', () async {
    await reminders.create(const ReminderDraft(title: 'later'));
    await reminders.create(
      ReminderDraft(title: 'soon', due: DateTime(2027, 1, 2)),
    );
    await reminders.create(
      const ReminderDraft(title: 'done', isCompleted: true),
    );
    final all = await reminders.find(
      const ReminderSearch(state: ReminderState.all),
    );
    expect(all.map((r) => r.title), ['soon', 'later', 'done']);
    final dated = await reminders.find(
      ReminderSearch(includeUndated: false, dueBefore: DateTime(2027, 1, 3)),
    );
    expect(dated.map((r) => r.title), ['soon']);
  });

  test('a list that is gone finds nothing', () async {
    await reminders.create(const ReminderDraft(title: 'a'));
    expect(
      await reminders.find(const ReminderSearch(listIds: {'gone'})),
      isEmpty,
    );
  });

  test('what is missing fails, what is not allowed says so', () async {
    expect(await reminders.read('42'), isNull);
    await expectLater(reminders.delete('42'), throwsA(isA<PhoneFailed>()));
    await expectLater(
      reminders.create(const ReminderDraft(title: ' ')),
      throwsA(isA<PhoneFailed>()),
    );
    device.allowed = native.DevicePermission.denied;
    await expectLater(reminders.lists(), throwsA(isA<PhoneUnavailable>()));
  });
}

/// The user takes the permission away once something is saved.
final class _LosesAccess implements native.NativeDevice {
  const _LosesAccess(this._device);

  final FakeDevice _device;

  @override
  Future<native.Reminder> saveReminder(native.Reminder reminder) async {
    final saved = await _device.saveReminder(reminder);
    _device.allowed = native.DevicePermission.denied;
    return saved;
  }

  @override
  Future<List<native.ReminderList>> reminderLists() => _device.reminderLists();

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
