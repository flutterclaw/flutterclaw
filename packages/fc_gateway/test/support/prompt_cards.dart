import 'package:fc_runtime/fc_runtime.dart';

/// An approval of [toolName] that is open now.
ApprovalPrompt cardOf(
  String toolName, {
  String action = 'Do it',
  ActionFacts facts = const ActionFacts(),
  String? scopeLabel,
  bool goesOnInApp = false,
}) => ApprovalPrompt(
  id: 'a1',
  sessionId: 's1',
  agentId: 'default',
  generation: 2,
  createdAt: DateTime.utc(2027),
  toolName: toolName,
  action: action,
  explanation: 'It is why.',
  risk: ToolRisk.outbound,
  choices: [
    ApprovalChoice.once,
    if (scopeLabel != null) ...[ApprovalChoice.session, ApprovalChoice.always],
    ApprovalChoice.deny,
  ],
  scopeLabel: scopeLabel,
  facts: facts,
  goesOnInApp: goesOnInApp,
);
