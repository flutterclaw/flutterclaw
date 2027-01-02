import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';
import '../support/playback.dart';

/// Rules of single providers that a request or an answer runs into rarely.
void main() {
  Future<Outcome> events(WireFormat wire, List<Object> events) =>
      play(wire, [utf8.encode(sse(events))]);

  group('chat completions', () {
    JsonMap call(String path, {String? id}) => {
      'id': ?id,
      'function': {'name': 'read_file', 'arguments': '{"path":"$path"}'},
    };

    test('whole calls without ids or places stay apart', () async {
      final outcome = await events(WireFormat.openAiChat, [
        chatChunk({
          'tool_calls': [call('1'), call('2')],
        }),
        chatChunk({
          'tool_calls': [call('3')],
        }, finish: 'tool_calls'),
      ]);
      expect(outcome.completed.message.toolCalls.map((c) => c.argumentsJson), [
        '{"path":"1"}',
        '{"path":"2"}',
        '{"path":"3"}',
      ]);
    });

    test('a name repeated in every fragment does not split a call', () async {
      JsonMap piece(String arguments) => chatChunk({
        'tool_calls': [
          {
            'index': 0,
            'function': {'name': 'read_file', 'arguments': arguments},
          },
        ],
      });
      final outcome = await events(WireFormat.openAiChat, [
        piece('{"path":'),
        piece('"a"}'),
        piece(''),
        chatChunk({}, finish: 'tool_calls'),
      ]);
      expect(
        outcome.completed.message.toolCalls.single.argumentsJson,
        '{"path":"a"}',
      );
    });

    test('DeepSeek wants reasoning with every answer while it has '
        'tools', () async {
      Future<List<Object?>> reasoning(List<ToolSpec> tools) async {
        final json = await body(
          callTo(
            'deepseek',
            'deepseek-flash',
            ask(
              const [ModelRef('deepseek', 'deepseek-flash')],
              tools: tools,
              messages: [
                LlmMessage.user('Hi'),
                LlmMessage.assistant('Hello, says another model.'),
                LlmMessage.user('And now?'),
              ],
            ),
          ),
        );
        return [
          for (final message in json.objects('messages'))
            if (message['role'] == 'assistant') message['reasoning_content'],
        ];
      }

      expect(await reasoning(const [readFile]), [' ']);
      expect(await reasoning(const []), [null]);
    });
  });

  group('Claude', () {
    List<Object> cut(List<Object> body) => [
      anthropicEvents.first,
      ...body,
      const {
        'type': 'message_delta',
        'delta': {'stop_reason': 'model_context_window_exceeded'},
      },
      const {'type': 'message_stop'},
    ];

    test('an answer that fills the window is cut, not lost', () async {
      final outcome = await events(
        WireFormat.anthropicMessages,
        cut(anthropicEvents.sublist(7, 11)),
      );
      expect(outcome.errors, isEmpty);
      expect(outcome.completed.finish, LlmFinish.length);
      expect(outcome.completed.fillsWindow, isTrue);
      expect(outcome.completed.message.text, answerText);
    });

    test('other servers of this wire say that they broke off', () async {
      for (final reason in ['network_error', 'insufficient_system_resource']) {
        final outcome = await events(WireFormat.anthropicMessages, [
          anthropicEvents.first,
          ...anthropicEvents.sublist(7, 11),
          {
            'type': 'message_delta',
            'delta': {'stop_reason': reason},
          },
          const {'type': 'message_stop'},
        ]);
        expect(outcome.error.failure, LlmFailure.serverError, reason: reason);
      }
    });

    test('a window without room for an answer is an overflow', () async {
      final outcome = await events(WireFormat.anthropicMessages, cut(const []));
      expect(outcome.error.failure, LlmFailure.contextOverflow);
    });

    for (final (id, model, format, block) in [
      (
        'anthropic',
        'claude-haiku-4-5',
        'anthropic_messages',
        {'type': 'thinking', 'thinking': 'hm', 'signature': 'sig'},
      ),
      (
        'bedrock',
        'us.anthropic.claude-haiku-4-5-20251001-v1:0',
        'bedrock_converse',
        {
          'reasoningText': {'text': 'hm', 'signature': 'sig'},
        },
      ),
    ]) {
      test('$id: thinking with a budget cannot start between a call and '
          'its result', () async {
        Future<bool> thinks(List<LlmMessage> messages) async {
          final json = await body(
            callTo(
              id,
              model,
              ask(
                [ModelRef(id, model)],
                messages: messages,
                effort: ReasoningEffort.high,
              ),
            ),
          );
          return (json.object('additionalModelRequestFields') ?? json)
              .containsKey('thinking');
        }

        final host = callTo(id, model, ask([ModelRef(id, model)])).provider;
        final own = ReplayState(
          format: format,
          host: host.host,
          model: model,
          items: [
            {'state': block},
            const {'part': 0},
            const {'part': 1},
          ],
        );
        // The call was made by another model, or without thinking.
        final foreign = conversation();
        expect(await thinks(foreign.take(3).toList()), isFalse);
        expect(await thinks(foreign.take(1).toList()), isTrue);
        final mine = conversation(replay: own);
        expect(await thinks(mine.take(3).toList()), isTrue);
      });
    }

    test('ids of other providers are cut to length and still match', () async {
      final long = 'call_${'x' * 80}';
      final json = await body(
        callTo(
          'anthropic',
          'claude-sonnet-5-6',
          ask(
            const [ModelRef('anthropic', 'claude-sonnet-5-6')],
            messages: [
              LlmMessage.user('Read'),
              LlmMessage(LlmRole.assistant, [
                for (final end in ['1', '2'])
                  ToolCallPart(
                    id: '$long$end',
                    name: 'read_file',
                    argumentsJson: '{}',
                  ),
              ]),
              LlmMessage(LlmRole.tool, [
                for (final end in ['1', '2'])
                  ToolResultPart(
                    callId: '$long$end',
                    toolName: 'read_file',
                    parts: const [],
                  ),
              ]),
            ],
          ),
        ),
      );
      final messages = json.objects('messages');
      final calls = [
        for (final block in messages[1].objects('content')) block['id'],
      ];
      final results = [
        for (final block in messages[2].objects('content'))
          block['tool_use_id'],
      ];
      expect(results, calls);
      expect(calls.toSet(), hasLength(2));
      expect(calls, everyElement(matches(r'^[A-Za-z0-9_-]{1,64}$')));
    });
  });

  group('a call that the output limit cut in half is only named', () {
    void expectCut(Outcome outcome) {
      expect(outcome.errors, isEmpty);
      expect(outcome.completed.finish, LlmFinish.length);
      expect(outcome.completed.message.toolCalls, isEmpty);
      expect(outcome.completed.cutCalls, ['read_file']);
    }

    test('chat completions', () async {
      expectCut(
        await events(WireFormat.openAiChat, [
          chatChunk({
            'tool_calls': [
              {
                'index': 0,
                'id': 'a',
                'function': {'name': 'read_file', 'arguments': '{"path": "/h'},
              },
            ],
          }),
          chatChunk({}, finish: 'length'),
        ]),
      );
    });

    test('Claude', () async {
      expectCut(
        await events(WireFormat.anthropicMessages, const [
          {
            'type': 'message_start',
            'message': {'id': 'm'},
          },
          {
            'type': 'content_block_start',
            'index': 0,
            'content_block': {
              'type': 'tool_use',
              'id': 'a',
              'name': 'read_file',
              'input': <String, Object?>{},
            },
          },
          {
            'type': 'content_block_delta',
            'index': 0,
            'delta': {'type': 'input_json_delta', 'partial_json': '{"path": "'},
          },
          {'type': 'content_block_stop', 'index': 0},
          {
            'type': 'message_delta',
            'delta': {'stop_reason': 'max_tokens'},
          },
          {'type': 'message_stop'},
        ]),
      );
    });

    test('Responses', () async {
      expectCut(
        await events(WireFormat.openAiResponses, const [
          {
            'object': 'response',
            'id': 'r',
            'status': 'incomplete',
            'incomplete_details': {'reason': 'max_output_tokens'},
            'output': [
              {
                'type': 'function_call',
                'id': 'fc',
                'call_id': 'a',
                'name': 'read_file',
                'arguments': '{"path": "/h',
                'status': 'incomplete',
              },
            ],
          },
        ]),
      );
    });
  });

  group('Responses', () {
    test('a document in place of a stream can be cut or failed too', () async {
      Future<Outcome> whole(JsonMap json) =>
          events(WireFormat.openAiResponses, [
            {'object': 'response', 'id': 'r', ...json},
          ]);
      final cut = await whole(const {
        'status': 'incomplete',
        'incomplete_details': {'reason': 'max_output_tokens'},
        'output': [
          {
            'type': 'message',
            'content': [
              {'type': 'output_text', 'text': 'Hi'},
            ],
          },
        ],
      });
      expect(cut.completed.finish, LlmFinish.length);
      final failed = await whole(const {
        'status': 'failed',
        'error': {'code': 'server_error', 'message': 'Oops'},
      });
      expect(failed.error.failure, LlmFailure.serverError);
    });

    test('reasoning goes back with the fields the API takes', () async {
      Future<List<JsonMap>> states(JsonMap item) async {
        final outcome = await events(WireFormat.openAiResponses, [
          {
            'type': 'response.output_item.done',
            'output_index': 0,
            'item': item,
          },
          const {'type': 'response.completed', 'response': <String, Object?>{}},
        ]);
        return [
          for (final item
              in outcome.completed.message.replay?.items ?? const <JsonMap>[])
            ?item.object('state'),
        ];
      }

      expect(
        await states(const {
          'type': 'reasoning',
          'id': 'rs_1',
          'status': null,
          'content': null,
          'summary': <Object>[],
          'encrypted_content': 'sealed',
        }),
        [
          {
            'type': 'reasoning',
            'summary': <Object>[],
            'encrypted_content': 'sealed',
          },
        ],
      );
      // Without the sealed part there is nothing to continue from.
      expect(
        await states(const {
          'type': 'reasoning',
          'id': 'rs_1',
          'summary': <Object>[],
        }),
        isEmpty,
      );
    });
  });

  group('Google', () {
    Future<Outcome> ending(String reason) => events(WireFormat.gemini, [
      geminiChunk([
        {'text': 'Hi'},
      ], finish: reason),
    ]);

    test('tells apart why it stopped', () async {
      for (final (reason, finish) in [
        ('STOP', LlmFinish.stop),
        ('MAX_TOKENS', LlmFinish.length),
        ('CONTINUATION', LlmFinish.length),
        ('ESCALATION', LlmFinish.contentFilter),
        ('IMAGE_PROHIBITED_CONTENT', LlmFinish.contentFilter),
      ]) {
        final outcome = await ending(reason);
        expect(outcome.completed.finish, finish, reason: reason);
      }
      expect(
        (await ending('MISSING_THOUGHT_SIGNATURE')).error.failure,
        LlmFailure.replayInvalid,
      );
    });

    test('takes only some files inside a tool result', () async {
      MediaPart media(String type) =>
          MediaPart(mimeType: type, blob: blob('file', 'x'));
      final json = await body(
        callTo(
          'gemini',
          'gemini-3.8-flash',
          ask(
            const [ModelRef('gemini', 'gemini-3.8-flash')],
            messages: [
              ...conversation().take(2),
              LlmMessage(LlmRole.tool, [
                ToolResultPart(
                  callId: 'call|1',
                  toolName: 'read_file',
                  parts: [media('image/png'), media('audio/mpeg')],
                ),
              ]),
            ],
          ),
        ),
      );
      final parts = json.objects('contents').last.objects('parts');
      final nested = parts.first.object('functionResponse')!.objects('parts');
      List<Object?> types(Iterable<JsonMap> parts) => [
        for (final part in parts) part.object('inlineData')?['mimeType'],
      ];
      expect(types(nested), ['image/png']);
      expect(types(parts.skip(1)), ['audio/mpeg']);
    });
  });
}
