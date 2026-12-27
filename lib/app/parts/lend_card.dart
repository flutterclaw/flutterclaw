import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart'
    show LentAction, PermissionState, PhoneAbility;
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../look/abilities.dart';
import '../look/deeds.dart';
import '../look/machines.dart';
import '../services/app_services.dart';
import '../services/lending_desk.dart';
import '../state/live_watch.dart';
import 'answering.dart';
import 'attempt.dart';

/// An agent of another machine asks for something of this phone.
class LendCard extends ConsumerWidget {
  const LendCard(this.lending, {this.index = 1, this.count = 1, super.key});

  final OpenLending lending;
  final int index;
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final request = lending.request;
    final action = request.action;
    final ability = action.ability;
    final phone = ref.watch(phoneProvider);
    final machine = ref
        .watch(fleetProvider)
        .find(request.borrower.machineId)
        ?.nameWithin(context);
    void answer(LendingAnswer answer) {
      if (!ref.read(answerGuardProvider).accepts(lending.id)) return;
      const Answering(isSent: true).dispatch(context);
      lending.answer(answer);
    }

    final to = machine ?? request.borrower.machineId;
    // Commands and files are read line by line, and they can be long.
    final lines = switch (request.detail) {
      final detail? when ability == PhoneAbility.shell => words.revealed(
        detail,
      ),
      _ => null,
    };
    return StreamBuilder(
      stream: phone.changes,
      builder: (context, _) => FcDeviceRequestCard(
        id: lending.id,
        icon: action.deed.icon,
        title: words.wants(
          borrowerName(context, ref, request.borrower), //
          action.deed,
        ),
        wants: lines == null ? lentWhat(context, request) : null,
        preview: lines == null
            ? null
            : FcCommandPreview(
                lines,
                language: action == LentAction.runCommand ? 'bash' : 'text',
              ),
        goesTo: switch (action) {
          LentAction.runCommand ||
          LentAction.manageProcess => words.lendPrintsTo(to),
          LentAction.readFile || LentAction.searchFiles => words.lendGoesTo(to),
          _ when action.isChange => words.lendStaysHere(to),
          _ => words.lendGoesTo(to),
        },
        index: index,
        count: count,
        blocked: phone.permission(ability) == PermissionState.denied
            ? words.lendBlocked
            : null,
        settingsLabel: words.lendSettings,
        // Not the page for notifications: every permission is on that of the app.
        onSettings: () => unawaited(
          attempt(context, ref.read(outsideProvider).openSystemSettings),
        ),
        onDeny: () => answer(LendingAnswer.refuse),
        onOnce: () => answer(LendingAnswer.once),
        // A card is read in passing. That is not enough for these two.
        onAllow: ability == PhoneAbility.shell || ability == PhoneAbility.screen
            ? null
            : () => answer(LendingAnswer.always),
      ),
    );
  }
}

/// "Vera on Studio Mac".
String borrowerName(BuildContext context, WidgetRef ref, Borrower borrower) {
  final words = context.words;
  final machine = ref.watch(fleetProvider).find(borrower.machineId);
  final machineName = machine?.nameWithin(context) ?? borrower.machineId;
  final agentId = borrower.agentId;
  if (agentId == null) return words.lendSomebodyOn(machineName);
  final agent = machine?.agents.all
      .watch(context)
      .where((agent) => agent.id == agentId)
      .firstOrNull;
  return words.lendAgentOn(words.revealed(agent?.name ?? agentId), machineName);
}

/// "New event: Dentist · Tomorrow, 9:00". In the card and in the history.
String lentWhat(BuildContext context, LendingRequest request) {
  final words = context.words;
  final when = When.of(context);
  final detail = request.detail;
  final what = detail == null || detail.isEmpty
      ? words.lent(request.action)
      : words.lendWhat(words.lent(request.action), words.revealed(detail));
  return switch ((request.from, request.to)) {
    (null, null) => what,
    (final from?, null) => words.lendWhen(what, when.full(from)),
    (null, final to?) => words.lendWhen(what, when.full(to)),
    (final from?, final to?) => words.lendWhen(what, when.span(from, to)),
  };
}
