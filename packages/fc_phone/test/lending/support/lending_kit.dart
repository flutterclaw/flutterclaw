import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';

const Borrower vera = Borrower('studio', 'vera');
const Borrower otto = Borrower('studio', 'otto');
const Borrower gateway = Borrower('office', null);

/// A question that was shown, waiting for the test to be the user.
final class ShownCard {
  ShownCard(this.request, this.cancel);

  final LendingRequest request;
  final CancelToken cancel;
  final Completer<LendingAnswer> _answer = Completer();

  bool get isGone => cancel.isCancelled;

  void answer(LendingAnswer answer) => _answer.complete(answer);

  void fail(Object error) => _answer.completeError(error);
}

/// The user, who either answers by [reflex] or looks at [cards].
final class FakeUser {
  final List<ShownCard> cards = [];
  LendingAnswer? reflex;

  Future<LendingAnswer> ask(LendingRequest request, CancelToken cancel) {
    final card = ShownCard(request, cancel);
    cards.add(card);
    if (reflex case final answer?) card.answer(answer);
    return card._answer.future;
  }

  ShownCard get card => cards.last;
  List<ShownCard> get open => [
    for (final card in cards)
      if (!card.isGone) card,
  ];
}

/// Lets everything run that is ready to run.
Future<void> settle([int turns = 30]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

LendingRules rulesWith(
  Map<PhoneAbility, AbilityAccess> abilities, [
  LendingScope scope = const LendingScope(),
]) => LendingRules(abilities: abilities, scope: scope);

const AbilityAccess allOn = AbilityAccess(look: Access.on, change: Access.on);

/// A gate with everything around it.
final class GateKit {
  GateKit({FakePhone? phone, LendingStore? store})
    : phone = phone ?? FakePhone(),
      clock = ManualClock() {
    this.store = store ?? LendingStore.memory(clock: clock);
    gate = LendingGate(
      phone: this.phone,
      book: this.store.book,
      history: this.store.history,
      ask: user.ask,
      clock: clock,
    );
  }

  final FakePhone phone;
  final ManualClock clock;
  final FakeUser user = FakeUser();
  late final LendingStore store;
  late final LendingGate gate;

  LendingBook get book => store.book;

  Future<List<LendingEntry>> get history => store.history.read();

  Future<void> close() async {
    await gate.close();
    store.close();
    phone.dispose();
  }
}
