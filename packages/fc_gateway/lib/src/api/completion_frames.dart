import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import 'turn_frames.dart';
import 'turn_result.dart';

/// The bodies of `/v1/chat/completions`, whole and streamed.
final class CompletionFrames {
  const CompletionFrames({
    required this.id,
    required this.model,
    required this.created,
  });

  static const String done = 'data: [DONE]\n\n';

  /// Tools have no picture of their own here; Hermes sends one with each.
  static const String _toolMark = '\u{2699}\u{FE0F}';

  final String id;
  final ModelLabel model;

  /// Unix seconds.
  final int created;

  String role() => _chunk({'role': 'assistant'});

  String content(String text) => _chunk({'content': text});

  String reasoning(String text) => _chunk({'reasoning_content': text});

  String toolStarted(String tool, String callId, String label) =>
      _custom('hermes.tool.progress', {
        'tool': tool,
        'emoji': _toolMark,
        'label': label,
        'toolCallId': callId,
        'status': 'running',
      });

  String toolCompleted(String tool, String callId) => _custom(
    'hermes.tool.progress',
    {'tool': tool, 'toolCallId': callId, 'status': 'completed'},
  );

  String status(String kind, String text) =>
      _custom('hermes.status', {'kind': kind, 'text': text});

  String approval(JsonMap request) => _custom('approval.request', request);

  /// The last chunk, with the usage and, when the answer is not whole, why.
  String finish(TurnResult result) => encodeSse(
    jsonEncode({
      ..._head('chat.completion.chunk', result),
      'choices': [
        {
          'index': 0,
          'delta': const <String, Object?>{},
          'finish_reason': finishReason(result),
        },
      ],
      'usage': completionUsage(result.usage),
      if (!result.isOk) ...{
        'error': {'message': turnErrorText(result), 'type': 'server_error'},
        'hermes': _hermes(result),
      },
    }),
  );

  /// The answer to a request without `stream`.
  JsonMap completion(TurnResult result, {required String text}) => {
    ..._head('chat.completion', result),
    'choices': [
      {
        'index': 0,
        'message': {
          'role': 'assistant',
          'content': text,
          if (result.reasoning.isNotEmpty)
            'reasoning_content': result.reasoning,
        },
        'finish_reason': finishReason(result),
      },
    ],
    'usage': completionUsage(result.usage),
    if (!result.isOk) 'hermes': _hermes(result),
  };

  /// A turn that failed without a word is an error, not an empty answer.
  static JsonMap failure(TurnResult result) => {
    'error': {
      'message': turnErrorText(result),
      'type': 'server_error',
      'param': null,
      'code': 'agent_incomplete',
      'hermes': _flags(result),
    },
  };

  /// The headers that say an answer is not whole.
  static Map<String, String> incompleteHeaders(TurnResult result) => result.isOk
      ? const {}
      : {
          'x-hermes-completed': 'false',
          'x-hermes-partial': '${result.text.isNotEmpty}',
          if (result.text.isNotEmpty) 'x-hermes-error': turnErrorText(result),
        };

  static String finishReason(TurnResult result) => result.isTruncated
      ? 'length'
      : result.isOk
      ? 'stop'
      : 'error';

  static JsonMap completionUsage(LlmUsage usage) => {
    'prompt_tokens': usage.contextTokens,
    'completion_tokens': usage.output,
    'total_tokens': usage.total,
  };

  static JsonMap _flags(TurnResult result) => {
    'completed': false,
    'partial': result.text.isNotEmpty,
    'failed': result.outcome == TurnOutcome.failed,
  };

  static JsonMap _hermes(TurnResult result) => {
    ..._flags(result),
    'error': turnErrorText(result),
    'error_code': 'agent_incomplete',
  };

  JsonMap _head(String object, [TurnResult? result]) => {
    'id': id,
    'object': object,
    'created': created,
    'model': result == null ? model.planned : model.after(result),
  };

  String _chunk(JsonMap delta) => encodeSse(
    jsonEncode({
      ..._head('chat.completion.chunk'),
      'choices': [
        {'index': 0, 'delta': delta, 'finish_reason': null},
      ],
    }),
  );

  static String _custom(String event, JsonMap data) =>
      encodeSse(jsonEncode(data), event: event);
}
