import 'package:fc_phone/fc_phone.dart';

import '../../support/app_harness.dart';

const vera = Borrower('studio', 'default');
const rune = Borrower('studio', 'rune');

/// Studio Mac may use the phone, Vera and Rune to different degrees, and they
/// have done a few things.
Future<void> lendToStudio(TestApp app) async {
  app.fillWithSamples();
  final book = app.lending.book;
  await book.lend('studio');
  await book.setRules(
    vera,
    book
        .rulesOf(vera)
        .withAccess(
          PhoneAbility.calendar,
          const AbilityAccess(look: Access.on, change: Access.ask),
        )
        .withAccess(
          PhoneAbility.location,
          const AbilityAccess(look: Access.off, change: Access.off),
        ),
  );
}

/// Entries of yesterday and today.
void addHistory(TestApp app) {
  void add(
    Borrower borrower,
    LentAction action,
    LendingOutcome outcome, [
    String? detail,
  ]) => app.lendingStore.history.add(
    LendingRequest(
      borrower: borrower,
      action: action,
      detail: detail,
      from: action.ability == PhoneAbility.calendar ? app.now : null,
    ),
    outcome,
  );

  app.lendingClock.jumpTo(app.now.subtract(const Duration(days: 1)));
  add(rune, LentAction.locate, LendingOutcome.refused);
  add(
    vera,
    LentAction.createEvent,
    LendingOutcome.done,
    'Dentist with Dr. Okafor',
  );
  app.lendingClock.jumpTo(app.now);
  add(vera, LentAction.readEvents, LendingOutcome.done);
  add(vera, LentAction.takePicture, LendingOutcome.unanswered);
  add(rune, LentAction.showNotice, LendingOutcome.done, 'The report is ready');
}
