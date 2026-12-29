import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../addresses/own_requests.dart';
import '../pipeline/shown_text.dart';
import 'command_finding.dart';

/// Why an answer given earlier does not count.
enum FreshReason {
  /// The call could act on what a stranger wrote.
  strangerInTurn,

  /// The call could make what a stranger wrote last.
  strangerWouldStay,

  /// Somebody besides the owner wants to write what lasts.
  otherPersonWouldStay,

  /// What a stranger wrote is still in the conversation.
  strangerInChat,

  /// The call sends what the agent has put together itself, and a stranger may
  /// have told it what.
  ownRequest;

  String text(Phrases say) => switch (this) {
    strangerInTurn => say(
      'The agent has just read text from a stranger, so you are asked again.',
    ),
    strangerWouldStay => say(
      'Text from a stranger is in this chat, and the agent will follow what is '
      'written here in later chats too, so you are asked.',
    ),
    otherPersonWouldStay => say(
      'Somebody else asks for it, and the agent will follow what is written '
      'here in later chats too, so you are asked.',
    ),
    strangerInChat => say(
      'Text from a stranger is in this chat, so you are asked again.',
    ),
    ownRequest => aboutOwnRequests(say),
  };
}

/// The card about addresses the agent has put together itself. For a command it
/// says so about the command, which is [shown], with what is in the addresses
/// in words that can be read.
ToolActionSummary shownRequests(
  ToolActionSummary? shown,
  List<OwnRequest> own,
  Phrases say,
) {
  final card = shownAction(cardOf(own, say), const [], say);
  if (shown == null) return card;
  return ToolActionSummary(
    action: shown.action,
    explanation: '${card.action}\n${card.explanation}',
    scope: card.scope,
    scopeLabel: card.scopeLabel,
    facts: shown.facts,
    isDecidedOnPhone: shown.isDecidedOnPhone,
  );
}

/// What the user reads about a call: what the tool says about itself, with
/// nothing hidden in it, what is dangerous about its command, and why it is
/// asked although it is usually allowed. [devices] are those in the home network
/// that the command reaches.
ToolActionSummary shownAction(
  ToolActionSummary own,
  List<CommandFinding> findings,
  Phrases say, {
  FreshReason? reason,
  Set<String> devices = const {},
}) {
  final scopeLabel = switch (findings) {
    [] => own.scopeLabel,
    [final finding] => finding.kind(say),
    _ => say('commands to which all of this applies: {kinds}', {
      'kinds': say.list([for (final finding in findings) finding.kind(say)]),
    }),
  };
  return ToolActionSummary(
    action: withVisibleControls(own.action, say),
    explanation: withVisibleControls(
      [
        if (findings.isEmpty) own.explanation,
        for (final finding in findings) finding.warning(say, devices: devices),
        ?reason?.text(say),
      ].join(' '),
      say,
    ),
    scope: findings.isEmpty
        ? own.scope
        : ([for (final finding in findings) finding.id]..sort()).join('+'),
    scopeLabel: scopeLabel == null
        ? null
        : withVisibleControls(scopeLabel, say),
    facts: shownFacts(own.facts, say),
    isDecidedOnPhone: own.isDecidedOnPhone,
    grants: findings.isNotEmpty
        ? const {}
        : {
            for (final MapEntry(:key, :value) in own.grants.entries)
              key: withVisibleControls(value, say),
          },
    standsAfterStrangers: findings.isEmpty && own.standsAfterStrangers,
  );
}
