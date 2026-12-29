import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/model_sheet.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// Lets the user pick a model of any connected account. Nothing happens when
/// they pick none.
Future<void> chooseModel(
  BuildContext context,
  WidgetRef ref, {
  required ModelRef? chosen,
  required ValueChanged<ModelRef> onChosen,
}) async {
  final phone = ref
      .read(fleetProvider)
      .machines
      .value
      .where((machine) => machine.kind == MachineKind.phone)
      .firstOrNull;
  if (phone == null) return;
  await showModelSheet(
    context,
    machine: phone,
    modelId: chosen?.toString(),
    onModel: (option) {
      if (ModelRef.tryParse(option.id) case final model?) onChosen(model);
    },
  );
}

/// Saves the default model and its fallbacks after [change], and offers to take
/// it back with a notice that says [done].
///
/// [change] gets them as they are now: a sheet or a menu may have been open
/// while something else changed them.
Future<void> saveModels(
  BuildContext context,
  Accounts accounts,
  DefaultModels Function(DefaultModels now) change, {
  String? done,
}) async {
  // The row that asked may be gone by the time Undo is tapped, such as a
  // removed fallback.
  final stays = Navigator.of(context).context;
  final before = accounts.models.value;
  final next = change(before);
  final model = next.model;
  if (model == null) return;
  final undo = context.words.appUndo;
  final saved = await attempt(
    stays,
    () => saveDefaults(accounts, model, next.fallbacks),
  );
  if (!saved || done == null || !stays.mounted) return;
  final previous = before.model;
  showFcNotice(
    stays,
    done,
    icon: FcIcon.done,
    action: previous == null ? null : undo,
    onAction: previous == null
        ? null
        : () {
            if (!stays.mounted) return;
            unawaited(
              attempt(
                stays,
                () => saveDefaults(accounts, previous, before.fallbacks),
              ),
            );
          },
  );
}

/// Saves both, also that the user has not decided about [fallbacks].
Future<void> saveDefaults(
  Accounts accounts,
  ModelRef model,
  List<ModelRef>? fallbacks,
) async {
  await accounts.setDefault(model, fallbacks: fallbacks);
  if (fallbacks == null && accounts.models.value.fallbacks != null) {
    await accounts.setFallbacks(null);
  }
}
