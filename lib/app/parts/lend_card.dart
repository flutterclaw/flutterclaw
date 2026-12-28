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
    final who = borrowerName(context, ref, request.borrower);
    final what = words.ability(ability);
    final half = action.isChange ? 'change' : 'look';
    return StreamBuilder(
      stream: phone.changes,
      builder: (context, _) => FcDeviceRequestCard(
        id: lending.id,
        icon: action.deed.icon,
        title: words.wants(
          who, //
          action.deed,
        ),
        preview: _preview(context, request),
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
        options: [
          if (request.chatId != null)
            FcApprovalOption(
              id: LendingAnswer.forThisChat.name,
              label: words.askForChat,
              covers: words.lendCoversChat(half, who, what),
            ),
          // A card is read in passing. That is not enough for these two.
          if (ability != PhoneAbility.shell && ability != PhoneAbility.screen)
            FcApprovalOption(
              id: LendingAnswer.always.name,
              label: words.askAlways,
              covers: words.lendCoversAlways(half, who, what),
              confirm: true,
            ),
          FcApprovalOption(
            id: LendingAnswer.never.name,
            label: words.lendNever,
            covers: words.lendCoversNever(who, what),
          ),
        ],
        onOption: (id) => answer(LendingAnswer.values.byName(id)),
      ),
    );
  }

  /// All that the agent wrote. A long text opens on a tap.
  static FcPreview _preview(BuildContext context, LendingRequest request) {
    final words = context.words;
    final detail = request.detail ?? '';
    if (detail.isEmpty) return FcTextPreview(lentWhat(context, request));
    if (request.action.ability == PhoneAbility.shell) {
      return FcCommandPreview(
        words.revealed(detail),
        language: request.action == LentAction.runCommand ? 'bash' : 'text',
      );
    }
    return FcTextPreview(
      words.revealed(detail),
      title: _whenOf(context, request, words.lent(request.action)),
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
  final detail = request.detail;
  final what = detail == null || detail.isEmpty
      ? words.lent(request.action)
      : words.lendWhat(words.lent(request.action), words.revealed(detail));
  return _whenOf(context, request, what);
}

/// [what] with the time it is about, if any.
String _whenOf(BuildContext context, LendingRequest request, String what) {
  final words = context.words;
  final when = When.of(context);
  return switch ((request.from, request.to)) {
    (null, null) => what,
    (final from?, null) => words.lendWhen(what, when.full(from)),
    (null, final to?) => words.lendWhen(what, when.full(to)),
    (final from?, final to?) => words.lendWhen(what, when.span(from, to)),
  };
}
