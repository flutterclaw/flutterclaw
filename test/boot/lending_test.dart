import 'package:fc_client/fc_client.dart';
import 'package:fc_client/testing.dart';
import 'package:fc_core/fc_core.dart' show SystemClock;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/core/late_loans.dart';
import 'package:flutterclaw/boot/core/lending_rounds.dart';
import 'package:flutterclaw/host/notices/agent_faces.dart';
import 'package:flutterclaw/words/words.dart';

Future<(PhoneLoans, LendingStore)> _lend() async {
  final phone = FakePhone(time: const SystemClock());
  final store = LendingStore.memory();
  final loans = await PhoneLoans.start(
    phone: phone,
    store: store,
    ask: (_, _) async => LendingAnswer.refuse,
    nameOf: (borrower) => borrower.machineId,
    isOwn: (machineId) => machineId == phoneMachineId,
  );
  addTearDown(() async {
    await loans.close();
    store.close();
    phone.dispose();
  });
  return (loans, store);
}

void main() {
  test('nothing is lent until it is known what there is', () async {
    final (loans, store) = await _lend();
    await store.book.lend('studio');
    final late = LateLoans();
    addTearDown(late.close);
    final told = <String>[];
    late.changes.listen(told.add);
    expect(late.toHermes('studio'), isNull);
    expect(late.toOpenClaw('studio'), isNull);

    late.use(loans, lentTo: ['studio']);
    await pumpEventQueue();
    expect(told, ['studio']);
    expect(late.toHermes('studio'), isNotNull);
    expect(late.toHermes('attic'), isNull);

    await store.book.lend('attic');
    await pumpEventQueue();
    expect(told, contains('attic'));
    expect(late.toHermes(phoneMachineId), isNull);
  });

  test('a machine that is removed gets nothing if it comes back', () async {
    final (loans, store) = await _lend();
    await store.book.lend('studio');
    await store.book.lend('attic');
    final fleet = FakeFleet([
      FakeMachine(id: phoneMachineId, kind: MachineKind.phone),
      FakeMachine(),
      FakeMachine(id: 'attic'),
    ]);
    final rounds = LendingRounds(loans, fleet)..start();
    addTearDown(rounds.close);
    await fleet.remove('studio');
    await pumpEventQueue();
    expect(store.book.isLent('studio'), isFalse);
    expect(store.book.isLent('attic'), isTrue);
  });

  test('the phone says who borrows it', () {
    final fleet = FakeFleet([FakeMachine()]);
    final faces = AgentFaces(Preferences.inMemory())
      ..attach(fleet, LiveValue(const []));
    final words = lookupWords(const Locale('en'));
    expect(
      nameOfBorrower(const Borrower('studio', 'default'), faces, words),
      words.lendAgentOn('Molty', 'Studio Mac'),
    );
    expect(
      nameOfBorrower(const Borrower('studio', null), faces, words),
      'Studio Mac',
    );
  });
}
