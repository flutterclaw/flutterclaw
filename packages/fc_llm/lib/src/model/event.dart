import 'package:meta/meta.dart';

import 'content.dart';
import 'error.dart';
import 'request.dart';
import 'usage.dart';

/// What happens while a model generates.
///
/// Order: one [LlmStarted] per attempt that produced a response, any number of
/// deltas, and one [LlmCompleted]. After the first [TextDelta] the client never
/// retries or changes model on its own, so shown text is never taken back.
@immutable
sealed class LlmEvent {
  const LlmEvent();
}

final class LlmStarted extends LlmEvent {
  const LlmStarted(this.model, {this.responseId});

  /// The model that is answering, which may be a fallback.
  final ModelRef model;
  final String? responseId;
}

final class TextDelta extends LlmEvent {
  const TextDelta(this.text);

  final String text;
}

/// Readable reasoning. Providers that hide it send nothing.
final class ReasoningDelta extends LlmEvent {
  const ReasoningDelta(this.text);

  final String text;
}

/// The model began to write a tool call; its arguments are not known yet.
final class ToolCallStarted extends LlmEvent {
  const ToolCallStarted(this.index, this.name);

  final int index;
  final String name;
}

/// A failed attempt is about to be repeated.
final class LlmRetrying extends LlmEvent {
  const LlmRetrying({
    required this.attempt,
    required this.wait,
    required this.error,
  });

  /// Number of the attempt about to start, counted from 2.
  final int attempt;
  final Duration wait;
  final LlmException error;
}

/// The request moves on to the next model of [LlmRequest.models]. The UI must
/// say so: another model answers, and possibly another account pays.
final class LlmModelChanged extends LlmEvent {
  const LlmModelChanged({
    required this.from,
    required this.to,
    required this.error,
  });

  final ModelRef from;
  final ModelRef to;
  final LlmException error;
}

enum LlmFinish { stop, toolCalls, length, contentFilter }

/// The end of a successful call.
final class LlmCompleted extends LlmEvent {
  const LlmCompleted({
    required this.message,
    required this.finish,
    required this.usage,
    required this.model,
    this.reasoning = '',
    this.fillsWindow = false,
    this.cutCalls = const [],
    this.isLoop = false,
    this.isUnfinished = false,
  });

  /// The complete assistant message, tool calls and [ReplayState] included.
  /// Tools may run only once this event has arrived.
  final LlmMessage message;
  final LlmFinish finish;
  final LlmUsage usage;
  final ModelRef model;

  /// All readable reasoning, for display.
  final String reasoning;

  /// Whether the answer was cut because the context window is full. Asking for
  /// the rest makes sense only after the conversation was shortened.
  final bool fillsWindow;

  /// Names of the tools whose call the output limit cut in half. Such a call
  /// is not in [message], because it can neither run nor stay in the history.
  final List<String> cutCalls;

  /// Whether the model only repeated itself, so that the answer was stopped.
  /// Asking for the rest would bring more of the same.
  final bool isLoop;

  /// Whether the model said itself that these are only remarks about its work,
  /// and then stopped without an answer and without a call.
  final bool isUnfinished;
}
