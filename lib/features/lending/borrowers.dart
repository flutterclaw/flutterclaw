import 'package:fc_client/fc_client.dart' show Machine, MachineKind;
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'lending_model.dart';

/// Stands for all agents of a machine in the address of a page.
const everyAgent = '*';

extension BorrowersOf on Machine {
  /// Whether a request says which agent it comes from. OpenClaw only says that
  /// it is one of its own, so there is one decision for all of them.
  bool get tellsWhoAsks => kind != MachineKind.openClaw;

  /// Whose rules count when [agentId] asks for something.
  Borrower borrower(String agentId) =>
      Borrower(id, tellsWhoAsks ? agentId : null);

  /// How [borrower] is called: "Vera", or "An agent on Home server". Only for
  /// use while building.
  String borrowerIn(BuildContext context, Borrower borrower) {
    final agentId = borrower.agentId;
    if (agentId == null) {
      return context.words.lendSomebodyOn(nameWithin(context));
    }
    return agents.all
            .watch(context)
            .where((agent) => agent.id == agentId)
            .firstOrNull
            ?.name ??
        agentId;
  }
}

/// What "Reset to standard" leads back to.
LendingRules standardFor(LendingBook book, Borrower borrower) =>
    borrower.agentId == null
    ? LendingRules.initial
    : book.rulesOf(Borrower(borrower.machineId, null));

extension LendingSummary on Words {
  /// What [rules] allow the agents of a machine of this [kind], in a few words.
  String lendingSummary(MachineKind kind, LendingRules rules, Phone phone) =>
      switch (kind.summarize(rules, kind.lendable(phone.abilities))) {
        (on: 0, ask: 0) => lendingSummaryNothing,
        (on: 0, ask: _) => lendingSummaryAsks,
        (on: final on, ask: 0) => lendingSummaryOn(on),
        (on: final on, ask: _) => lendingSummaryBoth(on),
      };

  /// What the agents of a machine of this [kind] do without a decision of the
  /// user.
  String lendingLentNoteOf(MachineKind kind) =>
      kind == MachineKind.hermes ? lendingLentNoteHermes : lendingLentNote;

  /// Why the page of an agent does not list everything the phone can do.
  String lendingLacks(MachineKind kind) =>
      kind == MachineKind.hermes ? lendingLacksHermes : lendingLacksOpenClaw;
}
