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
/// [putBack] is for things that never reach the trash. [onBack] is for what is
/// left to do when it is there again.
void offerUndelete(
  BuildContext context,
  ThisPhone phone, {
  required TrashKind kind,
  required String name,
  required String text,
  Future<void> Function()? putBack,
  FutureOr<void> Function()? onBack,
}) => showFcNotice(
  context,
  text,
  icon: FcIcon.delete,
  action: context.words.appUndo,
  onAction: () => attempt(context, () async {
    final item = (await phone.storage.trash())
        .where((item) => item.kind == kind && item.name == name)
        .fold<TrashItem?>(
          null,
          (last, item) => last == null || item.deletedAt.isAfter(last.deletedAt)
              ? item
              : last,
        );
    if (item != null) {
      await phone.storage.restore(item.id);
    } else if (putBack != null) {
      await putBack();
    } else {
      throw const Trouble(TroubleKind.notFound);
    }
    await onBack?.call();
  }),
);
