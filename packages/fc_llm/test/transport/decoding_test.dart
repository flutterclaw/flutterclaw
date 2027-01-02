import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/fake_server.dart';
import '../support/fixtures.dart';
import '../support/harness.dart';
import '../support/playback.dart';

void expectWhole(Outcome outcome, WireFormat wire, {String? reason}) {
  expect(outcome.errors, isEmpty, reason: reason);
  final completed = outcome.completed;
  expect(outcome.events.last, completed, reason: reason);
  expect(outcome.events.whereType<LlmStarted>(), hasLength(1), reason: reason);
  expect(outcome.events.first, isA<LlmStarted>(), reason: reason);
  expect(outcome.text, answerText, reason: reason);
  expect(outcome.reasoning, thoughtText, reason: reason);
  expect(completed.reasoning, thoughtText, reason: reason);
  expect(completed.message.text, answerText, reason: reason);
  final call = completed.message.toolCalls.single;
  expect(call.id, 'call_a', reason: reason);
  expect(call.name, 'read_file', reason: reason);
  expect(jsonDecode(call.argumentsJson), toolArguments, reason: reason);
  expect(completed.finish, LlmFinish.toolCalls, reason: reason);
  expect(completed.model, routes[wire], reason: reason);
  final usage = completed.usage;
  expect(usage.contextTokens, 1000, reason: reason);
  expect(usage.cacheRead, 700, reason: reason);
  // Google does not report writes.
  expect(usage.cacheWrite, wire == WireFormat.gemini ? 0 : 100);
  expect(usage.output, 50, reason: reason);
  // Bedrock does not say how much of it was reasoning.
  expect(usage.reasoning, wire == WireFormat.bedrock ? 0 : 20);
  expect(usage.calls, 1, reason: reason);
  expect(completed.message.replay!.host, 'llm.test', reason: reason);
  expect(jsonEncode(completed.message.replay!.toJson()), contains('sig-1'));
}

void main() {
  for (final wire in sentFormats) {
    group(wire.name, () {
      final body = answerBody(wire);

      test('gives the same answer at every chunk size', () async {
        final sizes = [
          for (var size = 1; size <= 64; size++) size,
          100,
          333,
          1000,
          body.length,
        ];
        for (final size in sizes) {
          final outcome = await play(wire, split(body, size));
          expectWhole(outcome, wire, reason: 'chunks of $size bytes');
        }
      });

      test('comes through a real connection', () async {
        final server = await FakeServer.start();
        addTearDown(server.close);
        server.replies.add(
          Reply(
            headers: {'content-type': contentTypeOf(wire)},
            chunks: split(body, 7),
          ),
        );
        final ref = routes[wire]!;
        final harness = Harness(
          providers: [providerAt(server.url, id: ref.provider, wire: wire)],
        );
        addTearDown(harness.close);
        final outcome = await harness.run(ask([ref], tools: const [readFile]));
        expect(outcome.errors, isEmpty);
        expect(outcome.completed.message.text, answerText);
      });

      test('a stream cut anywhere never counts as an answer', () async {
        final end = switch (wire) {
          // Usage follows the finish reason here, so these are complete
          // without their last event.
          WireFormat.openAiChat => utf8.encode(sse(chatEvents.sublist(0, 8))),
          WireFormat.bedrock => awsFrames(bedrockEvents.sublist(0, 12)),
          WireFormat.gemini => utf8.encode(sse(geminiEvents.sublist(0, 5))),
          WireFormat.anthropicMessages => utf8.encode(
            sse(anthropicEvents.sublist(0, anthropicEvents.length - 1)),
          ),
          WireFormat.openAiResponses => utf8.encode(
            sse(responsesEvents.sublist(0, responsesEvents.length - 1)),
          ),
          WireFormat.phone => throw ArgumentError('The phone has no wire'),
        };
        for (var cut = 0; cut <= end.length; cut += 41) {
          final outcome = await play(wire, [end.sublist(0, cut)]);
          expect(outcome.events.whereType<LlmCompleted>(), isEmpty);
          expect(outcome.error.partialText, outcome.text);
          expect(
            outcome.error.failure,
            wire == WireFormat.bedrock
                ? anyOf(LlmFailure.incompleteResponse, LlmFailure.network)
                : LlmFailure.incompleteResponse,
            reason: 'cut at $cut',
          );
        }
      });

      test('an id used before is replaced', () async {
        final outcome = await play(
          wire,
          [body],
          history: const [
            LlmMessage(LlmRole.assistant, [
              ToolCallPart(
                id: 'call_a',
                name: 'read_file',
                argumentsJson: '{}',
              ),
            ]),
            LlmMessage(LlmRole.tool, [
              ToolResultPart(
                callId: 'call_a',
                toolName: 'read_file',
                parts: [TextPart('x')],
              ),
            ]),
          ],
        );
        final id = outcome.completed.message.toolCalls.single.id;
        expect(id, isNot('call_a'));
        expect(id, startsWith('call_'));
      });
    });
  }

  Future<Outcome> chat(List<Object> events, {bool done = true}) =>
      play(WireFormat.openAiChat, [utf8.encode(sse(events, done: done))]);

  group('chat completions', () {
    test('parallel calls that share index zero stay apart', () async {
      JsonMap call(String id, String path) => chatChunk({
        'tool_calls': [
          {
            'index': 0,
            'id': id,
            'function': {'name': 'read_file', 'arguments': '{"path":"$path"}'},
          },
        ],
      });
      final outcome = await chat([
        call('a', '1'),
        call('b', '2'),
        chatChunk({}, finish: 'tool_calls'),
      ]);
      expect(
        outcome.completed.message.toolCalls.map((c) => (c.id, c.argumentsJson)),
        [('a', '{"path":"1"}'), ('b', '{"path":"2"}')],
      );
    });

    test('calls without ids get different ones', () async {
      final outcome = await chat([
        chatChunk({
          'tool_calls': [
            for (var i = 0; i < 2; i++)
              {
                'index': i,
                'function': {'name': 'read_file', 'arguments': '{}'},
              },
          ],
        }),
        chatChunk({}, finish: 'stop'),
      ]);
      final completed = outcome.completed;
      expect(
        completed.message.toolCalls.map((c) => c.id).toSet(),
        hasLength(2),
      );
      expect(completed.finish, LlmFinish.toolCalls);
    });

    test('arguments sent as an object are accepted', () async {
      final outcome = await chat([
        chatChunk({
          'tool_calls': [
            {
              'id': 'a',
              'function': {
                'name': 'read_file',
                'arguments': {'path': 'x'},
              },
            },
          ],
        }, finish: 'tool_calls'),
      ]);
      expect(
        outcome.completed.message.toolCalls.single.argumentsJson,
        '{"path":"x"}',
      );
    });

    test('a call cut off by the length limit is dropped', () async {
      final outcome = await chat([
        chatChunk({'content': 'Hm'}),
        chatChunk({
          'tool_calls': [
            {
              'index': 0,
              'id': 'a',
              'function': {'name': 'read_file', 'arguments': '{"path": "/ho'},
            },
          ],
        }, finish: 'length'),
      ]);
      expect(outcome.completed.finish, LlmFinish.length);
      expect(outcome.completed.message.toolCalls, isEmpty);
    });

    for (final reason in [
      'error',
      'error_finish',
      'network_error',
      'network-error',
      'insufficient_system_resource',
      'aborted',
      'abort',
      'ABORTED',
    ]) {
      test('an answer that ends with "$reason" is a failure', () async {
        final outcome = await chat([
          chatChunk({
            'content': 'The train leaves at',
            'tool_calls': [
              {
                'index': 0,
                'id': 'a',
                'function': {'name': 'read_file', 'arguments': '{"path":"x"}'},
              },
            ],
          }),
          chatChunk({}, finish: reason),
        ]);
        // Without an answer no call of it can run, not even a whole one.
        expect(outcome.events.whereType<LlmCompleted>(), isEmpty);
        expect(outcome.error.failure, LlmFailure.serverError);
      });
    }

    for (final (reason, finish) in [
      ('STOP', LlmFinish.stop),
      ('end', LlmFinish.stop),
      ('a_word_of_tomorrow', LlmFinish.stop),
      ('MAX_TOKENS', LlmFinish.length),
      ('Length', LlmFinish.length),
      ('model_context_window_exceeded', LlmFinish.length),
      ('sensitive', LlmFinish.contentFilter),
    ]) {
      test('"$reason" means ${finish.name}', () async {
        final outcome = await chat([
          chatChunk({'content': 'The train leaves at'}),
          chatChunk({}, finish: reason),
        ]);
        expect(outcome.errors, isEmpty);
        expect(outcome.completed.finish, finish);
        expect(outcome.completed.message.text, 'The train leaves at');
        expect(
          outcome.completed.fillsWindow,
          reason == 'model_context_window_exceeded',
        );
      });
    }

    test('a window without room for an answer is an overflow', () async {
      final outcome = await chat([
        chatChunk({'content': '<think>Well.</think>\n\n'}),
        chatChunk({}, finish: 'model_context_window_exceeded'),
      ]);
      expect(outcome.error.failure, LlmFailure.contextOverflow);
    });

    test('leading think tags become reasoning', () async {
      final outcome = await chat([
        for (final piece in [
          '<th',
          'ink>a',
          'b</thi',
          'nk>',
          '\n\n',
          'c <think>',
        ])
          chatChunk({'content': piece}),
        chatChunk({}, finish: 'stop'),
      ]);
      expect(outcome.reasoning, 'ab');
      expect(outcome.text, 'c <think>');
    });

    test('a call that comes as text is not shown, and is reported', () async {
      for (final end in ['stop', null]) {
        final outcome = await chat([
          for (final piece in [
            'I will look.\n<tool',
            '_call>\n{"name": "read_file", "argu',
            'ments": {"path": "a"}}\n</tool_call>',
          ])
            chatChunk({'content': piece}),
          if (end != null) chatChunk({}, finish: end),
        ]);
        expect(outcome.errors, isEmpty);
        expect(outcome.text, 'I will look.\n');
        expect(outcome.completed.message.text, 'I will look.\n');
        expect(outcome.completed.message.toolCalls, isEmpty);
        expect(outcome.completed.finish, LlmFinish.toolCalls);
      }
    });

    test('an error inside the stream is classified', () async {
      final outcome = await chat([
        chatChunk({'content': 'Hi'}),
        {
          'error': {'code': 429, 'message': 'Rate limit exceeded'},
          'choices': [
            {
              'delta': {'content': ''},
              'finish_reason': 'error',
            },
          ],
        },
      ], done: false);
      expect(outcome.error.partialText, 'Hi');
      expect(outcome.error.failure, LlmFailure.rateLimit);
    });

    test('a server that does not stream is understood', () async {
      final ref = routes[WireFormat.openAiChat]!;
      final harness = Harness(
        providers: [
          providerAt(Uri.parse('https://llm.test/v1'), id: ref.provider),
        ],
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'id': 'x',
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': 'All at once'},
                  'finish_reason': 'stop',
                },
              ],
              'usage': {'prompt_tokens': 3, 'completion_tokens': 2},
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      addTearDown(harness.close);
      final outcome = await harness.run(ask([ref]));
      expect(outcome.completed.message.text, 'All at once');
      expect(outcome.completed.usage.input, 3);
    });

    test('DONE after nothing is not an answer', () async {
      final outcome = await chat(const []);
      expect(outcome.error.failure, LlmFailure.incompleteResponse);
    });
  });

  test('Claude reports overload inside the stream', () async {
    final outcome = await play(WireFormat.anthropicMessages, [
      utf8.encode(
        sse([
          ...anthropicEvents.take(9),
          {
            'type': 'error',
            'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
          },
        ]),
      ),
    ]);
    expect(outcome.error.failure, LlmFailure.overloaded);
    expect(outcome.error.partialText, 'Grüße, ');
  });

  test('unknown events and blocks of Claude do no harm', () async {
    final events = [...anthropicEvents];
    events.insertAll(events.length - 2, const [
      {'type': 'something_new', 'x': 1},
      {
        'type': 'content_block_start',
        'index': 3,
        'content_block': {'type': 'novel_block', 'data': 'keep-me'},
      },
      {'type': 'content_block_stop', 'index': 3},
    ]);
    final outcome = await play(WireFormat.anthropicMessages, [
      utf8.encode(sse(events)),
    ]);
    expect(
      jsonEncode(outcome.completed.message.replay!.items),
      contains('keep-me'),
    );
  });

  test('Bedrock exceptions keep their meaning', () async {
    final outcome = await play(WireFormat.bedrock, [
      awsFrames([
        ...bedrockEvents.take(7),
        ('throttlingException', const {'message': 'Too many requests'}),
      ], exception: 'throttlingException'),
    ]);
    expect(outcome.error.failure, LlmFailure.rateLimit);
    expect(outcome.error.partialText, answerText);
  });

  test('a damaged Bedrock frame is not trusted', () async {
    final body = [...answerBody(WireFormat.bedrock)];
    body[body.length ~/ 2] ^= 0xff;
    final outcome = await play(WireFormat.bedrock, [body]);
    expect(outcome.errors, hasLength(1));
    expect(outcome.events.whereType<LlmCompleted>(), isEmpty);
  });

  test('Google blocks a prompt', () async {
    final outcome = await play(WireFormat.gemini, [
      utf8.encode(
        sse(const [
          {
            'promptFeedback': {'blockReason': 'SAFETY'},
          },
        ]),
      ),
    ]);
    expect(outcome.error.failure, LlmFailure.contentPolicy);
  });

  test('a response cut by the token limit says so', () async {
    final outcome = await play(WireFormat.openAiResponses, [
      utf8.encode(
        sse([
          ...responsesEvents.take(9),
          {
            'type': 'response.incomplete',
            'response': {
              'id': 'gen-1',
              'incomplete_details': {'reason': 'max_output_tokens'},
            },
          },
        ]),
      ),
    ]);
    expect(outcome.completed.finish, LlmFinish.length);
  });

  group('the messages of a response', () {
    JsonMap message(String text, {String? phase}) => {
      'type': 'message',
      'id': 'msg',
      'role': 'assistant',
      'phase': ?phase,
      'content': [
        {'type': 'output_text', 'text': text},
      ],
    };

    Future<Outcome> respond(List<JsonMap> output) => play(
      WireFormat.openAiResponses,
      [
        utf8.encode(
          sse([
            for (final (index, item) in output.indexed)
              if (item['type'] == 'message') ...[
                {
                  'type': 'response.output_item.added',
                  'output_index': index,
                  'item': {...item, 'content': <Object>[]},
                },
                {
                  'type': 'response.output_text.delta',
                  'output_index': index,
                  'delta': item.objects('content').single.str('text'),
                },
              ],
            {
              'type': 'response.completed',
              'response': {'id': 'r', 'status': 'completed', 'output': output},
            },
          ]),
        ),
      ],
    );

    test('are paragraphs, and go back as they came', () async {
      final output = [
        message('I compare the three offers.', phase: 'commentary'),
        message('The second one is the cheapest.', phase: 'final_answer'),
      ];
      final outcome = await respond(output);
      const text =
          'I compare the three offers.\n\nThe second one is the cheapest.';
      expect(outcome.text, text);
      final completed = outcome.completed;
      expect(completed.message.text, text);
      expect(completed.isUnfinished, isFalse);
      final model = routes[WireFormat.openAiResponses]!;
      final sent = await body(
        callTo(
          model.provider,
          model.model,
          ask(
            [model],
            messages: [
              LlmMessage.user('Which one?'),
              LlmMessage(
                LlmRole.assistant,
                completed.message.parts,
                replay: ReplayState(
                  format: completed.message.replay!.format,
                  host: callTo(
                    model.provider,
                    model.model,
                    ask([model]),
                  ).provider.host,
                  model: model.model,
                  items: completed.message.replay!.items,
                ),
              ),
              LlmMessage.user('Thanks'),
            ],
          ),
        ),
      );
      final back = [
        for (final item in sent.objects('input'))
          if (item['role'] == 'assistant')
            (item['phase'], item.objects('content').single['text']),
      ];
      expect(back, [
        ('commentary', 'I compare the three offers.'),
        ('final_answer', 'The second one is the cheapest.'),
      ]);
    });

    test('are no answer when all of them are remarks', () async {
      final remark = message('Two offers are here.', phase: 'commentary');
      const call = {
        'type': 'function_call',
        'id': 'fc',
        'call_id': 'a',
        'name': 'read_file',
        'arguments': '{}',
      };
      for (final (output, isUnfinished) in [
        ([remark], true),
        ([remark, call], false),
        ([message('Two offers are here.')], false),
        ([remark, message('It is done.')], false),
      ]) {
        final outcome = await respond(output);
        expect(outcome.completed.isUnfinished, isUnfinished);
      }
    });
  });

  test('a failed response is an error', () async {
    final outcome = await play(WireFormat.openAiResponses, [
      utf8.encode(
        sse(const [
          {
            'type': 'response.failed',
            'response': {
              'error': {
                'code': 'context_length_exceeded',
                'message': 'Your input exceeds the context window.',
              },
            },
          },
        ]),
      ),
    ]);
    expect(outcome.error.failure, LlmFailure.contextOverflow);
  });
}
