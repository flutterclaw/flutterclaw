import 'package:fc_client/fc_client.dart' show Fleet, Machine;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/parts/attempt.dart';
import '../../../words/words.dart';

/// Asks, and forgets [machine]. Whether it is gone.
Future<bool> removeMachine(
  BuildContext context,
  Fleet fleet,
  Machine machine,
) async {
  final words = context.words;
  final name = machine.nameFor(words);
  final isSure = await showFcConfirm(
    context,
    title: words.machinesRemoveAsk(name),
    message: words.machinesRemoveWhy(name),
    confirm: words.appRemove,
    destructive: true,
  );
  if (!isSure || !context.mounted) return false;
  return attempt(
    context,
    () => fleet.remove(machine.id),
    done: words.machinesRemoved(name),
  );
}
