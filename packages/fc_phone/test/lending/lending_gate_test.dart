import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/consent/card_pace.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'support/lending_kit.dart';

LendingRequest looking([String? detail, String? chat, Borrower by = vera]) =>
    LendingRequest(
      borrower: by,
      action: LentAction.readEvents,
      detail: detail,
      chatId: chat,
    );

LendingRequest changing([String? detail, String? chat]) => LendingRequest(
  borrower: vera,
  action: LentAction.createEvent,
  detail: detail,
  chatId: chat,
);

LendingRequest command(String text, [String? chat]) => LendingRequest(
  borrower: vera,
  action: LentAction.runCommand,
  detail: text,
  chatId: chat,
);

Matcher refusedAs(Refusal refusal) =>
    throwsA(isA<LendingRefused>().having((e) => e.refusal, 'refusal', refusal));

void main() {
  late GateKit kit;
  var done = 0;

  setUp(() async {
    kit = GateKit();
    done = 0;
    await kit.book.lend('studio');
  });
  tearDown(() => kit.close());

  Future<int> act(LendingRules rules, CancelToken cancel) async => ++done;

  Future<int> pass(LendingRequest request, {CancelToken? cancel}) =>
      kit.gate.pass(request, act, cancel: cancel);

  Future<void> set(PhoneAbility ability, AbilityAccess access) => kit.book
      .setRules(vera, kit.book.rulesOf(vera).withAccess(ability, access));

  test('nothing happens for a machine the phone is not lent to', () async {
    await expectLater(
      kit.gate.pass(
        const LendingRequest(borrower: gateway, action: LentAction.readStatus),
        act,
      ),
      refusedAs(Refusal.notShared),
    );
    expect(done, 0);
    expect(kit.user.cards, isEmpty);
    expect(kit.phone.calls, isEmpty);
  });

  test('the rules decide: off, on, ask', () async {
    await set(PhoneAbility.calendar, const AbilityAccess(look: Access.on));
    expect(await pass(looking()), 1);
    await expectLater(pass(changing()), refusedAs(Refusal.notShared));
    await set(PhoneAbility.calendar, AbilityAccess.ask);
    kit.user.reflex = LendingAnswer.once;
    expect(await pass(changing('dinner')), 2);
    expect(kit.user.cards, hasLength(1));
    expect(kit.user.card.request.detail, 'dinner');
    kit.user.reflex = LendingAnswer.refuse;
    await expectLater(pass(changing()), refusedAs(Refusal.declined));
    expect((await kit.history).map((e) => (e.request.action, e.outcome)), [
      (LentAction.createEvent, LendingOutcome.refused),
      (LentAction.createEvent, LendingOutcome.done),
      (LentAction.createEvent, LendingOutcome.refused),
      (LentAction.readEvents, LendingOutcome.done),
    ]);
  });

  test('once is once', () async {
    kit.user.reflex = LendingAnswer.once;
    await pass(looking('today'));
    await pass(looking('today'));
    expect(kit.user.cards, hasLength(2));
  });

  test('always changes only the half that was asked for', () async {
    kit.user.reflex = LendingAnswer.always;
    await pass(looking());
    expect(
      kit.book.rulesOf(vera)[PhoneAbility.calendar],
      const AbilityAccess(look: Access.on, change: Access.ask),
    );
    await pass(looking('again'));
    expect(kit.user.cards, hasLength(1));
    await pass(changing());
    expect(kit.book.rulesOf(vera)[PhoneAbility.calendar], allOn);
    // The others of the machine were not decided about.
    expect(kit.book.rulesOf(otto)[PhoneAbility.calendar], AbilityAccess.ask);
  });

  test('a shell never gets always', () async {
    await set(PhoneAbility.shell, AbilityAccess.ask);
    kit.user.reflex = LendingAnswer.always;
    await pass(command('ls'));
    expect(kit.book.rulesOf(vera)[PhoneAbility.shell], AbilityAccess.ask);
    await pass(command('ls'));
    expect(kit.user.cards, hasLength(2));
  });

  test('a long command can be read to the end before it runs', () async {
    await set(PhoneAbility.shell, AbilityAccess.ask);
    kit.user.reflex = LendingAnswer.refuse;
    final harmless = 'echo building the next part\n' * 100;
    await expectLater(
      pass(command('${harmless}rm -rf /workspace/photos\n$harmless')),
      refusedAs(Refusal.declined),
    );
    expect(kit.user.card.request.detail, contains('rm -rf /workspace/photos'));
    expect(kit.user.card.request.detail, isNot(contains('is not shown')));
    // The history only reminds of it.
    expect((await kit.history).single.request.detail!.length, lessThan(600));
  });

  test('never switches the ability off', () async {
    kit.user.reflex = LendingAnswer.never;
    await expectLater(pass(changing()), refusedAs(Refusal.notShared));
    expect(kit.book.rulesOf(vera)[PhoneAbility.calendar], AbilityAccess.off);
    await expectLater(pass(looking()), refusedAs(Refusal.notShared));
    expect(kit.user.cards, hasLength(1));
    expect(kit.book.rulesOf(vera)[PhoneAbility.contacts], AbilityAccess.ask);
  });

  group('for this chat', () {
    test('holds in the chat, for this kind of action, for hours', () async {
      kit.user.reflex = LendingAnswer.forThisChat;
      await pass(looking('today', 'chat 1'));
      await pass(looking('tomorrow', 'chat 1'));
      expect(kit.user.cards, hasLength(1));
      await pass(looking('today', 'chat 2'));
      expect(kit.user.cards, hasLength(2));
      await pass(changing('dinner', 'chat 1'));
      expect(kit.user.cards, hasLength(3));
      await pass(looking('today', 'chat 1', otto));
      expect(kit.user.cards, hasLength(4));
      kit.clock.advance(const Duration(hours: 7, minutes: 59));
      await pass(looking('later', 'chat 1'));
      expect(kit.user.cards, hasLength(4));
      kit.clock.advance(const Duration(minutes: 2));
      await pass(looking('later', 'chat 1'));
      expect(kit.user.cards, hasLength(5));
    });

    test('is once where the machine does not name the chat', () async {
      kit.user.reflex = LendingAnswer.forThisChat;
      await pass(looking('today'));
      await pass(looking('today'));
      expect(kit.user.cards, hasLength(2));
    });

    test('ends when the rules change or the loan ends', () async {
      kit.user.reflex = LendingAnswer.forThisChat;
      await pass(looking('today', 'chat'));
      await set(PhoneAbility.calendar, AbilityAccess.off);
      await set(PhoneAbility.calendar, AbilityAccess.ask);
      await pass(looking('today', 'chat'));
      expect(kit.user.cards, hasLength(2));
      await kit.book.takeBack('studio');
      await kit.book.lend('studio');
      await pass(looking('today', 'chat'));
      expect(kit.user.cards, hasLength(3));
    });

    test('ends when somebody sets the clock back', () async {
      kit.user.reflex = LendingAnswer.forThisChat;
      await pass(looking('today', 'chat'));
      kit.clock.jumpTo(DateTime.utc(2020));
      await pass(looking('today', 'chat'));
      expect(kit.user.cards, hasLength(2));
    });
  });

  group('while a card is open', () {
    test('the same question waits for the answer', () async {
      final first = pass(looking('today'));
      final second = pass(looking('today'));
      await settle();
      expect(kit.user.cards, hasLength(1));
      kit.user.card.answer(LendingAnswer.once);
      await Future.wait([first, second]);
      expect(done, 2);
      expect(kit.user.cards, hasLength(1));
    });

    test('one yes makes one change', () async {
      final first = pass(changing('dinner'));
      final second = pass(changing('dinner'));
      await settle();
      expect(kit.user.cards, hasLength(1));
      kit.user.card.answer(LendingAnswer.once);
      await first;
      await settle();
      expect(done, 1);
      expect(kit.user.cards, hasLength(2));
      kit.user.card.answer(LendingAnswer.refuse);
      await expectLater(second, refusedAs(Refusal.declined));
    });

    test('a no to the same question is a no to all who ask it', () async {
      final both = [pass(changing('dinner')), pass(changing('dinner'))];
      await settle();
      kit.user.card.answer(LendingAnswer.refuse);
      for (final one in both) {
        await expectLater(one, refusedAs(Refusal.declined));
      }
      expect(kit.user.cards, hasLength(1));
    });

    test('another question about the same comes afterwards', () async {
      await set(PhoneAbility.shell, AbilityAccess.ask);
      final ls = pass(command('ls'));
      final rm = pass(command('rm -rf /'));
      await settle();
      expect(kit.user.cards, hasLength(1));
      kit.user.card.answer(LendingAnswer.once);
      await ls;
      await settle();
      expect(done, 1);
      expect(kit.user.cards, hasLength(2));
      expect(kit.user.card.request.detail, 'rm -rf /');
      kit.user.card.answer(LendingAnswer.refuse);
      await expectLater(rm, refusedAs(Refusal.declined));
    });

    test('always answers everybody in the queue', () async {
      final all = [
        pass(looking('today')),
        pass(looking('tomorrow')),
        pass(looking('next week')),
      ];
      await settle();
      kit.user.card.answer(LendingAnswer.always);
      await Future.wait(all);
      expect(kit.user.cards, hasLength(1));
      expect(done, 3);
    });

    test('other agents and other abilities have cards of their own', () async {
      final all = [
        pass(looking()),
        pass(looking(null, null, otto)),
        pass(changing()),
      ];
      await settle();
      expect(kit.user.open, hasLength(3));
      for (final card in kit.user.cards) {
        card.answer(LendingAnswer.once);
      }
      await Future.wait(all);
    });

    test('a change of the rules decides about what waits', () async {
      final looks = pass(looking());
      final changes = pass(changing());
      unawaited(expectLater(changes, refusedAs(Refusal.notShared)));
      await settle();
      expect(kit.user.open, hasLength(2));
      await set(PhoneAbility.calendar, const AbilityAccess(look: Access.on));
      expect(await looks, 1);
      await settle();
      expect(kit.user.open, isEmpty);
      // An answer that comes too late does nothing.
      for (final card in kit.user.cards) {
        card.answer(LendingAnswer.always);
      }
      await settle();
      expect(
        kit.book.rulesOf(vera)[PhoneAbility.calendar],
        const AbilityAccess(look: Access.on),
      );
    });

    test('the end of the loan refuses what waits', () async {
      final waiting = pass(looking());
      unawaited(expectLater(waiting, refusedAs(Refusal.notShared)));
      await settle();
      await kit.book.takeBack('studio');
      await settle();
      expect(kit.user.open, isEmpty);
      expect(done, 0);
    });

    test('cancelling takes the card away', () async {
      final cancel = CancelToken();
      final waiting = pass(looking(), cancel: cancel);
      unawaited(expectLater(waiting, throwsA(isA<CancelledException>())));
      await settle();
      cancel.cancel('Expired');
      await settle();
      expect(kit.user.card.isGone, isTrue);
      kit.user.card.answer(LendingAnswer.always);
      await settle();
      expect(done, 0);
      expect(kit.book.rulesOf(vera)[PhoneAbility.calendar], AbilityAccess.ask);
      final entry = (await kit.history).single;
      expect(entry.outcome, LendingOutcome.unanswered);
    });

    test('the card stays while somebody else asks the same', () async {
      final cancel = CancelToken();
      pass(looking('today'), cancel: cancel).ignore();
      final other = pass(looking('today'));
      await settle();
      cancel.cancel();
      await settle();
      expect(kit.user.open, hasLength(1));
      kit.user.card.answer(LendingAnswer.once);
      await other;
      expect(kit.user.cards, hasLength(1));
    });

    test('the card goes when only others wait behind it', () async {
      final cancel = CancelToken();
      pass(looking('today'), cancel: cancel).ignore();
      final other = pass(looking('tomorrow'));
      await settle();
      cancel.cancel();
      await settle();
      expect(kit.user.cards.first.isGone, isTrue);
      expect(kit.user.open.single.request.detail, 'tomorrow');
      kit.user.card.answer(LendingAnswer.once);
      await other;
    });

    test('a machine cannot ask until somebody taps the wrong button', () async {
      kit.user.reflex = LendingAnswer.refuse;
      Future<int> ask(int number) =>
          pass(looking('$number', null, Borrower('studio', 'agent $number')));
      for (var i = 0; i < CardPace.most; i++) {
        await expectLater(ask(i), refusedAs(Refusal.declined));
      }
      final tooMany = throwsA(
        isA<PhoneUnavailable>().having(
          (error) => error.obstacle,
          'obstacle',
          Obstacle.busy,
        ),
      );
      await expectLater(ask(100), tooMany);
      expect(kit.user.cards, hasLength(CardPace.most));

      // Another machine is not to blame.
      await kit.book.lend('laptop');
      await expectLater(
        pass(looking('x', null, const Borrower('laptop', 'default'))),
        refusedAs(Refusal.declined),
      );

      kit.clock.advance(CardPace.pause);
      kit.user.reflex = LendingAnswer.once;
      for (var i = 0; i < CardPace.most * 2; i++) {
        await ask(i);
      }
      expect(done, CardPace.most * 2);
    });

    test('no more than some requests wait', () async {
      final waiting = [
        for (var i = 0; i < LendingGate.maxWaiting; i++) pass(looking('$i')),
      ];
      for (final one in waiting) {
        one.ignore();
      }
      await settle();
      await expectLater(
        pass(looking('one more')),
        throwsA(isA<PhoneUnavailable>()),
      );
      expect(kit.user.cards, hasLength(1));
    });
  });

  test('a card nobody answers goes away', () async {
    final gate = LendingGate(
      phone: kit.phone,
      book: kit.book,
      history: kit.store.history,
      ask: kit.user.ask,
      longestWait: const Duration(milliseconds: 20),
    );
    await expectLater(gate.pass(looking(), act), refusedAs(Refusal.unanswered));
    expect(kit.user.card.isGone, isTrue);
    await gate.close();
  });

  test('a question that cannot be shown is not a yes', () async {
    final waiting = pass(looking());
    unawaited(expectLater(waiting, refusedAs(Refusal.unanswered)));
    await settle();
    kit.user.card.fail(StateError('no window'));
    await settle();
    expect(done, 0);
  });

  group('the system', () {
    test('is asked for its permission after the user has agreed', () async {
      kit.phone.setPermission(PhoneAbility.calendar, PermissionState.notAsked);
      kit.user.reflex = LendingAnswer.once;
      await pass(looking());
      expect(kit.phone.requested, [PhoneAbility.calendar]);
      expect(done, 1);
    });

    test('says no', () async {
      kit.phone.setPermission(PhoneAbility.calendar, PermissionState.notAsked);
      kit.phone.userAnswers[PhoneAbility.calendar] = PermissionState.denied;
      kit.user.reflex = LendingAnswer.once;
      await expectLater(pass(looking()), throwsA(isA<PhoneUnavailable>()));
      // Now a yes would not help, so nobody is asked.
      await expectLater(pass(looking()), throwsA(isA<PhoneUnavailable>()));
      expect(kit.user.cards, hasLength(1));
      expect(done, 0);
      expect((await kit.history).map((e) => e.outcome).toSet(), {
        LendingOutcome.failed,
      });
      expect((await kit.history).first.problem, contains('settings'));
    });

    test('cannot be asked while the app is not on the screen', () async {
      kit.phone
        ..setPermission(PhoneAbility.calendar, PermissionState.notAsked)
        ..isOnScreen = false;
      kit.user.reflex = LendingAnswer.once;
      await expectLater(
        pass(looking()),
        throwsA(
          isA<PhoneUnavailable>().having(
            (e) => e.obstacle,
            'obstacle',
            Obstacle.needsScreen,
          ),
        ),
      );
    });

    test('takes long, and meanwhile the user takes it back', () async {
      await set(PhoneAbility.calendar, allOn);
      kit.phone.setPermission(PhoneAbility.calendar, PermissionState.notAsked);
      final held = kit.phone.hold('request');
      final waiting = pass(looking());
      unawaited(expectLater(waiting, refusedAs(Refusal.notShared)));
      await settle();
      await set(PhoneAbility.calendar, AbilityAccess.off);
      held.complete();
      await settle();
      expect(done, 0);
    });

    test('is not asked about an ability the phone does not have', () async {
      kit = GateKit(phone: FakePhone(isAndroid: false));
      await kit.book.lend('studio');
      await expectLater(
        kit.gate.pass(
          const LendingRequest(
            borrower: vera,
            action: LentAction.readNotifications,
          ),
          act,
        ),
        throwsA(isA<PhoneUnavailable>()),
      );
      expect(kit.user.cards, isEmpty);
    });
  });

  test('what was read stays here if it is taken back meanwhile', () async {
    await set(PhoneAbility.calendar, allOn);
    final reading = Completer<int>();
    CancelToken? token;
    final waiting = kit.gate.pass(looking(), (_, cancel) {
      token = cancel;
      return reading.future;
    });
    unawaited(expectLater(waiting, refusedAs(Refusal.notShared)));
    await settle();
    await set(PhoneAbility.calendar, AbilityAccess.off);
    expect(token?.isCancelled, isTrue);
    reading.complete(1);
    await settle();
  });

  test(
    'a change that has begun is reported although it was taken back',
    () async {
      await set(PhoneAbility.calendar, allOn);
      final writing = Completer<int>();
      final waiting = kit.gate.pass(changing(), (_, _) => writing.future);
      await settle();
      await set(PhoneAbility.calendar, AbilityAccess.off);
      writing.complete(7);
      expect(await waiting, 7);
      expect((await kit.history).single.outcome, LendingOutcome.done);
    },
  );

  test('the act gets the rules of the moment, not of the request', () async {
    LendingRules? seen;
    final waiting = kit.gate.pass(looking(), (rules, _) async {
      seen = rules;
      return 0;
    });
    await settle();
    await kit.book.setRules(
      vera,
      kit.book
          .rulesOf(vera)
          .withScope(const LendingScope(calendarIds: {'work'})),
    );
    await settle();
    kit.user.card.answer(LendingAnswer.once);
    await waiting;
    expect(seen?.scope.calendarIds, {'work'});
  });

  test('the user reads what is meant, without tricks', () async {
    await set(PhoneAbility.shell, AbilityAccess.ask);
    final waiting = pass(command('ls ${' ' * 500}\u202E; rm -rf /'));
    waiting.ignore();
    await settle();
    expect(kit.user.card.request.detail, 'ls ⟨501 spaces⟩ ⟨U+202E⟩; rm -rf /');
    kit.user.card.answer(LendingAnswer.refuse);
    await settle();
    expect(
      (await kit.history).single.request.detail,
      'ls ⟨501 spaces⟩ ⟨U+202E⟩; rm -rf /',
    );
  });

  test('a description replaces the detail when the app may read it', () async {
    kit.user.reflex = LendingAnswer.refuse;
    Future<void> ask() => expectLater(
      kit.gate.pass(
        changing('id-7'),
        act,
        describe: (_) async => 'Dinner with Ana',
      ),
      refusedAs(Refusal.declined),
    );
    await ask();
    expect(kit.user.card.request.detail, 'Dinner with Ana');
    kit.phone.setPermission(PhoneAbility.calendar, PermissionState.notAsked);
    await ask();
    expect(kit.user.card.request.detail, 'id-7');
  });

  test('what goes wrong is in the history, and reaches the caller', () async {
    await set(PhoneAbility.calendar, allOn);
    for (final (error, problem) in [
      (const PhoneFailed('No such calendar.'), 'It did not work.'),
      (const FormatException('private text'), 'It did not work.'),
      (
        const PhoneUnavailable(Obstacle.busy, 'Try again later.'),
        'The phone could not do it at that moment.',
      ),
    ]) {
      await expectLater(
        kit.gate.pass<int>(looking(), (_, _) async => throw error),
        throwsA(same(error)),
      );
      expect((await kit.history).first.problem, problem);
    }
  });

  test('closing takes everything away', () async {
    pass(looking()).ignore();
    await settle();
    await kit.gate.close();
    await settle();
    expect(kit.user.open, isEmpty);
    await expectLater(pass(looking()), refusedAs(Refusal.notShared));
  });
}
