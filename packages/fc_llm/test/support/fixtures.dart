import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/wire/aws_event_stream.dart';

/// Joins JSON events to a `text/event-stream` body.
String sse(List<Object> events, {String newline = '\n', bool done = false}) => [
  for (final event in events)
    if (event case {'type': final String type} when !done)
      'event: $type${newline}data: ${jsonEncode(event)}$newline$newline'
    else
      'data: ${jsonEncode(event)}$newline$newline',
  if (done) 'data: [DONE]$newline$newline',
].join();

/// Every fixture says this: German and Japanese letters and an emoji make sure
/// that characters cut in half survive.
const String answerText = 'Grüße, 世界 🌍!';
const String thoughtText = 'Let me lööк.';
const JsonMap toolArguments = {'path': 'ä/b.txt', 'limit': 3};

JsonMap chatChunk(JsonMap delta, {String? finish}) => {
  'id': 'gen-1',
  'object': 'chat.completion.chunk',
  'choices': [
    {'index': 0, 'delta': delta, 'finish_reason': finish},
  ],
};

/// Text, thoughts and a tool call with usage, on every wire.
final List<Object> chatEvents = [
  chatChunk({'role': 'assistant', 'content': ''}),
  chatChunk({
    'reasoning': 'Let me ',
    'reasoning_details': [
      {
        'type': 'reasoning.text',
        'index': 0,
        'text': 'Let me ',
        'signature': null,
      },
    ],
  }),
  chatChunk({
    'reasoning': 'lööк.',
    'reasoning_details': [
      {
        'type': 'reasoning.text',
        'index': 0,
        'text': 'lööк.',
        'signature': 'sig-1',
      },
    ],
  }),
  chatChunk({'content': 'Grüße, '}),
  chatChunk({'content': '世界 🌍!'}),
  chatChunk({
    'tool_calls': [
      {
        'index': 0,
        'id': 'call_a',
        'type': 'function',
        'function': {'name': 'read_file', 'arguments': ''},
      },
    ],
  }),
  chatChunk({
    'tool_calls': [
      {
        'index': 0,
        'function': {'arguments': '{"path":"ä/b.txt",'},
      },
    ],
  }),
  chatChunk({
    'tool_calls': [
      {
        'index': 0,
        'function': {'arguments': '"limit":3}'},
      },
    ],
  }),
  chatChunk({}, finish: 'tool_calls'),
  {
    'id': 'gen-1',
    'choices': <Object>[],
    'usage': {
      'prompt_tokens': 1000,
      'completion_tokens': 50,
      'prompt_tokens_details': {
        'cached_tokens': 700,
        'cache_write_tokens': 100,
      },
      'completion_tokens_details': {'reasoning_tokens': 20},
    },
  },
];

const List<Object> anthropicEvents = [
  {
    'type': 'message_start',
    'message': {
      'id': 'gen-1',
      'usage': {
        'input_tokens': 200,
        'cache_read_input_tokens': 700,
        'cache_creation_input_tokens': 100,
        'output_tokens': 1,
      },
    },
  },
  {
    'type': 'content_block_start',
    'index': 0,
    'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''},
  },
  {'type': 'ping'},
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'thinking_delta', 'thinking': 'Let me '},
  },
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'thinking_delta', 'thinking': 'lööк.'},
  },
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'signature_delta', 'signature': 'sig-1'},
  },
  {'type': 'content_block_stop', 'index': 0},
  {
    'type': 'content_block_start',
    'index': 1,
    'content_block': {'type': 'text', 'text': ''},
  },
  {
    'type': 'content_block_delta',
    'index': 1,
    'delta': {'type': 'text_delta', 'text': 'Grüße, '},
  },
  {
    'type': 'content_block_delta',
    'index': 1,
    'delta': {'type': 'text_delta', 'text': '世界 🌍!'},
  },
  {'type': 'content_block_stop', 'index': 1},
  {
    'type': 'content_block_start',
    'index': 2,
    'content_block': {
      'type': 'tool_use',
      'id': 'call_a',
      'name': 'read_file',
      'input': <String, Object?>{},
    },
  },
  {
    'type': 'content_block_delta',
    'index': 2,
    'delta': {'type': 'input_json_delta', 'partial_json': '{"path":"ä/b.txt",'},
  },
  {
    'type': 'content_block_delta',
    'index': 2,
    'delta': {'type': 'input_json_delta', 'partial_json': '"limit":3}'},
  },
  {'type': 'content_block_stop', 'index': 2},
  {
    'type': 'message_delta',
    'delta': {'stop_reason': 'tool_use'},
    'usage': {
      'output_tokens': 50,
      'output_tokens_details': {'thinking_tokens': 20},
    },
  },
  {'type': 'message_stop'},
];

const JsonMap _reasoningItem = {
  'type': 'reasoning',
  'id': 'rs_1',
  'summary': [
    {'type': 'summary_text', 'text': 'Let me lööк.'},
  ],
  'encrypted_content': 'sig-1',
};
const JsonMap _messageItem = {
  'type': 'message',
  'id': 'msg_1',
  'role': 'assistant',
  'phase': 'commentary',
  'content': [
    {'type': 'output_text', 'text': answerText},
  ],
};
const JsonMap _callItem = {
  'type': 'function_call',
  'id': 'fc_1',
  'call_id': 'call_a',
  'name': 'read_file',
  'arguments': '{"path":"ä/b.txt","limit":3}',
};

const List<Object> responsesEvents = [
  {
    'type': 'response.created',
    'response': {'id': 'gen-1'},
  },
  {
    'type': 'response.output_item.added',
    'output_index': 0,
    'item': {'type': 'reasoning', 'id': 'rs_1'},
  },
  {
    'type': 'response.reasoning_summary_part.added',
    'output_index': 0,
    'summary_index': 0,
  },
  {
    'type': 'response.reasoning_summary_text.delta',
    'output_index': 0,
    'delta': 'Let me ',
  },
  {
    'type': 'response.reasoning_summary_text.delta',
    'output_index': 0,
    'delta': 'lööк.',
  },
  {
    'type': 'response.output_item.done',
    'output_index': 0,
    'item': _reasoningItem,
  },
  {
    'type': 'response.output_item.added',
    'output_index': 1,
    'item': {'type': 'message', 'id': 'msg_1', 'content': <Object>[]},
  },
  {'type': 'response.output_text.delta', 'output_index': 1, 'delta': 'Grüße, '},
  {'type': 'response.output_text.delta', 'output_index': 1, 'delta': '世界 🌍!'},
  {
    'type': 'response.output_item.done',
    'output_index': 1,
    'item': _messageItem,
  },
  {
    'type': 'response.output_item.added',
    'output_index': 2,
    'item': {
      'type': 'function_call',
      'id': 'fc_1',
      'call_id': 'call_a',
      'name': 'read_file',
      'arguments': '',
    },
  },
  {
    'type': 'response.function_call_arguments.delta',
    'output_index': 2,
    'delta': '{"path":"ä/b.txt",',
  },
  {
    'type': 'response.function_call_arguments.delta',
    'output_index': 2,
    'delta': '"limit":3}',
  },
  {'type': 'response.output_item.done', 'output_index': 2, 'item': _callItem},
  {
    'type': 'response.completed',
    'response': {
      'id': 'gen-1',
      'output': [_reasoningItem, _messageItem, _callItem],
      'usage': {
        'input_tokens': 1000,
        'input_tokens_details': {
          'cached_tokens': 700,
          'cache_write_tokens': 100,
        },
        'output_tokens': 50,
        'output_tokens_details': {'reasoning_tokens': 20},
      },
    },
  },
];

JsonMap geminiChunk(List<JsonMap> parts, {String? finish}) => {
  'responseId': 'gen-1',
  'candidates': [
    {
      'content': {'role': 'model', 'parts': parts},
      'finishReason': ?finish,
    },
  ],
};

final List<Object> geminiEvents = [
  geminiChunk([
    {'text': 'Let me ', 'thought': true},
  ]),
  geminiChunk([
    {'text': 'lööк.', 'thought': true},
  ]),
  geminiChunk([
    {'text': 'Grüße, '},
  ]),
  geminiChunk([
    {'text': '世界 🌍!'},
  ]),
  geminiChunk([
    {
      'functionCall': {
        'id': 'call_a',
        'name': 'read_file',
        'args': toolArguments,
      },
      'thoughtSignature': 'sig-1',
    },
  ]),
  {
    ...geminiChunk([], finish: 'STOP'),
    'usageMetadata': {
      'promptTokenCount': 1000,
      'cachedContentTokenCount': 700,
      'candidatesTokenCount': 30,
      'thoughtsTokenCount': 20,
    },
  },
];

const List<(String, JsonMap)> bedrockEvents = [
  ('messageStart', {'role': 'assistant'}),
  (
    'contentBlockDelta',
    {
      'contentBlockIndex': 0,
      'delta': {
        'reasoningContent': {'text': 'Let me '},
      },
    },
  ),
  (
    'contentBlockDelta',
    {
      'contentBlockIndex': 0,
      'delta': {
        'reasoningContent': {'text': 'lööк.'},
      },
    },
  ),
  (
    'contentBlockDelta',
    {
      'contentBlockIndex': 0,
      'delta': {
        'reasoningContent': {'signature': 'sig-1'},
      },
    },
  ),
  ('contentBlockStop', {'contentBlockIndex': 0}),
  (
    'contentBlockDelta',
    {
      'contentBlockIndex': 1,
      'delta': {'text': 'Grüße, '},
    },
  ),
  (
    'contentBlockDelta',
    {
      'contentBlockIndex': 1,
      'delta': {'text': '世界 🌍!'},
    },
  ),
  ('contentBlockStop', {'contentBlockIndex': 1}),
  (
    'contentBlockStart',
    {
      'contentBlockIndex': 2,
      'start': {
        'toolUse': {'toolUseId': 'call_a', 'name': 'read_file'},
      },
    },
  ),
  (
    'contentBlockDelta',
    {
      'contentBlockIndex': 2,
      'delta': {
        'toolUse': {'input': '{"path":"ä/b.txt",'},
      },
    },
  ),
  (
    'contentBlockDelta',
    {
      'contentBlockIndex': 2,
      'delta': {
        'toolUse': {'input': '"limit":3}'},
      },
    },
  ),
  ('contentBlockStop', {'contentBlockIndex': 2}),
  ('messageStop', {'stopReason': 'tool_use'}),
  (
    'metadata',
    {
      'usage': {
        'inputTokens': 200,
        'outputTokens': 50,
        'cacheReadInputTokens': 700,
        'cacheWriteInputTokens': 100,
      },
    },
  ),
];

Uint8List awsFrames(List<(String, JsonMap)> events, {String? exception}) {
  final bytes = BytesBuilder();
  for (final (name, json) in events) {
    bytes.add(
      encodeAwsFrame({
        ':message-type': name == exception ? 'exception' : 'event',
        name == exception ? ':exception-type' : ':event-type': name,
      }, utf8.encode(jsonEncode(json))),
    );
  }
  return bytes.takeBytes();
}

/// The whole body of a complete answer in [wire].
List<int> answerBody(WireFormat wire) => switch (wire) {
  WireFormat.openAiChat => utf8.encode(sse(chatEvents, done: true)),
  WireFormat.anthropicMessages => utf8.encode(sse(anthropicEvents)),
  WireFormat.openAiResponses => utf8.encode(sse(responsesEvents)),
  WireFormat.gemini => utf8.encode(sse(geminiEvents, newline: '\r\n')),
  WireFormat.bedrock => awsFrames(bedrockEvents),
  WireFormat.phone => throw ArgumentError('The phone has no wire'),
};

/// The formats of requests that travel to a server.
final List<WireFormat> sentFormats = [
  for (final wire in WireFormat.values)
    if (wire != WireFormat.phone) wire,
];

String contentTypeOf(WireFormat wire) => wire == WireFormat.bedrock
    ? 'application/vnd.amazon.eventstream'
    : 'text/event-stream';

/// A short chat-completions answer.
String chatAnswer(String text, {String finish = 'stop'}) => sse([
  chatChunk({'content': text}),
  chatChunk({}, finish: finish),
], done: true);
