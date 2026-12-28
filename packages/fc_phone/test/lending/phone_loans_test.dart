import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart'
    show CapabilityUnavailable, ContactField, DeviceGrant, ReadLocation;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/lending/loan_activity.dart';
import 'package:test/test.dart';

import 'support/lending_kit.dart';
import 'support/loans_kit.dart';

void main() {
  test('nothing is lent to the phone itself or without a decision', () async {
    final kit = await LoansKit.create(rules: everythingOn());
    await kit.store.book.lend('self');
    expect(kit.loans.toHermes('self'), isNull);
    expect(kit.loans.toOpenClaw('self'), isNull);
    expect(kit.loans.toHermes('stranger'), isNull);
    expect(kit.loans.toOpenClaw('stranger'), isNull);
    expect(kit.loans.toHermes('studio'), isNotNull);
  });

  test('lending and taking back is told at once', () async {
    final kit = await LoansKit.create(rules: everythingOn());
    final told = <String>[];
    kit.loans.changes.listen(told.add);
    expect(kit.hermes.sharing, isNotEmpty);
    await kit.store.book.takeBack('studio');
    await settle();
    expect(told, ['studio']);
    expect(kit.loans.toHermes('studio'), isNull);
    expect(kit.loans.toOpenClaw('studio'), isNull);
    await kit.store.book.lend('office');
    await settle();
    expect(told.toSet(), {'studio', 'office'});
  });

  group('what Hermes is told', () {
    test('ask and on look the same, off is missing', () async {
      final kit = await LoansKit.create(
        rules: rulesWith({
          PhoneAbility.calendar: AbilityAccess.ask,
          PhoneAbility.reminders: const AbilityAccess(look: Access.on),
          PhoneAbility.contacts: AbilityAccess.ask,
          PhoneAbility.alarms: const AbilityAccess(change: Access.on),
        }),
      );
      expect(kit.hermes.sharing['default']!.grants, {
        DeviceGrant.readCalendar,
        DeviceGrant.writeCalendar,
        DeviceGrant.readReminders,
        DeviceGrant.readContacts,
        DeviceGrant.manageAlarms,
      });
    });

    test('a denied permission is not offered, an open one is', () async {
      final kit = await LoansKit.create(
        rules: everythingOn(),
        prepare: (phone) => phone
          ..setPermission(PhoneAbility.location, PermissionState.denied)
          ..setPermission(PhoneAbility.calendar, PermissionState.notAsked),
      );
      final sharing = kit.hermes.sharing['default']!;
      expect(sharing.grants, isNot(contains(DeviceGrant.readLocation)));
      expect(sharing.grants, contains(DeviceGrant.readCalendar));
      expect(sharing.calendars.single.title, 'All calendars');
      expect(kit.phone.called, isNot(contains('calendars.list')));
    });

    test('each agent has decisions of its own', () async {
      final kit = await LoansKit.create(rules: rulesWith({}));
      kit.loans.setAgents('studio', {'work', 'default'});
      expect(kit.hermes.sharing, isEmpty);
      await kit.setRules(
        rulesWith({
          PhoneAbility.contacts: AbilityAccess.ask,
        }, const LendingScope(contactFields: {ContactField.birthday})),
        'work',
      );
      expect(kit.hermes.sharing.keys, ['work']);
      expect(kit.hermes.sharing['work']!.contactFields, {
        ContactField.birthday,
      });
    });

    test('the first question of the system does not change it yet', () async {
      final kit = await LoansKit.create(
        rules: everythingOn(),
        prepare: (phone) => phone.setPermission(
          PhoneAbility.calendar,
          PermissionState.notAsked,
        ),
      );
      final hermes = await HermesBench.open(kit);
      final before = kit.hermes.sharing['default'];
      var changes = 0;
      kit.loans.changes.listen((_) => changes++);
      kit.phone.calendars.add('Dentist', DateTime.utc(2027, 1, 5, 9));
      final data = await hermes.data('calendar.events', {
        'start': '2027-01-05T00:00:00Z',
        'end': '2027-01-06T00:00:00Z',
        'calendar_ids': [before!.calendars.single.id],
      });
      expect(data.objects('events'), hasLength(1));
      expect(kit.phone.requested, [PhoneAbility.calendar]);
      await settle();
      expect(changes, 0);
      expect(kit.hermes.sharing['default'], same(before));
      // The pause has passed when something is looked at the next time.
      kit.clock.advance(const Duration(minutes: 2));
      await kit.loans.refresh();
      await settle();
      expect(changes, 1);
      expect(kit.hermes.sharing['default']!.calendars.single.id, 'cal-1');
    });

    test('nothing is told when nothing is different', () async {
      final kit = await LoansKit.create(rules: everythingOn());
      final before = kit.hermes.sharing['default'];
      var changes = 0;
      kit.loans.changes.listen((_) => changes++);
      kit.phone.isOnScreen = false;
      await kit.setRules(everythingOn(access: Access.ask));
      await settle();
      expect(changes, 0);
      expect(kit.hermes.sharing['default'], same(before));
    });

    test('calendars that are added belong to it', () async {
      final kit = await LoansKit.create(rules: everythingOn());
      expect(kit.hermes.sharing['default']!.calendars, hasLength(1));
      kit.phone.calendars.calendars.add(
        const PhoneCalendar(id: 'cal-2', title: 'Shared', isWritable: false),
      );
      await kit.loans.refresh();
      final calendars = kit.hermes.sharing['default']!.calendars;
      expect([for (final c in calendars) c.id], ['cal-1', 'cal-2']);
      expect(calendars.last.isWritable, isFalse);
    });

    test('a failure to read the calendars takes nothing away', () async {
      final kit = await LoansKit.create(rules: everythingOn());
      expect(kit.hermes.sharing, isNotEmpty);
      kit.phone.fail('calendars.list', const PhoneFailed('Broken'));
      await kit.loans.refresh();
      expect(kit.hermes.sharing['default']!.calendars.single.id, 'cal-1');
    });
  });

  group('while requests run', () {
    test('taking an ability back ends what waits for the user', () async {
      final kit = await LoansKit.create(
        rules: everythingOn(access: Access.ask),
      );
      final hermes = await HermesBench.open(kit);
      final id = hermes.send('location.current');
      await settle();
      expect(kit.user.open, hasLength(1));
      await kit.setRules(
        everythingOn(access: Access.ask)
            .withAccess(PhoneAbility.location, AbilityAccess.off),
      );
      await settle();
      expect(kit.user.open, isEmpty);
      expect(hermes.answerTo(id)!['status'], 'unavailable');
      expect(hermes.answerTo(id)!['error'], contains('does not share'));
      expect(kit.phone.called, isNot(contains('locator.current')));
    });

    test('a copy of an unknown agent is not guessed', () async {
      final kit = await LoansKit.create(rules: everythingOn());
      final sharing = kit.hermes.sharing['default']!;
      final copy = sharing.limitedTo(sharing);
      Future<Object?> locate() => kit.hermes.capabilities.execute(
        const ReadLocation(),
        copy,
        CancelToken.never,
        begin: () async {},
      );
      // There is only one it can be.
      await expectLater(locate(), completes);
      kit.loans.setAgents('studio', {'default', 'work'});
      await expectLater(locate(), throwsA(isA<CapabilityUnavailable>()));
    });

    test('two machines with an agent of the same name stay apart', () async {
      final kit = await LoansKit.create(rules: everythingOn());
      await kit.store.book.lend('office');
      await kit.store.book.setRules(
        const Borrower('office', null),
        rulesWith({PhoneAbility.location: AbilityAccess.ask}),
      );
      expect(kit.loans.toHermes('office')!.sharing['default']!.grants, {
        DeviceGrant.readLocation,
      });
      expect(kit.hermes.sharing['default']!.grants, hasLength(9));
    });
  });

  test('forgetting a machine deletes its decisions and its history', () async {
    final kit = await LoansKit.create(rules: everythingOn());
    final hermes = await HermesBench.open(kit);
    await hermes.data('location.current');
    expect(await kit.history, hasLength(1));
    await kit.loans.forget('studio');
    expect(kit.loans.toHermes('studio'), isNull);
    expect(await kit.history, isEmpty);
    await kit.store.book.lend('studio');
    expect(
      kit.store.book.rulesOf(vera).accessTo(LentAction.locate),
      Access.ask,
    );
  });

  group('an announcement', () {
    late ManualClock clock;
    late int published;
    late List<(Duration, void Function())> timers;
    late LoanActivity activity;

    setUp(() {
      clock = ManualClock();
      published = 0;
      timers = [];
      activity = LoanActivity(
        clock: clock,
        publish: () => published++,
        timers: (duration, fire) {
          final timer = (duration, fire);
          timers.add(timer);
          return _FakeTimer(() => timers.remove(timer));
        },
      );
      addTearDown(activity.close);
    });

    test('goes out at once while nobody asks for anything', () {
      activity.announce(isUrgent: false);
      expect(published, 1);
      expect(timers, isEmpty);
    });

    test('waits for the end of a request and a minute more', () async {
      final work = Completer<void>();
      final running = activity.during(() => work.future);
      activity.announce(isUrgent: false);
      expect((published, timers.length), (0, 0));
      work.complete();
      await running;
      expect(published, 0);
      expect(timers.single.$1, LoanActivity.calm);
      clock.advance(LoanActivity.calm);
      timers.single.$2();
      expect(published, 1);
    });

    test('an urgent one waits two seconds at most', () async {
      final work = Completer<void>();
      final running = activity.during(() => work.future);
      activity
        ..announce(isUrgent: false)
        ..announce(isUrgent: true)
        ..announce(isUrgent: false);
      expect(timers.single.$1, LoanActivity.soon);
      timers.single.$2();
      expect(published, 1);
      work.complete();
      await running;
      expect(published, 1);
      expect(timers, isEmpty);
    });

    test('nothing goes out after the end', () async {
      final work = Completer<void>();
      final running = activity.during(() => work.future);
      activity
        ..announce(isUrgent: false)
        ..close();
      work.complete();
      await running;
      expect((published, timers.length), (0, 0));
    });
  });
}

final class _FakeTimer implements Timer {
  _FakeTimer(this._onCancel);

  final void Function() _onCancel;

  @override
  void cancel() => _onCancel();

  @override
  bool get isActive => true;

  @override
  int get tick => 0;
}
