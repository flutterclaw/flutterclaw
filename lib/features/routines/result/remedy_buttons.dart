import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/parts/model_sheet.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart' show ProviderView;
import '../../../words/words.dart';
import '../actions.dart';
import '../form.dart';
import '../groups.dart';
import '../support.dart';
import 'advice.dart';

/// Those of [remedies] that can be done here: a routine that only its machine
/// can change keeps its model, and not every provider has a page to pay.
List<RunRemedy> possibleRemedies(
  List<RunRemedy> remedies,
  RoutineEntry entry,
  ProviderView? account,
) {
  final canEdit = changesRoutines(entry.machine) && entry.routine.canEdit;
  final isPhone = entry.machine.kind == MachineKind.phone;
  return [
    for (final remedy in remedies)
      if (switch (remedy) {
        RunRemedy.editRoutine || RunRemedy.chooseModel => canEdit,
        RunRemedy.openBilling => account?.billingUrl != null,
        // The accounts of another machine are not here.
        RunRemedy.connectAccount || RunRemedy.openAccount => isPhone,
      })
        remedy,
  ];
}

/// The buttons for what helps after a run that failed.
class RemedyButtons extends ConsumerStatefulWidget {
  const RemedyButtons({
    required this.remedies,
    required this.entry,
    required this.actions,
    this.account,
    this.onTaken,
    super.key,
  });

  /// The best first, see [possibleRemedies].
  final List<RunRemedy> remedies;
  final RoutineEntry entry;
  final RoutineActing<StatefulWidget> actions;

  /// The account that did not work, as far as it is known.
  final ProviderView? account;

  /// The user has seen to it, so that the next thing is to try again.
  final VoidCallback? onTaken;

  @override
  ConsumerState<RemedyButtons> createState() => _RemedyButtonsState();
}

class _RemedyButtonsState extends ConsumerState<RemedyButtons> with Acting {
  Future<void> _take(RunRemedy remedy) async {
    final account = widget.account;
    switch (remedy) {
      case RunRemedy.connectAccount:
        context.cover(const AddAccountCover());
      case RunRemedy.openAccount:
        context.cover(
          SettingsCover([
            const AccountsSpot(),
            if (account != null) AccountSpot(account.id),
          ]),
        );
      case RunRemedy.openBilling:
        final outside = ref.read(outsideProvider);
        if (!await act(() => outside.browse(account!.billingUrl!))) return;
      case RunRemedy.chooseModel:
        return _chooseModel();
      case RunRemedy.editRoutine:
        return widget.actions.editRoutine(widget.entry);
    }
    if (mounted) widget.onTaken?.call();
  }

  void _chooseModel() {
    final RoutineEntry(:machine, :routine) = widget.entry;
    final usual = context.words.routinesUsualModel;
    unawaited(
      showModelSheet(
        context,
        machine: machine,
        agentId: routine.agentId,
        modelId: routine.model,
        // One that is gone may still be in the lists.
        asksAgain: true,
        onModel: (option) => unawaited(_use(option.id, option.name)),
        onUsual: () => unawaited(_use(null, usual)),
      ),
    );
  }

  /// Changes the model and nothing else.
  Future<void> _use(String? model, String name) async {
    final words = context.words;
    final RoutineEntry(:machine, :routine) = widget.entry;
    final form = RoutineForm.of(routine, ref.read(nowProvider)());
    final done = await act(
      () => machine.routines!.save(
        routine,
        form.copyWith(model: () => model).draft,
      ),
    );
    if (!done || !mounted) return;
    // The notice can outlive the page.
    final after = lastingContext(context);
    final entry = widget.entry;
    showFcNotice(
      context,
      words.routinesModelChanged(routine.name, name),
      icon: FcIcon.check,
      action: words.routinesRunAgain,
      onAction: () => unawaited(
        attempt(
          after,
          () => machine.routines!.run(latestOf(entry)),
          done: words.routinesStarted(routine.name),
        ),
      ),
    );
    widget.onTaken?.call();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Wrap(
      spacing: FcSpace.x2,
      runSpacing: FcSpace.x2,
      children: [
        for (final remedy in widget.remedies)
          FcButton(
            label: switch (remedy) {
              RunRemedy.connectAccount => words.chatConnectAccount,
              RunRemedy.openAccount when widget.account == null =>
                words.routinesOpenAccounts,
              RunRemedy.openAccount => words.chatUpdateAccount,
              RunRemedy.openBilling => words.chatOpenBilling,
              RunRemedy.chooseModel => words.chatChooseModel,
              RunRemedy.editRoutine => words.routinesChange,
            },
            kind: FcButtonKind.secondary,
            size: FcButtonSize.small,
            onPressed: isBusy() ? null : () => unawaited(_take(remedy)),
          ),
      ],
    );
  }
}
