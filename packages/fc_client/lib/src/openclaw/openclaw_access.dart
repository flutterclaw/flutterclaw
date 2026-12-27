import 'package:fc_openclaw/fc_openclaw.dart';

import '../api/machine.dart';
import '../api/trouble.dart';

/// What a connection may ask for when it has a shared token or password, which
/// the gateway trusts fully.
const fullScopes = [
  OperatorScope.admin,
  OperatorScope.read,
  OperatorScope.write,
  OperatorScope.approvals,
  OperatorScope.questions,
];

/// What the gateway's welcome allows this phone to do.
///
/// Editing and branching are missing: rewinding a session needs rights that a
/// phone does not get with a setup code, and copies of a chat cannot be cut at
/// a message.
Set<Ability> openClawAbilities(GatewayHello hello) {
  final granted = hello.auth.scopes;
  bool may(String scope) =>
      granted.isEmpty || OperatorScope.covers(granted, scope);
  final canRead = may(OperatorScope.read);
  final canWrite = may(OperatorScope.write);
  final isAdmin = may(OperatorScope.admin);
  bool offers(String method) => hello.offers(method);
  return {
    if (canWrite && offers('chat.send')) ...{
      Ability.steer,
      Ability.queue,
      Ability.attachments,
    },
    if (canWrite && offers('sessions.patch')) ...{
      Ability.renameChat,
      Ability.pinChat,
      Ability.archiveChat,
      Ability.markUnread,
      Ability.chooseModel,
      Ability.chooseEffort,
    },
    if (isAdmin && offers('sessions.delete')) Ability.deleteChat,
    if (isAdmin && offers('sessions.compact')) Ability.compact,
    if (canRead) ...{Ability.search, Ability.export},
    if (canRead && offers('commands.list')) Ability.commands,
    if (canRead && offers('cron.list')) Ability.routines,
    if (isAdmin && offers('cron.add')) Ability.editRoutines,
    if (canRead && offers('skills.status')) Ability.skills,
    if (isAdmin && offers('skills.update')) Ability.toggleSkills,
  };
}

/// For what the gateway of this kind cannot do.
Never unsupported([String? detail]) =>
    throw Trouble(TroubleKind.unsupported, detail: detail);
