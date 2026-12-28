import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/lending_kit.dart';

void main() {
  late Directory directory;
  late String path;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('lending_');
    path = '${directory.path}/phone/lending.db';
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('nothing is lent until the user says so', () async {
    final store = LendingStore.open(path);
    addTearDown(store.close);
    expect(store.book.isLent('studio'), isFalse);
    expect(store.book.rulesOf(vera)[PhoneAbility.calendar], AbilityAccess.off);

    final changes = <String>[];
    store.book.changes.listen(changes.add);
    await store.book.lend('studio');
    expect(store.book.isLent('studio'), isTrue);
    expect(store.book.rulesOf(vera)[PhoneAbility.calendar], AbilityAccess.ask);
    expect(store.book.rulesOf(vera)[PhoneAbility.shell], AbilityAccess.off);
    expect(changes, ['studio']);
  });

  test('decisions survive a restart, also while nothing is lent', () async {
    var store = LendingStore.open(path);
    await store.book.lend('studio');
    const scope = LendingScope(
      calendarIds: {'a'},
      contactFields: {ContactField.birthday},
      healthMetrics: {HealthMetric.steps, HealthMetric.bloodPressure},
      isPlacePrecise: false,
    );
    await store.book.setRules(
      vera,
      rulesWith({
        PhoneAbility.calendar: const AbilityAccess(look: Access.on),
        PhoneAbility.shell: AbilityAccess.ask,
      }, scope),
    );
    await store.book.takeBack('studio');
    store.close();

    store = LendingStore.open(path);
    addTearDown(store.close);
    expect(store.book.isLent('studio'), isFalse);
    await store.book.lend('studio');
    final rules = store.book.rulesOf(vera);
    expect(rules[PhoneAbility.calendar], const AbilityAccess(look: Access.on));
    expect(rules[PhoneAbility.shell], AbilityAccess.ask);
    expect(rules[PhoneAbility.contacts], AbilityAccess.off);
    expect(rules.scope.calendarIds, {'a'});
    expect(rules.scope.contactFields, {ContactField.birthday});
    expect(rules.scope.healthMetrics, {
      HealthMetric.steps,
      HealthMetric.bloodPressure,
    });
    expect(rules.scope.isPlacePrecise, isFalse);
    expect(store.book.agentsOf('studio'), {'vera'});
    // Nobody has decided about this one, so it has the rules of the machine.
    expect(store.book.rulesOf(otto)[PhoneAbility.contacts], AbilityAccess.ask);
    expect(store.book.rulesOf(otto).scope.calendarIds, isNull);
  });

  test('two machines can have an agent with the same name', () async {
    final store = LendingStore.memory();
    addTearDown(store.close);
    await store.book.lend('studio');
    await store.book.lend('office');
    await store.book.setRules(vera, rulesWith({PhoneAbility.shell: allOn}));
    expect(
      store.book.rulesOf(const Borrower('office', 'vera'))[PhoneAbility.shell],
      AbilityAccess.off,
    );
  });

  test('a damaged file is set aside and then nothing is lent', () async {
    final store = LendingStore.open(path);
    await store.book.lend('studio');
    store.close();
    File(path).writeAsStringSync('no database at all, but quite long' * 200);

    final next = LendingStore.open(path);
    addTearDown(next.close);
    expect(next.book.isLent('studio'), isFalse);
    expect(
      Directory('${directory.path}/phone').listSync().map((f) => f.path),
      contains(contains('.damaged-')),
    );
    await next.book.lend('studio');
    expect(next.book.isLent('studio'), isTrue);
  });

  test('a file without our tables is damaged as well', () async {
    LendingStore.open(path).close();
    sqlite3.open(path)
      ..execute('DROP TABLE history')
      ..close();

    final next = LendingStore.open(path);
    addTearDown(next.close);
    await next.book.lend('studio');
    expect(next.book.isLent('studio'), isTrue);
    expect(await next.history.read(), isEmpty);
  });

  test('pages that were overwritten count as damage', () async {
    final store = LendingStore.open(path);
    await store.book.lend('studio');
    store.close();
    final file = File(path).openSync(mode: FileMode.append);
    final length = file.lengthSync();
    file
      ..setPositionSync(4096)
      ..writeFromSync(List.filled(length - 4096, 0x5a))
      ..closeSync();

    final next = LendingStore.open(path);
    addTearDown(next.close);
    expect(next.book.isLent('studio'), isFalse);
  });

  test('rules that cannot be read allow nothing', () async {
    LendingStore.open(path)
      ..book.lend('studio').ignore()
      ..close();
    final db = sqlite3.open(path)
      ..execute(
        "INSERT INTO rules VALUES('studio', 'vera', '{\"abilities\": ')",
      )
      ..execute(
        "INSERT INTO rules VALUES('studio', 'otto', "
        "'{\"abilities\":{\"calendar\":[\"on\",\"maybe\"],\"future\":[\"on\","
        "\"on\"]},\"scope\":{\"calendars\":[3]}}')",
      );
    db.close();
    final store = LendingStore.open(path);
    addTearDown(store.close);
    expect(store.book.rulesOf(vera).abilities, isEmpty);
    expect(store.book.rulesOf(vera).scope.calendarIds, isEmpty);
    expect(store.book.rulesOf(otto).abilities, {
      PhoneAbility.calendar: const AbilityAccess(look: Access.on),
    });
    expect(store.book.rulesOf(otto).scope.calendarIds, isEmpty);
    expect(store.book.rulesOf(otto).scope.isPlacePrecise, isFalse);
  });

  test(
    'a machine that leaves has no permission, until it is forgotten',
    () async {
      var store = LendingStore.open(path);
      await store.book.lend('studio');
      await store.book.beginToForget('studio');
      expect(store.book.isLent('studio'), isFalse);
      expect(store.book.machines, {'studio'});
      store.close();

      store = LendingStore.open(path);
      expect(store.book.isLent('studio'), isFalse);
      expect(store.book.machines, {'studio'});
      await store.book.endForgetting('studio');
      expect(store.book.machines, isEmpty);
      store.close();

      store = LendingStore.open(path);
      addTearDown(store.close);
      expect(store.book.machines, isEmpty);
    },
  );

  test('forgetting deletes the decisions and the history', () async {
    final store = LendingStore.memory();
    addTearDown(store.close);
    await store.book.lend('studio');
    await store.book.lend('office');
    store
      ..setKnownAgents('studio', {'vera'})
      ..rememberAlarm('a1', vera)
      ..history.add(
        const LendingRequest(borrower: vera, action: LentAction.locate),
        LendingOutcome.done,
      )
      ..history.add(
        const LendingRequest(borrower: gateway, action: LentAction.locate),
        LendingOutcome.done,
      );
    await store.journalOf('studio').write('r1', const JournalEntry.begun());
    // At once, however long it takes to delete the files of its agents.
    await store.book.beginToForget('studio');
    expect(store.book.isLent('studio'), isFalse);
    expect(store.alarmsOf(vera), isEmpty);
    expect(store.knownAgentsOf('studio'), isEmpty);
    expect(await store.journalOf('studio').find('r1'), isNull);
    final left = await store.history.read();
    expect(left.map((entry) => entry.request.borrower), [gateway]);
  });

  group('history', () {
    test('is read from new to old, in pages, by machine and agent', () async {
      final clock = ManualClock();
      final store = LendingStore.memory(clock: clock);
      addTearDown(store.close);
      final added = <LendingEntry>[];
      store.history.added.listen(added.add);
      for (var i = 0; i < 5; i++) {
        clock.advance(const Duration(minutes: 1));
        store.history.add(
          LendingRequest(
            borrower: i.isEven ? vera : otto,
            action: LentAction.readEvents,
            detail: 'number $i',
            from: DateTime.utc(2027, 1, 5),
            to: DateTime.utc(2027, 1, 6),
            chatId: 'chat',
          ),
          i == 4 ? LendingOutcome.failed : LendingOutcome.done,
          problem: i == 4 ? 'broken' : null,
        );
      }
      final first = await store.history.read(limit: 2);
      expect(first.map((e) => e.request.detail), ['number 4', 'number 3']);
      expect(first.first.problem, 'broken');
      expect(first.first.outcome, LendingOutcome.failed);
      expect(first.first.at, clock.now());
      expect(first.first.request.from, DateTime.utc(2027, 1, 5));
      expect(first.first.request.chatId, 'chat');
      final second = await store.history.read(before: first.last.id, limit: 9);
      expect(second.map((e) => e.request.detail), [
        'number 2',
        'number 1',
        'number 0',
      ]);
      final ottos = await store.history.read(
        machineId: 'studio',
        agentId: 'otto',
      );
      expect(ottos, hasLength(2));
      expect(await store.history.read(machineId: 'office'), isEmpty);
      await settle();
      expect(added, hasLength(5));
      await store.history.clear(machineId: 'office');
      expect(await store.history.read(), hasLength(5));
      await store.history.clear();
      expect(await store.history.read(), isEmpty);
    });

    test('goes after 90 days', () async {
      final clock = ManualClock();
      final store = LendingStore.open(path, clock: clock);
      store.history.add(
        const LendingRequest(borrower: vera, action: LentAction.locate),
        LendingOutcome.done,
      );
      clock.advance(const Duration(days: 89));
      expect(await store.history.read(), hasLength(1));
      clock.advance(const Duration(days: 2));
      expect(await store.history.read(), isEmpty);
      store.close();
      LendingStore.open(path, clock: clock).close();
      final db = sqlite3.open(path);
      addTearDown(db.close);
      expect(db.select('SELECT * FROM history'), isEmpty);
    });
  });

  group('journal', () {
    test('remembers over a restart what was begun and what was done', () async {
      var store = LendingStore.open(path);
      final journal = store.journalOf('studio');
      expect(await journal.find('a'), isNull);
      await journal.write('a', const JournalEntry.begun());
      await journal.write('b', const JournalEntry.begun());
      await journal.write(
        'b',
        const JournalEntry.finished({'status': 'succeeded'}),
      );
      store.close();
      store = LendingStore.open(path);
      addTearDown(store.close);
      expect((await store.journalOf('studio').find('a'))?.result, isNull);
      expect((await store.journalOf('studio').find('b'))?.result, {
        'status': 'succeeded',
      });
      expect(await store.journalOf('office').find('b'), isNull);
    });

    test('keeps entries for longer than the server', () async {
      final clock = ManualClock();
      final store = LendingStore.memory(clock: clock);
      addTearDown(store.close);
      final journal = store.journalOf('studio');
      await journal.write('old', const JournalEntry.begun());
      clock.advance(DeviceJournal.keepFor + const Duration(minutes: 1));
      await journal.write('new', const JournalEntry.begun());
      expect(await journal.find('old'), isNotNull);
      clock.advance(DeviceJournal.keepFor);
      await journal.write('newer', const JournalEntry.begun());
      expect(await journal.find('old'), isNull);
      expect(await journal.find('new'), isNotNull);
    });
  });
}
