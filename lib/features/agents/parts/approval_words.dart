import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// When an agent asks before it does something.
extension ApprovalModeWords on Words {
  String approvalMode(ApprovalMode mode) => switch (mode) {
    ApprovalMode.manual => agentsAskAlways,
    ApprovalMode.smart => agentsAskSmart,
    ApprovalMode.off => agentsAskNever,
  };

  /// What that means in practice.
  String aboutApprovalMode(ApprovalMode mode) => switch (mode) {
    ApprovalMode.manual => agentsAskAlwaysMore,
    ApprovalMode.smart => agentsAskSmartMore,
    ApprovalMode.off => agentsAskNeverMore,
  };
}
