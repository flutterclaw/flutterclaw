import '../../api/tool.dart';
import '../pipeline/shown_text.dart';
import 'command_guard.dart';

/// Why an answer given earlier does not count.
enum FreshReason {
  /// The call could act on what a stranger wrote.
  strangerInTurn(
    'Text from a stranger entered this turn, so this is asked again.',
  ),

  /// The call could make what a stranger wrote last.
  strangerWouldStay(
    'Text from a stranger entered this turn, and the agent will follow what is '
    'written here in later conversations too, so this is asked.',
  );

  const FreshReason(this.text);

  final String text;
}

/// What the user reads about a call: what the tool says about itself, with
/// nothing hidden in it, what is dangerous about its command, and why it is
/// asked although it is usually allowed.
ToolActionSummary shownAction(
  ToolActionSummary own,
  List<CommandFinding> findings, {
  FreshReason? reason,
}) {
  final labels = [for (final finding in findings) finding.label].join(', and ');
  final explanation = findings.isEmpty
      ? own.explanation
      : 'This command $labels.';
  final scopeLabel = own.scopeLabel;
  return ToolActionSummary(
    action: withVisibleControls(own.action),
    explanation: withVisibleControls(
      reason == null ? explanation : '$explanation ${reason.text}',
    ),
    scope: findings.isEmpty
        ? own.scope
        : ([for (final finding in findings) finding.id]..sort()).join('+'),
    scopeLabel: findings.isEmpty
        ? (scopeLabel == null ? null : withVisibleControls(scopeLabel))
        : 'any command that $labels',
    facts: shownFacts(own.facts),
  );
}
