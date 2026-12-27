import '../../api/interaction.dart';
import '../../api/tool.dart';

/// What the policy says about one call.
sealed class PolicyDecision {
  const PolicyDecision();
}

final class CallAllowed extends PolicyDecision {
  const CallAllowed(this.risk);

  final ToolRisk risk;
}

final class CallRefused extends PolicyDecision {
  const CallRefused(this.reason);

  /// A full sentence for the model.
  final String reason;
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
  });

  final ToolRisk risk;
  final ToolActionSummary action;

  /// The action without anything that was looked up, which strangers may have
  /// written.
  final String plainAction;
  final List<ApprovalChoice> choices;

  /// Whether a second model may decide instead of the user.
  final bool mayBeReviewed;
}
