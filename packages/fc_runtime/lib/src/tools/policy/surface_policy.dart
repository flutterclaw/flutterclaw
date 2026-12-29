import '../../api/principal.dart';
import '../../api/tool.dart';

/// What a surface may do, before rules and earlier answers are looked at.
enum PolicyAnswer {
  allow,

  /// Somebody who may approve has to agree. For surfaces of other people that
  /// is the owner, through a notification.
  ask,

  /// Runs only where the user allowed it beforehand, because nobody is there
  /// to ask.
  onlyIfAllowed,
  deny,
}

/// The table in `docs/architecture/security.md`. An unknown combination cannot
/// occur: both enums are matched exhaustively.
PolicyAnswer policyOf(Surface surface, ToolRisk risk) => switch (surface) {
  Surface.app || Surface.client => switch (risk) {
    ToolRisk.read || ToolRisk.write || ToolRisk.sandbox => PolicyAnswer.allow,
    ToolRisk.readPrivate ||
    ToolRisk.outbound ||
    ToolRisk.control ||
    ToolRisk.spend => PolicyAnswer.ask,
  },
  Surface.directMessage => switch (risk) {
    ToolRisk.read || ToolRisk.write || ToolRisk.sandbox => PolicyAnswer.allow,
    ToolRisk.readPrivate ||
    ToolRisk.outbound ||
    ToolRisk.control => PolicyAnswer.ask,
    ToolRisk.spend => PolicyAnswer.deny,
  },
  // Which tools a group gets is decided by name; see [groupTools].
  Surface.group =>
    risk == ToolRisk.read ? PolicyAnswer.allow : PolicyAnswer.deny,
  Surface.peer => switch (risk) {
    ToolRisk.read => PolicyAnswer.allow,
    ToolRisk.write => PolicyAnswer.ask,
    _ => PolicyAnswer.deny,
  },
  Surface.scheduled => switch (risk) {
    ToolRisk.read || ToolRisk.write || ToolRisk.sandbox => PolicyAnswer.allow,
    ToolRisk.readPrivate || ToolRisk.outbound => PolicyAnswer.onlyIfAllowed,
    ToolRisk.control || ToolRisk.spend => PolicyAnswer.deny,
  },
  // A subagent is judged by the surface of the turn that started it. Without
  // one it gets what can do no harm.
  Surface.subagent =>
    risk == ToolRisk.read ? PolicyAnswer.allow : PolicyAnswer.deny,
};

/// The only tools of a group conversation, where anybody can write. When the
/// owner writes there, their own direct chat is what counts:
/// [Principal.rulesOf].
const Set<String> groupTools = {'web_search', 'web_extract', 'clarify'};

/// Actions that ask again once untrusted text entered the turn, because that
/// text may be what the model is acting on.
bool isSensitiveAfterUntrusted(ToolRisk risk) => switch (risk) {
  ToolRisk.outbound || ToolRisk.control || ToolRisk.spend => true,
  ToolRisk.read ||
  ToolRisk.readPrivate ||
  ToolRisk.write ||
  ToolRisk.sandbox => false,
};
