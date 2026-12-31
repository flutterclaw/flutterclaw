import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'message_rows.dart';
import 'turn_errors.dart';

/// How far back the messages of a prompt are looked for.
const int _maxMessages = 2000;

/// Whether [message] only says that the turn was stopped.
bool _isStopMark(MessageRecord message) =>
    message.finish == 'interrupted' && message.text.isEmpty;

/// `result` and `usage` of a prompt that is over, for clients that send one
/// prompt and print the answer. Null when its messages are not found any more.
JsonMap? turnResult(ClawRuntime runtime, Admission admission) {
  final messages = _messagesOf(runtime, admission);
  final session = runtime.sessions.find(admission.sessionId);
  if (messages == null || session == null) return null;
  final failure = messages
      .where((message) => message.displayKind == 'failed_turn')
      .lastOrNull;
  final answers = [
    for (final message in messages)
      if (message.role == 'assistant' &&
          message != failure &&
          !_isStopMark(message))
        message,
  ];
  final usage = answers.fold(
    const LlmUsage(),
    (sum, message) => sum + (message.usage ?? const LlmUsage()),
  );
  final isCompleted = admission.outcome == AdmissionOutcome.completed;
  final model = session.model ?? _agentModel(runtime, session);
  return {
    'result': {
      'session_id': session.id,
      'completed': isCompleted,
      'failed': admission.outcome == AdmissionOutcome.failed,
      'interrupted': admission.outcome == AdmissionOutcome.interrupted,
      'partial': !isCompleted && answers.any((m) => m.text.trim().isNotEmpty),
      'final_response': answers.lastOrNull?.text.trim() ?? '',
      'error': failure?.displayText ?? failure?.text,
      'failure_reason': _reason(failure),
      'api_calls': usage.calls,
      'input_tokens': usage.input,
      'output_tokens': usage.output,
      'cache_read_tokens': usage.cacheRead,
      'cache_write_tokens': usage.cacheWrite,
      'reasoning_tokens': usage.reasoning,
      'total_tokens': usage.total,
      'last_prompt_tokens': answers.lastOrNull?.usage?.contextTokens ?? 0,
      'model': model?.model,
      'provider': model?.provider,
      'messages': [
        for (final message in messages)
          if (message.role != 'user' && message != failure)
            messageRow(message, say: runtime.say),
      ],
    },
    'usage': {
      'input_tokens': usage.input,
      'output_tokens': usage.output,
      'total_tokens': usage.total,
    },
  };
}

ModelRef? _agentModel(ClawRuntime runtime, SessionRecord session) {
  final agent = runtime.agents.find(session.agentId);
  return agent == null ? null : runtime.models.modelOf(agent);
}

String? _reason(MessageRecord? failure) {
  final name = failure?.displayData.str('failure');
  if (name == null) return null;
  final known = LlmFailure.values.where((value) => value.name == name);
  return known.isEmpty
      ? name
      : failureCodeOf(
          LlmException(
            known.first,
            '',
            provider: failure?.displayData.str('provider'),
          ),
        );
}

/// The user message of the prompt and all up to the next one, oldest first.
List<MessageRecord>? _messagesOf(ClawRuntime runtime, Admission admission) {
  var found = <MessageRecord>[];
  int? before;
  while (found.length < _maxMessages) {
    final page = runtime.sessions.messages(
      admission.sessionId,
      MessageQuery(limit: 200, beforeId: before),
    );
    if (page.messages.isEmpty) return null;
    before = page.messages.first.id;
    found = [...page.messages, ...found];
    final start = found.indexWhere(
      (message) => message.submissionId == admission.submissionId,
    );
    if (start >= 0) {
      final next = found.indexWhere(
        (message) => message.submissionId != null,
        start + 1,
      );
      return found.sublist(start, next < 0 ? null : next);
    }
    if (!page.hasMore) return null;
  }
  return null;
}
