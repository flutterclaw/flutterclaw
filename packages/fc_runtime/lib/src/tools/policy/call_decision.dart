import '../../api/interaction.dart';
import '../../api/tool.dart';

/// Why a routine cannot change what stays after it has read text of others, with
/// what it can do instead, or its work would be lost without a word.
const String standingTextInRoutine =
    'Text from others is in this conversation, so memory, skills, the tasks of '
    'routines, AGENTS.md and HEARTBEAT.md cannot change in this run. Nothing was '
    'changed. Only deleting tasks of HEARTBEAT.md, each with all lines below it, '
    'or ticking them off ([ ] to [x]) with write_file or patch works, if every '
    'other line stays as it is. Keep what the next run needs in another file, '
    'such as notes/<name>.md, and read that file at the beginning of each run.';

/// What the policy says about one call.
sealed class PolicyDecision {
  const PolicyDecision();
}

final class CallAllowed extends PolicyDecision {
  const CallAllowed(
    this.risk, {
    this.keepsInstructions = false,
    this.keepsToSite = false,
  });

  final ToolRisk risk;

  /// Whether the call is a command that must not change `AGENTS.md`, because
  /// nobody was told that it might.
  final bool keepsInstructions;

  /// As in [ToolContext].
  final bool keepsToSite;
}

final class CallRefused extends PolicyDecision {
  const CallRefused(this.reason, {this.missing});

  /// A full sentence for the model.
  final String reason;

  /// The tool that the user can allow for the routine that wanted it.
  final String? missing;
}

/// The tool has to look up what the call does before anything can be decided,
/// because the user may be asked or an earlier answer may cover it.
final class CallNeedsLookUp extends PolicyDecision {
  const CallNeedsLookUp();
}

/// Somebody has to agree first.
final class CallNeedsApproval extends PolicyDecision {
  const CallNeedsApproval({
    required this.risk,
    required this.action,
    required this.plainAction,
    required this.choices,
    required this.mayBeReviewed,
    this.keepsInstructions = false,
    this.keepsToSite = false,
    required this.ruleName,
  });

  final ToolRisk risk;
  final ToolActionSummary action;

  /// The action in English, for a model that decides, and without anything that
  /// was looked up, which strangers may have written.
  final String plainAction;
  final List<ApprovalChoice> choices;

  /// Whether a second model may decide instead of the user.
  final bool mayBeReviewed;

  /// As in [CallAllowed].
  final bool keepsInstructions;
  final bool keepsToSite;

  /// Under which name an answer is kept: that of the tool, or one for all tools
  /// it holds for.
  final String ruleName;
}
