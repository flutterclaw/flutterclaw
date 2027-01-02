import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

/// How a turn ended.
enum TurnOutcome {
  completed,
  failed,

  /// It was stopped, or the app closed in the middle of it.
  interrupted,

  /// It was removed from the queue before it began.
  cancelled,
}

/// What a turn came to, from its last event or, for a turn that ended while
/// nobody was looking, from the stored conversation.
@immutable
final class TurnResult {
  const TurnResult({
    required this.outcome,
    this.text = '',
    this.reasoning = '',
    this.media = const [],
    this.usage = LlmUsage.zero,
    this.model,
    this.failure,
    this.isTruncated = false,
  });

  factory TurnResult.of(ClawRuntime runtime, TurnCompleted event) {
    final reply = event.replyMessageId;
    return TurnResult(
      outcome: switch (event.status) {
        TurnStatus.complete => TurnOutcome.completed,
        TurnStatus.error => TurnOutcome.failed,
        TurnStatus.interrupted => TurnOutcome.interrupted,
      },
      text: event.text.trim(),
      reasoning: event.reasoning,
      media: event.media,
      usage: event.usage,
      model: event.model,
      failure: event.failure?.failure.name,
      isTruncated:
          reply != null &&
          runtime.sessions.message(event.sessionId, reply)?.finish ==
              LlmFinish.length.name,
    );
  }

  /// Reads the end of [admission], which must be terminal, from its messages.
  factory TurnResult.stored(ClawRuntime runtime, Admission admission) {
    final outcome = switch (admission.outcome) {
      AdmissionOutcome.completed || null => TurnOutcome.completed,
      AdmissionOutcome.failed => TurnOutcome.failed,
      AdmissionOutcome.interrupted => TurnOutcome.interrupted,
      AdmissionOutcome.cancelled => TurnOutcome.cancelled,
    };
    var text = '';
    var reasoning = '';
    var usage = LlmUsage.zero;
    String? failure;
    var isTruncated = false;
    final messages = turnMessages(runtime, admission);
    for (final message in messages) {
      if (message.role != 'assistant') continue;
      usage += message.usage ?? LlmUsage.zero;
      if (message.displayKind == 'failed_turn') {
        failure = message.displayData.str('failure');
      } else if (message.displayKind != 'hidden') {
        text = message.text.trim();
        reasoning = message.reasoning ?? '';
        isTruncated = message.finish == LlmFinish.length.name;
      }
    }
    return TurnResult(
      outcome: outcome,
      text: text,
      reasoning: reasoning,
      media: outcome == TurnOutcome.completed
          ? filesForUser(messages)
          : const [],
      usage: usage,
      failure: failure,
      isTruncated: isTruncated,
    );
  }

  final TurnOutcome outcome;

  /// The last segment of the reply, without the spaces and empty lines that
  /// models put around it.
  final String text;
  final String reasoning;

  /// The files that go with the reply.
  final List<MediaPart> media;
  final LlmUsage usage;
  final ModelRef? model;

  /// Name of the model failure that ended the turn.
  final String? failure;

  /// The model stopped because it reached its length limit.
  final bool isTruncated;

  bool get isOk => outcome == TurnOutcome.completed;
}

/// The messages a turn added after the one that asked for it.
List<MessageRecord> turnMessages(ClawRuntime runtime, Admission admission) {
  final messages = runtime.sessions
      .messages(admission.sessionId, const MessageQuery(limit: 500))
      .messages;
  final start = messages.lastIndexWhere(
    (message) => message.submissionId == admission.submissionId,
  );
  if (start < 0) return const [];
  return messages
      .skip(start + 1)
      .takeWhile(
        (message) => message.role != 'user' || message.submissionId == null,
      )
      .toList();
}
