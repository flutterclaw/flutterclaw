import 'package:fc_client/fc_client.dart' show Fleet, Machine;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/parts/attempt.dart';
import '../../../words/words.dart';

/// Asks how [machine] is to be called.
Future<void> renameMachine(
  BuildContext context,
  Fleet fleet,
  Machine machine,
) async {
  final words = context.words;
  final old = machine.nameFor(words);
  final name = await showFcPrompt(
    context,
    title: words.machinesRename,
    message: words.machinesRenameWhy,
    confirm: words.appSave,
    initial: old,
  );
  final next = name?.trim() ?? '';
  if (next.isEmpty || next == old || !context.mounted) return;
  await attempt(context, () => fleet.rename(machine.id, next));
}
