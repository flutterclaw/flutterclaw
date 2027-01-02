import 'package:meta/meta.dart';

import 'principal.dart';
import 'prompt.dart';
import 'tool.dart';

enum ApprovalChoice {
  once,
  session,
  always,
  deny;

  static ApprovalChoice? tryParse(String text) {
    for (final choice in values) {
      if (choice.name == text) return choice;
    }
    return null;
  }
}

/// For whom the agent does what it has to ask about.
@immutable
final class PromptOrigin {
  const PromptOrigin({required this.asker, this.reportsTo, this.helpersTask});

  /// Whom the agent works for; for a helper, the one its conversation works for.
  final Principal asker;

  /// Where the answer to the work goes. Null when nothing is sent anywhere.
  final DeliveryTarget? reportsTo;

  /// What a helper does, as its chat is called. Null when no helper asks. The
  /// model wrote it, so it says which work is meant and nothing else.
  final String? helpersTask;
}

/// Something the agent waits for. Every client attached to the session sees it
/// and the first answer wins.
@immutable
sealed class OpenPrompt {
  const OpenPrompt({
    required this.id,
    required this.sessionId,
    required this.agentId,
    required this.generation,
    required this.createdAt,
    this.deadline,
    this.origin,
  });

  final String id;
  final String sessionId;
  final String agentId;
  final int generation;
  final DateTime createdAt;

  /// When the runtime stops waiting: an approval is then denied, a question
  /// left unanswered.
  final DateTime? deadline;
  final PromptOrigin? origin;
}

/// The agent wants to do something the user must allow.
final class ApprovalPrompt extends OpenPrompt {
  const ApprovalPrompt({
    required super.id,
    required super.sessionId,
    required super.agentId,
    required super.generation,
    required super.createdAt,
    required this.toolName,
    required this.action,
    required this.explanation,
    required this.risk,
    required this.choices,
    super.deadline,
    super.origin,
    this.toolCallId,
    this.scopeLabel,
    this.facts = const ActionFacts(),
    this.isOnlyForApp = false,
    this.goesOnInApp = false,
    this.isDecidedOnPhone = false,
    this.typedCode,
  });

  final String toolName;
  final String? toolCallId;

  /// Exactly what will happen: the command, the recipient and text, the URL.
  /// Built by the tool from its arguments, never by the model.
  final String action;

  /// One sentence on why it needs approval.
  final String explanation;
  final ToolRisk risk;

  /// Always holds [ApprovalChoice.once] and [ApprovalChoice.deny].
  final List<ApprovalChoice> choices;

  /// What "session" and "always" would cover, such as "git commands in this
  /// workspace".
  final String? scopeLabel;

  /// Parts of [action] by themselves, for clients that lay them out.
  final ActionFacts facts;

  /// Whether nobody on this phone but the FlutterClaw app can allow it, because
  /// an agent operates apps there with which it could answer for the user.
  /// Everybody who may approve can still refuse.
  final bool isOnlyForApp;

  /// Whether what is allowed appears in the app on this phone, where the user has
  /// to do the rest. So nobody can allow it while the app is not on the screen.
  final bool goesOnInApp;

  /// As in [ToolActionSummary]: only the app on this phone, its notifications and
  /// its bar can allow it. Everybody who may approve can still refuse.
  final bool isDecidedOnPhone;

  /// What somebody has to write in a chat with the permission. An agent operates
  /// the messengers of this phone, and could have left a message there that is
  /// sent later. The code stands only in the question, which no agent sees
  /// before it is over. Null when there is no need for it.
  final String? typedCode;

  /// Whether a button or a word in a messenger is enough. Refusing it always is.
  bool get canBeAllowedInChats =>
      !isOnlyForApp && !goesOnInApp && !isDecidedOnPhone;
}

@immutable
final class ClarifyQuestion {
  const ClarifyQuestion({
    required this.id,
    required this.text,
    this.choices = const [],
    this.allowsSeveral = false,
  });

  final String id;
  final String text;
  final List<String> choices;
  final bool allowsSeveral;
}

/// The agent asks the user something.
final class ClarifyPrompt extends OpenPrompt {
  const ClarifyPrompt({
    required super.id,
    required super.sessionId,
    required super.agentId,
    required super.generation,
    required super.createdAt,
    required this.questions,
    super.deadline,
    super.origin,
  });

  final List<ClarifyQuestion> questions;

  ClarifyPrompt withDeadline(DateTime deadline) => ClarifyPrompt(
    id: id,
    sessionId: sessionId,
    agentId: agentId,
    generation: generation,
    createdAt: createdAt,
    questions: questions,
    deadline: deadline,
    origin: origin,
  );
}

enum PromptSettledBy { answer, timeout, stop, policy }

/// Result of answering an [OpenPrompt].
enum AnswerStatus {
  resolved,

  /// Somebody else, or the deadline, was faster. Not an error.
  alreadyResolved,
}
