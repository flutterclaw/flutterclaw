import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'chat_message.dart';
import 'system.dart';

/// A `chat` or `chat.side_result` event: the visible answer of a run.
@immutable
sealed class ChatEvent {
  const ChatEvent(this.scope);

  /// Decodes the payload; null for kinds this client does not know.
  static ChatEvent? tryParse(JsonMap json) {
    final runId = json.text('runId');
    if (runId == null) return null;
    final scope = RunScope.fromJson(runId, json);
    final message = json.object('message');
    switch (json.str('state')) {
      case 'status':
        return ChatStatus(scope, phase: json.text('phase') ?? '');
      case 'delta':
        return ChatDelta(
          scope,
          delta: json.str('deltaText') ?? '',
          replaces: json.flag('replace'),
          fullText: message == null ? null : ChatMessage.fromJson(message).text,
        );
      case 'final' || 'aborted':
        return ChatEnded(
          scope,
          isAborted: json['state'] == 'aborted',
          message: message == null ? null : ChatMessage.fromJson(message),
          stopReason: json.text('stopReason'),
        );
      case 'error':
        return ChatFailed(scope, RunFailure.fromChat(json));
    }
    return switch ((json.text('question'), json.text('text'))) {
      (final question?, final text?) => ChatSideResult(
        scope,
        question: question,
        text: text,
        isError: json.flag('isError'),
      ),
      _ => null,
    };
  }

  final RunScope scope;
}

/// Which run and session an event belongs to.
@immutable
final class RunScope {
  const RunScope({required this.runId, this.sessionKey, this.agentId});

  factory RunScope.fromJson(String runId, JsonMap json) => RunScope(
    runId: runId,
    sessionKey: json.text('sessionKey'),
    agentId: json.text('agentId'),
  );

  final String runId;
  final String? sessionKey;
  final String? agentId;
}

/// The run reached another stage before writing, such as `preparing_context`.
final class ChatStatus extends ChatEvent {
  const ChatStatus(super.scope, {required this.phase});

  final String phase;
}

/// More text.
final class ChatDelta extends ChatEvent {
  const ChatDelta(
    super.scope, {
    required this.delta,
    this.replaces = false,
    this.fullText,
  });

  final String delta;

  /// Whether the text starts over with [delta].
  final bool replaces;

  /// All text so far, which the gateway sends now and then.
  final String? fullText;
}

/// The whole answer to a question on the side, such as `/btw`. The end of the
/// run follows and does not repeat it.
final class ChatSideResult extends ChatEvent {
  const ChatSideResult(
    super.scope, {
    required this.question,
    required this.text,
    this.isError = false,
  });

  final String question;
  final String text;

  /// Whether [text] says why there is no answer.
  final bool isError;
}

/// The run is over.
final class ChatEnded extends ChatEvent {
  const ChatEnded(
    super.scope, {
    required this.isAborted,
    this.message,
    this.stopReason,
  });

  final bool isAborted;

  /// The complete answer; for an aborted run what there was of it. Null if the
  /// run ended without words.
  final ChatMessage? message;
  final String? stopReason;
}

/// The run ended with an error.
final class ChatFailed extends ChatEvent {
  const ChatFailed(super.scope, this.failure);

  final RunFailure failure;
}

/// Why a run failed.
@immutable
final class RunFailure {
  const RunFailure({
    required this.message,
    this.kind,
    this.provider,
    this.model,
    this.reason,
    this.httpStatus,
  });

  factory RunFailure.fromChat(JsonMap json) {
    final detail = json.object('errorDetail') ?? const {};
    return RunFailure(
      message: json.text('errorMessage') ?? 'The run failed',
      kind: json.text('errorKind'),
      provider: detail.text('provider'),
      model: detail.text('model'),
      reason: detail.text('failoverReason'),
      httpStatus: detail.integer('httpStatus'),
    );
  }

  /// Reads what the transcript keeps about a run without an answer.
  static RunFailure? tryParseNotice(JsonMap? json) {
    final summary = json?.str('summary')?.trim() ?? '';
    if (json == null || summary.isEmpty) return null;
    final cause = json.object('cause') ?? const {};
    return RunFailure(
      message: summary,
      provider: cause.text('provider'),
      model: cause.text('model'),
      reason: cause.text('failoverReason'),
      httpStatus: cause.integer('httpStatus'),
    );
  }

  /// English text for the user, written by the gateway.
  final String message;
  final String? kind;
  final String? provider;
  final String? model;

  /// Such as `server_error`, `rate_limit` or `auth`.
  final String? reason;
  final int? httpStatus;
}

/// An `agent` event: what happens inside a run.
@immutable
sealed class AgentEvent {
  const AgentEvent(this.scope);

  /// Decodes the payload; null for streams this client has no use for.
  static AgentEvent? tryParse(JsonMap json) {
    final runId = json.text('runId');
    if (runId == null) return null;
    final scope = RunScope.fromJson(runId, json);
    final data = json.object('data') ?? const {};
    switch (json.str('stream')) {
      case 'thinking':
        if (data.text('phase') == 'persisted') return null;
        return AgentThinking(
          scope,
          itemId: data.text('itemId') ?? runId,
          delta: data.str('delta') ?? '',
          fullText: data.str('text'),
        );
      case 'tool':
        final callId = data.text('toolCallId');
        // Some automations work out of sight.
        if (callId == null || data['display'] == false) return null;
        return AgentTool.fromJson(scope, callId, data);
      case 'run_status':
        return AgentStatus(
          scope,
          phase: data.text('phase') ?? '',
          message: data.text('message'),
          retryAt: readMs(data, 'retryAt'),
        );
      case 'lifecycle':
        return AgentLifecycle(
          scope,
          phase: data.text('phase') ?? '',
          approvalId: data.text('approvalId'),
          model: data.text('model'),
          provider: data.text('provider'),
        );
      default:
        return null;
    }
  }

  final RunScope scope;
}

/// More of the model's reasoning. `chat` events never carry it.
final class AgentThinking extends AgentEvent {
  const AgentThinking(
    super.scope, {
    required this.itemId,
    required this.delta,
    this.fullText,
  });

  /// Distinguishes several stretches of reasoning in one run.
  final String itemId;
  final String delta;
  final String? fullText;
}

enum ToolPhase { started, updated, finished }

/// A tool call started, produced output or ended.
final class AgentTool extends AgentEvent {
  const AgentTool(
    super.scope, {
    required this.callId,
    required this.phase,
    this.name = '',
    this.arguments,
    this.output,
    this.isError = false,
  });

  factory AgentTool.fromJson(RunScope scope, String callId, JsonMap data) {
    final phase = switch (data.str('phase')) {
      'start' => ToolPhase.started,
      'result' || 'end' || 'error' => ToolPhase.finished,
      _ => ToolPhase.updated,
    };
    return AgentTool(
      scope,
      callId: callId,
      phase: phase,
      name: data.text('name') ?? '',
      arguments: data.object('args'),
      output: _textOf(data['result'] ?? data['partialResult']),
      isError: data.flag('isError') || data.str('phase') == 'error',
    );
  }

  final String callId;
  final ToolPhase phase;
  final String name;

  /// Sent with [ToolPhase.started].
  final JsonMap? arguments;

  /// The whole output so far, not only the new part.
  final String? output;
  final bool isError;

  static String? _textOf(Object? result) {
    if (result is String) return result;
    final content = asJsonMap(result)?['content'];
    if (content is String) return content;
    if (content is! List) return null;
    return [for (final block in content) ?asJsonMap(block)?.str('text')]
        .join('\n');
  }
}

/// The run reached another stage, or waits to try the provider again.
final class AgentStatus extends AgentEvent {
  const AgentStatus(
    super.scope, {
    required this.phase,
    this.message,
    this.retryAt,
  });

  final String phase;
  final String? message;
  final DateTime? retryAt;
}

/// The run as a whole: `start`, `model`, `waiting-approval`,
/// `approval-resolved`, `finishing`, `end`, `error`.
final class AgentLifecycle extends AgentEvent {
  const AgentLifecycle(
    super.scope, {
    required this.phase,
    this.approvalId,
    this.model,
    this.provider,
  });

  final String phase;
  final String? approvalId;
  final String? model;
  final String? provider;

  bool get isWaitingForApproval => phase == 'waiting-approval';

  bool get isApprovalResolved => phase == 'approval-resolved';
}
