part of 'event.dart';

/// The agent asks for permission.
final class ApprovalRequestEvent extends HermesEvent {
  const ApprovalRequestEvent(this.prompt);

  final ApprovalPrompt prompt;
}

/// The agent asks a question.
final class ClarifyRequestEvent extends HermesEvent {
  const ClarifyRequestEvent(this.prompt);

  final ClarifyPrompt prompt;
}

/// An approval or a question was answered, by anyone, or expired.
final class PromptSettledEvent extends HermesEvent {
  PromptSettledEvent._(JsonMap json)
    : promptId = json.requireStr('prompt_id'),
      reason = json.text('reason'),
      choice = ApprovalChoice.parse(json.str('choice')),
      answeredBy = json.text('answered_by');

  final String promptId;

  /// `resolved`, `timeout` or `interrupted`. Like the rest, only the gateway of
  /// this app says it.
  final String? reason;
  final ApprovalChoice? choice;

  /// The name of the client that answered.
  final String? answeredBy;
}

/// Approvals were withdrawn because their turn ended.
final class ApprovalCancelledEvent extends HermesEvent {
  const ApprovalCancelledEvent({required this.promptIds, required this.reason});

  final List<String> promptIds;
  final String reason;
}

/// A request on the socket no longer needs an answer. The connection has
/// already withdrawn it; the event is for information.
final class RequestCancelEvent extends HermesEvent {
  const RequestCancelEvent({
    required this.requestId,
    required this.method,
    required this.reason,
  });

  final String requestId;
  final String method;

  /// `resolved` if another client answered.
  final String reason;
}

/// A connector, plugin or skill the agent wants the user to set up.
final class ConnectionTarget {
  const ConnectionTarget({
    required this.name,
    required this.kind,
    required this.action,
    required this.state,
    this.label,
    this.description,
    this.instructions,
    this.connectUrl,
    this.raw = const {},
  });

  factory ConnectionTarget._(JsonMap json) => ConnectionTarget(
    name: json.str('name') ?? '',
    kind: json.str('kind') ?? '',
    action: json.str('action') ?? '',
    state: json.str('state') ?? '',
    label: json.text('display'),
    description: json.text('description'),
    instructions: json.text('instructions'),
    connectUrl: json.text('connect_url'),
    raw: json,
  );

  final String name;

  /// `connector`, `mcp`, `plugin` or `skill`.
  final String kind;

  /// `authorize`, `install`, `enable`, …
  final String action;

  /// `pending`, `initiated`, `connected`, `failed`, …
  final String state;
  final String? label;
  final String? description;
  final String? instructions;
  final String? connectUrl;
  final JsonMap raw;
}

/// The agent waits for the user to connect something.
final class ConnectionRequestEvent extends HermesEvent {
  ConnectionRequestEvent._(JsonMap json)
    : operationId = json.requireStr('op_id'),
      sequence = json.integer('seq') ?? 0,
      deadline = json.epoch('deadline_at'),
      targets = [
        for (final item in json.objects('targets')) ConnectionTarget._(item),
      ];

  final String operationId;
  final int sequence;
  final DateTime? deadline;
  final List<ConnectionTarget> targets;
}

/// Progress of a [ConnectionRequestEvent].
final class ConnectionUpdateEvent extends HermesEvent {
  ConnectionUpdateEvent._(JsonMap json)
    : operationId = json.requireStr('op_id'),
      sequence = json.integer('seq') ?? 0,
      isSettled = json.flag('settled'),
      targets = [
        for (final item in json.objects('targets')) ConnectionTarget._(item),
      ];

  final String operationId;

  /// Drop an update whose sequence is not higher than the last one.
  final int sequence;
  final bool isSettled;
  final List<ConnectionTarget> targets;
}

/// The user must confirm something in a browser before work continues.
final class VerificationEvent extends HermesEvent {
  VerificationEvent._stepUp(JsonMap json)
    : url = json.requireStr('verification_url'),
      code = json.text('user_code'),
      message = null,
      expiresIn = null;

  VerificationEvent._freeTier(JsonMap json)
    : url = json.requireStr('url'),
      code = null,
      message = json.text('message'),
      expiresIn = json.seconds('expires_in');

  final String url;

  /// To type on the page, if it asks for one.
  final String? code;
  final String? message;
  final Duration? expiresIn;
}
