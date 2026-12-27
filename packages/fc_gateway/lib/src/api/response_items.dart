import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'path_scrubber.dart';
import 'turn_frames.dart';
import 'turn_result.dart';

/// The parts of a response of `/v1/responses`.

JsonMap functionCall({
  required String name,
  required String arguments,
  required String callId,
}) => {
  'type': 'function_call',
  'name': name,
  'arguments': arguments,
  'call_id': callId,
};

JsonMap messageItem(String text) => {
  'type': 'message',
  'role': 'assistant',
  'content': [
    {'type': 'output_text', 'text': text},
  ],
};

/// The calls of a turn and their results, from its stored messages.
List<JsonMap> toolItems(List<MessageRecord> messages, PathScrubber scrub) => [
  for (final message in messages) ...[
    for (final call in message.toolCalls)
      functionCall(
        name: call.name,
        arguments: scrub.text(call.argumentsJson),
        callId: call.id,
      ),
    if (message.role == 'tool')
      {
        'type': 'function_call_output',
        'call_id': message.toolCallId,
        'output': scrub.text(message.text),
      },
  ],
];

/// The envelope of a response.
JsonMap responseBody({
  required String id,
  required String status,
  required int createdAt,
  required String model,
  required List<JsonMap> output,
  TurnResult? result,
}) => {
  'id': id,
  'object': 'response',
  'status': status,
  'created_at': createdAt,
  'model': model,
  'output': output,
  if (result != null) 'usage': _usage(result),
  if (result != null && result.outcome == TurnOutcome.failed)
    'error': {'code': 'agent_error', 'message': turnErrorText(result)},
};

/// The status of a response for how its turn ended.
String responseStatus(TurnResult result) => switch (result.outcome) {
  TurnOutcome.completed => result.isTruncated ? 'incomplete' : 'completed',
  TurnOutcome.failed => 'failed',
  TurnOutcome.interrupted || TurnOutcome.cancelled => 'cancelled',
};

JsonMap _usage(TurnResult result) => {
  'input_tokens': result.usage.contextTokens,
  'output_tokens': result.usage.output,
  'total_tokens': result.usage.total,
};
