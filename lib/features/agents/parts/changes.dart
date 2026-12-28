import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

extension AgentChanges on PhoneAgents {
  /// Changes a part of an agent, on top of whatever it is at that moment. Somebody
  /// else may change another part of it at the same time.
  Future<AgentProfile> change(
    String agentId,
    AgentProfile Function(AgentProfile agent) edit,
  ) async {
    AgentProfile latest() => all.value.firstWhere(
      (agent) => agent.id == agentId,
      orElse: () => throw const Trouble(TroubleKind.notFound),
    );
    try {
      return await save(edit(latest()));
    } on Trouble catch (trouble) {
      if (trouble.kind != TroubleKind.changed) rethrow;
      return save(edit(latest()));
    }
  }

  /// Who answers by default once [agentId] is gone. Null when nothing changes.
  AgentProfile? heirOf(String agentId) {
    final isDefault = all.value.any(
      (agent) => agent.id == agentId && agent.isDefault,
    );
    if (!isDefault) return null;
    return all.value.where((agent) => agent.id != agentId).firstOrNull;
  }
}

/// A context that is still there after the page at [context] was closed, for
/// what has to be said about it then.
BuildContext lastingContext(BuildContext context) =>
    Navigator.of(context).context;

/// Says that something was deleted, and takes it back if the user wants that.
///
/// [trashId] is what the deletion returned: another thing of the same name may be
/// in the trash. Without it there is no way back. [onBack] is for what is left to
/// do when it is there again.
void offerUndelete(
  BuildContext context,
  ThisPhone phone, {
  required String? trashId,
  required String text,
  FutureOr<void> Function()? onBack,
}) => showFcNotice(
  context,
  text,
  icon: FcIcon.delete,
  action: trashId == null ? null : context.words.appUndo,
  onAction: trashId == null
      ? null
      : () => attempt(context, () async {
          await phone.storage.restore(trashId);
          await onBack?.call();
        }),
);
